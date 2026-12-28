// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation

/// A verified archive alone never starts polling. The pause spans route changes;
/// explicit resume can clear storage exhaustion, but never a route/control error.
struct PassiveObservationRecoveryGate {
  private(set) var awaitingResume = false
  private(set) var archiveVerified = false
  private(set) var failureRoute: FoundationRoute?
  private(set) var storageBudgetFailed = false

  static func isBudgetFailure(_ reason: String) -> Bool {
    reason.hasPrefix("Passive status evidence budget full")
      || reason.hasPrefix("Passive status evidence storage full")
  }
  mutating func failed(on route: FoundationRoute, storageBudget: Bool) {
    failureRoute = route; storageBudgetFailed = storageBudget; archiveVerified = false
  }
  mutating func beginArchive() { awaitingResume = true; archiveVerified = false }
  mutating func archiveCompleted() { archiveVerified = true }
  func mayObserve(on route: FoundationRoute) -> Bool { !awaitingResume && failureRoute != route }
  func canResume(on route: FoundationRoute) -> Bool {
    awaitingResume && archiveVerified && (storageBudgetFailed || failureRoute == nil || failureRoute != route)
  }
  @discardableResult mutating func resume(on route: FoundationRoute) -> Bool {
    guard canResume(on: route) else { return false }
    awaitingResume = false; archiveVerified = false
    if storageBudgetFailed { failureRoute = nil; storageBudgetFailed = false }
    return true
  }
  static func mayRecoverTimecode(budgetFailure: Bool, failedRoute: FoundationRoute?, currentRoute: FoundationRoute?) -> Bool {
    budgetFailure && failedRoute != nil && failedRoute == currentRoute
  }
}

/// Local app ownership evidence. No device identity or filesystem paths.
struct AppOperationObservation: Codable, Equatable, Sendable {
  var id = UUID()
  let category: String
  var startedUptimeNanoseconds = DispatchTime.now().uptimeNanoseconds
  var stage = "preparing"
}

struct ReceiveStartDiagnostic: Codable, Equatable, Sendable {
  var id = UUID()
  var startedUptimeNanoseconds = DispatchTime.now().uptimeNanoseconds
  var completedUptimeNanoseconds: UInt64?
  var blockers: [String] = []
  var owners: [AppOperationObservation] = []
  var connectionCreated = false
  var flightCreationAttempted = false
  var flightCreated = false
  var receiveSubmitted = false
  var acquiredOwnership = false
  var existingStopObligation: Bool?
  var json: String {
    (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "unavailable"
  }
}

/// Every begin failure identifies whether THIS attempt owns receive cleanup.
/// Rejection must never close an existing session or consume its final counters.
struct ReceiveStartFailure: LocalizedError {
  let reason: String
  let diagnostic: ReceiveStartDiagnostic
  let flightURL: URL?
  var errorDescription: String? { reason }
}

/// Diagnostic sampling only: retain a state change and its next observation.
/// Never authorizes transport, determines readiness, or changes polling cadence.
struct ReceiveTransportDiagnosticSampler {
  private var lastResponse: [UInt8]?
  private var consecutive = 0

  mutating func shouldRecord(_ response: [UInt8]?) -> Bool {
    if consecutive == 0 || response != lastResponse {
      lastResponse = response
      consecutive = 1
      return true
    }
    if consecutive == 1 {
      consecutive = 2
      return true
    }
    return false
  }
}

// Describe only the last status actually observed. A later failed status read
// must not erase earlier proof that local DMA stopped, or invent resource release.
// Reserve "quarantined" strictly for a confirmed driver receive state 5.
enum ReceiveCleanupEvidence {
  static let quarantinedState: UInt32 = 5
  static let cleanupPendingState: UInt32 = 6

  static func confirmedQuarantineMessage(status: Int32? = nil) -> String {
    let qualifier = status.map { "state 5, status \(DriverCallGuidance.hex($0))" } ?? "state 5"
    return "The driver reported that the receive session is quarantined (\(qualifier)). Control is locked; reopening the app will not clear a driver quarantine—restart macOS after confirming the tape is physically stopped. Use the deck's physical STOP control if motion may persist."
  }

  static func failureMessage(lastObservedState: UInt32?, cause: String) -> String {
    if lastObservedState == quarantinedState {
      return "The driver reported that the receive session is quarantined (state 5). Control remains locked; reopening the app will not clear a driver quarantine—restart macOS after confirming the tape is physically stopped. Use physical STOP if the tape may still be moving. Cause: \(cause)"
    }
    if lastObservedState == cleanupPendingState {
      return "Local receive DMA stopped, but deck connection/resource cleanup could not be confirmed. Control remains locked; reopening the app will not clear a driver lockout. Use physical STOP if the tape may still be moving. Cause: \(cause)"
    }
    return "Receive shutdown could not be confirmed. Control remains locked; use physical STOP if the tape is moving. Cause: \(cause)"
  }
}

/// Pure presentation guidance for driver open/call failures, session lockout,
/// and confirmed driver quarantine (`LiveReceiveStatus.state == 5`).
/// Never polls hardware, mutates state, or labels unconfirmed errors "quarantined".
enum DriverCallGuidance {
  static let busyStatus = Int32(bitPattern: 0xE000_02D5)            // kIOReturnBusy
  static let notReadyStatus = Int32(bitPattern: 0xE000_02D8)        // kIOReturnNotReady
  static let exclusiveAccessStatus = Int32(bitPattern: 0xE000_02C5) // kIOReturnExclusiveAccess

  static func hex(_ status: Int32) -> String {
    String(format: "0x%08X", UInt32(bitPattern: status))
  }

  static func openFailureMessage(requiredDisplay: String, status: Int32) -> String {
    let code = hex(status)
    switch status {
    case busyStatus, exclusiveAccessStatus:
      return "Could not open the exact \(requiredDisplay) (\(code)) because the driver reported busy or exclusive access. Another operation, client, or unfinished cleanup may hold the driver. Close other clients or check Diagnostics; if this persists while idle, restarting macOS may be required."
    case notReadyStatus:
      return "Could not open the exact \(requiredDisplay) (\(code)) because the driver reported not ready. The driver may still be starting up, stopping, or refusing new connections after an earlier fault. Wait briefly or check Diagnostics; if this persists while idle, restarting macOS may be required."
    default:
      return "Could not open the exact \(requiredDisplay) (\(code))."
    }
  }

  static func callFailureMessage(selector: UInt32, status: Int32) -> String {
    if let summary = statusCauseSummary(selector: selector, status: status) {
      return "\(summary) Use physical STOP if the tape may still be moving."
    }
    return "Driver selector \(selector) failed (\(hex(status)))."
  }

  static func uncertainControlMessage(selector: UInt32, status: Int32) -> String {
    let base = "Result is uncertain. Control is permanently locked for this app session; use the deck's physical STOP control if motion may persist."
    if let summary = statusCauseSummary(selector: selector, status: status) {
      return "\(base) \(summary)"
    }
    return base
  }

  private static func statusCauseSummary(selector: UInt32, status: Int32) -> String? {
    let code = hex(status)
    switch status {
    case busyStatus:
      return "Driver reported busy on selector \(selector) (\(code)). Busy can mean another operation or client is active, an earlier receive or cleanup is still finishing, or an earlier driver session did not recover. Wait for active work to finish; if busy persists when no other client is active, restarting macOS may be required."
    case notReadyStatus:
      return "Driver reported not ready on selector \(selector) (\(code)). The driver, FireWire bus, or deck route may still be initializing, recovering from a bus reset, or refusing new work after an earlier driver fault. Wait briefly; if not-ready persists while the deck is connected and idle, restarting macOS may be required."
    case exclusiveAccessStatus:
      return "Driver refused exclusive access on selector \(selector) (\(code)). Another client or active session may hold access to the driver or device. Close competing clients before trying again."
    default:
      return nil
    }
  }
}

struct DriverReadinessBanner: Equatable, Sendable {
  enum Severity: Equatable, Sendable {
    case normal
    case warning
    case critical
  }

  let title: String
  let symbol: String
  let severity: Severity
  let sessionGuidance: String?
  let sessionDetails: [String]

  static func evaluate(
    refreshFailed: Bool,
    controlLockedOut: Bool,
    receiveLockedOut: Bool,
    driverQuarantineConfirmed: Bool,
    tapeMotionUncertain: Bool,
    refreshFeedback: String = "",
    handshakeFeedback: String = "",
    controlDetail: String? = nil,
    receiveDetail: String? = nil
  ) -> Self {
    let lockedOut = controlLockedOut || receiveLockedOut || driverQuarantineConfirmed
    var details: [String] = []
    if lockedOut {
      if controlLockedOut,
        let controlDetail, !controlDetail.isEmpty,
        !refreshFeedback.contains(controlDetail),
        !handshakeFeedback.contains(controlDetail) {
        details.append("Control status: \(controlDetail)")
      }
      if receiveLockedOut,
        let receiveDetail, !receiveDetail.isEmpty,
        !details.contains(where: { $0.contains(receiveDetail) }),
        !handshakeFeedback.contains(receiveDetail) {
        details.append("Receive status: \(receiveDetail)")
      }
    }
    if driverQuarantineConfirmed {
      return Self(
        title: "Driver receive quarantined (state 5)",
        symbol: "exclamationmark.octagon.fill",
        severity: .critical,
        sessionGuidance: "Confirmed driver quarantine (state 5): reopening rewindDV will not clear it. Confirm the tape is physically stopped, then restart macOS.",
        sessionDetails: details)
    }
    if controlLockedOut || receiveLockedOut {
      let stopWarning = tapeMotionUncertain
        ? "Manual STOP is required if the tape may still be moving."
        : "Use the deck's physical STOP control if the tape may still be moving."
      return Self(
        title: "Session locked out",
        symbol: "exclamationmark.triangle.fill",
        severity: .critical,
        sessionGuidance: "Session locked after an uncertain or failed driver result. \(stopWarning) If reopening while idle still fails, restarting macOS may be required.",
        sessionDetails: details)
    }
    if refreshFailed {
      return Self(
        title: "Driver not ready",
        symbol: "exclamationmark.triangle",
        severity: .warning,
        sessionGuidance: nil,
        sessionDetails: [])
    }
    return Self(
      title: "Driver readiness",
      symbol: "info.circle",
      severity: .normal,
      sessionGuidance: nil,
      sessionDetails: [])
  }
}

struct WorkspaceLockoutPresentation: Equatable, Sendable {
  let primaryTitle: String?
  let receiveTitle: String?

  static func evaluate(
    sourceIsDeck: Bool,
    controlLockedOut: Bool,
    receiveLockedOut: Bool,
    requiresSupervisedStop: Bool,
    driverQuarantineConfirmed: Bool
  ) -> Self {
    if controlLockedOut || (receiveLockedOut && requiresSupervisedStop) {
      return Self(
        primaryTitle: "Manual STOP required if the tape may still be moving",
        receiveTitle: driverQuarantineConfirmed
          ? "Driver receive quarantined (state 5)"
          : "Receive status")
    }
    if sourceIsDeck && receiveLockedOut {
      return Self(
        primaryTitle: nil,
        receiveTitle: driverQuarantineConfirmed
          ? "Driver receive quarantined (state 5)"
          : "Receive needs attention")
    }
    return Self(primaryTitle: nil, receiveTitle: nil)
  }
}

/// One bounded read-only handshake per observed full route. Failed attempts do
/// not become five-second retry loops. Only reconnection/reset or an explicit
/// diagnostic action authorizes another batch.
struct DeviceHandshakeGate: Sendable {
  private(set) var currentRoute: FoundationRoute?
  private var attemptedRoute: FoundationRoute?

  mutating func observe(_ route: FoundationRoute?) {
    if currentRoute != route { attemptedRoute = nil }
    currentRoute = route
  }

  mutating func beginIfNeeded(_ route: FoundationRoute?, eligible: Bool) -> Bool {
    observe(route)
    guard eligible, let route, attemptedRoute != route else { return false }
    attemptedRoute = route
    return true
  }

  func accepts(_ route: FoundationRoute, selected: FoundationRoute?) -> Bool {
    currentRoute == route && selected == route && attemptedRoute == route
  }

  func needsAttempt(_ route: FoundationRoute?) -> Bool {
    guard let route else { return false }
    return currentRoute != route || attemptedRoute != route
  }
}

/// UI scheduling only; the bridge independently enforces exclusive ownership.
enum DriverRefreshPolicy {
  // Fast attachment detection without repeatedly invalidating the workspace.
  // These are local read-only checks, not AV/C inquiry or transport retries.
  static func intervalMilliseconds(hasAttachedDriver: Bool) -> Int {
    hasAttachedDriver ? 1_000 : 250
  }
  static func mayCheck(sceneActive: Bool, modelBusy: Bool, activationInFlight: Bool,
    receiveActive: Bool, lockedOut: Bool, stopOutstanding: Bool) -> Bool {
    sceneActive && !modelBusy && !activationInFlight && !receiveActive && !lockedOut && !stopOutstanding
  }
}

struct DriverReadinessPresentation: Equatable, Sendable {
  let capabilityFlags: UInt32
  let decks: [DiscoveredDeck]
  let routes: [FoundationRoute]
  let discoveryNote: String
}

/// Assesses only services whose bundle/server identity and PCI provider already
/// passed the exact identity gate. Installed/activated is not attached/ready.
enum DriverBuildAssessment: Equatable, Sendable {
  case absent
  case differentBuilds([UInt64?])
  case exact
  case ambiguous(Int)

  static func assess(_ attached: [UInt64?], required: UInt64) -> Self {
    let exactCount = attached.filter { $0 == required }.count
    if exactCount > 1 { return .ambiguous(exactCount) }
    if exactCount == 1 { return .exact }
    return attached.isEmpty ? .absent : .differentBuilds(attached)
  }

  static func mismatchMessage(_ attached: [UInt64?], required: UInt64) -> String {
    let values = attached.map { $0.map { "Build\($0)" } ?? "an unidentified build" }.joined(separator: ", ")
    return "\(values) is still attached to the FireWire controller; this app requires Build\(required). Refresh only checks readiness—it does not activate or replace a driver. If activation was already accepted, the replacement has not attached yet; macOS may require a restart to finish it. Do not uninstall or repeatedly activate the driver."
  }
}

// App build and required driver build are independent identities. Missing or
// malformed signed metadata never broadens the exact driver admission gate.
struct DriverBuildRequirement: Equatable, Sendable {
  let build: UInt64

  init?(metadata: String?) {
    guard let metadata, !metadata.isEmpty,
      metadata.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
      let value = UInt64(metadata), value > 0, value <= UInt64(UInt32.max),
      String(value) == metadata else { return nil }
    build = value
  }

  static let bundled = DriverBuildRequirement(
    metadata: Bundle.main.object(forInfoDictionaryKey: "RewindDVRequiredDriverBuild") as? String)
  static var display: String { bundled.map { "Driver B\($0.build)" } ?? "Driver identity unavailable" }

  func permitsReplacement(bundleVersion: String) -> Bool {
    DriverBuildRequirement(metadata: bundleVersion)?.build == build
  }
}

extension DriverBuildRequirement {
  // SystemExtensions detects version differences; numeric forward ordering is
  // our policy. Equal identifiers do not authenticate equal executable bytes.
  func permitsReplacement(existingBuild: String, existingVersion: String,
    incomingBuild: String, incomingVersion: String, productVersion: String) -> Bool {
    guard permitsReplacement(bundleVersion: incomingBuild),
      incomingVersion == productVersion,
      let old = Self(metadata: existingBuild), old.build < build,
      let oldVersion = Self.numericVersion(existingVersion),
      let newVersion = Self.numericVersion(incomingVersion)
    else { return false }
    return oldVersion == newVersion || oldVersion.lexicographicallyPrecedes(newVersion)
  }

  private static func numericVersion(_ text: String) -> [UInt64]? {
    let parts = text.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    var result: [UInt64] = []
    for part in parts {
      guard !part.isEmpty, part.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
        let value = UInt64(part), value <= 9999, String(value) == part else { return nil }
      result.append(value)
    }
    return result
  }
}
