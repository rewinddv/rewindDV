// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
// OFFLINE ONLY. Splices verbatim production DriverBridgeError,
// automaticDeviceHandshake, observeWindStop, wholeTapeControlCompleted,
// releaseWholeTapeOwnership, and driverAttachment against synthetic bridge
// responses; no IOKit, driver service, or hardware is touched.
import Foundation
import OSLog
import Synchronization

let KERN_SUCCESS: Int32 = 0
let kIOReturnNotReady: Int32 = DriverCallGuidance.notReadyStatus

struct DriverSnapshot: Sendable {
  let routes: [FoundationRoute]
  var presentation: Int { routes.count }
}

// PRODUCTION_DRIVER_BRIDGE_ERROR

actor FakeBridge {
  private nonisolated let lockoutLatch = Mutex(false)
  nonisolated var controlSessionLockedOut: Bool { lockoutLatch.withLock { $0 } }
  private var permanentlyLockedOut: Bool {
    get { controlSessionLockedOut }
    set { lockoutLatch.withLock { $0 = $0 || newValue } }
  }
  var inventoryBusy = false
  var capabilityBusy = false
  var windBusy = false
  var route: FoundationRoute

  init(route: FoundationRoute) {
    self.route = route
  }

  func configure(
    inventoryBusy: Bool = false,
    capabilityBusy: Bool = false,
    windBusy: Bool = false,
    locked: Bool = false
  ) {
    self.inventoryBusy = inventoryBusy
    self.capabilityBusy = capabilityBusy
    self.windBusy = windBusy
    self.permanentlyLockedOut = locked
  }

  func refresh() throws -> DriverSnapshot {
    .init(routes: [route])
  }

  func inspectDevice(
    _ deck: DiscoveredDeck,
    transportOnly: Bool = false,
    expectedRoute: FoundationRoute? = nil,
    passiveTransport: Bool = false,
    rapidIdleObservation: Bool = false
  ) async throws -> DeviceInspectionReport {
    if transportOnly && windBusy {
      permanentlyLockedOut = true
      let busy = DriverBridgeError.callFailed(
        selector: 73, status: DriverCallGuidance.busyStatus).localizedDescription
      return .init(
        deck: deck, observedAt: Date(),
        receiptURL: URL(fileURLWithPath: "/offline-wind-busy/\(UUID())"),
        entries: [],
        completion: "Inventory incomplete: \(busy) No retry or fallback was sent. Control and capture are locked for this app session because query completion is uncertain.",
        controlLockedOut: true, route: route, validatedTransportState: nil,
        observationID: UUID())
    }
    if inventoryBusy {
      permanentlyLockedOut = true
      let busy = DriverBridgeError.callFailed(
        selector: 73, status: DriverCallGuidance.busyStatus).localizedDescription
      return .init(
        deck: deck, observedAt: Date(),
        receiptURL: URL(fileURLWithPath: "/offline-handshake-busy/\(UUID())"),
        entries: [],
        completion: "Inventory incomplete: \(busy) No retry or fallback was sent. Control and capture are locked for this app session because query completion is uncertain.",
        controlLockedOut: true, route: route, validatedTransportState: nil)
    }
    return .init(
      deck: deck, observedAt: Date(),
      receiptURL: URL(fileURLWithPath: "/offline-inventory-ok/\(UUID())"),
      entries: [],
      completion: "Inventory finished. These are protocol observations, not physical qualification.",
      controlLockedOut: false, route: route, validatedTransportState: [0x0c, 0x20, 0xc4, 0x60],
      observationID: passiveTransport ? UUID() : nil)
  }

  func probeTransportCapabilities(_ deck: DiscoveredDeck) async throws -> TransportCapabilityReport {
    if capabilityBusy {
      permanentlyLockedOut = true
      let busy = DriverBridgeError.callFailed(
        selector: 76, status: DriverCallGuidance.busyStatus).localizedDescription
      return .init(
        route: route, observedAt: Date(),
        receiptURL: URL(fileURLWithPath: "/offline-cap-busy/\(UUID())"),
        entries: [],
        completion: "Probe incomplete: \(busy) No retry or fallback was sent. Session locked: query completion is uncertain.",
        lockedOut: true)
    }
    return .init(
      route: route, observedAt: Date(),
      receiptURL: URL(fileURLWithPath: "/offline-cap-ok/\(UUID())"),
      entries: [],
      completion: "Probe finished. Reported support is not physical qualification or present-state readiness.",
      lockedOut: false)
  }
}

@MainActor final class OfflineHandshakeModel {
  static let readinessLog = Logger(subsystem: "net.rewinddigital.offline", category: "StartupGuidance")
  let bridge: FakeBridge
  var selectedDeck: DiscoveredDeck?
  var selectedDeckID: UInt64? { selectedDeck?.guid }
  var selectedRoute: FoundationRoute?
  var driverSnapshot: DriverSnapshot?
  var latestDriverSnapshot: DriverSnapshot?
  var handshakeGate = DeviceHandshakeGate()
  var controlLockedOut = false
  var wholeTapeActive = false
  var isBusy = false
  var controlReport: ControlAttemptReport?
  var stoppedWindReceipt: URL?
  var requiresSupervisedStop: Bool {
    controlReport?.requiresSupervisedStop == true && stoppedWindReceipt != controlReport?.receiptURL
  }
  var headline = "Exact Driver B207 matched"
  var detail = "Fresh full-GUID discovery completed."
  var handshakeFeedback = "Device information and capabilities will be read automatically."
  var inspectionReport: DeviceInspectionReport?
  var slowInventory: DeviceInspectionReport?
  var slowReport: TransportCapabilityReport?
  var capabilityReport: TransportCapabilityReport?
  let windObserver = WindStopObserver()
  var windObservationActive = false
  var windStatus = ""
  var windEvidenceURL: URL?

  init(bridge: FakeBridge, deck: DiscoveredDeck, route: FoundationRoute) {
    self.bridge = bridge
    self.selectedDeck = deck
    self.selectedRoute = route
  }

  func sampleDeckTimecode(
    deck: DiscoveredDeck, route: FoundationRoute, transport: [UInt8]?,
    receiving: Bool, stopping: Bool, rapidWinding: Bool = false
  ) async {}

  func runHandshake() async { await automaticDeviceHandshake() }
  func startWindObservation(deck: DiscoveredDeck, route: FoundationRoute, receipt: URL) {
    observeWindStop(deck: deck, route: route, controlReceipt: receipt)
  }

  private func handshakeRouteStillCurrent(_ route: FoundationRoute) async throws -> Bool {
    let fresh = try await bridge.refresh()
    latestDriverSnapshot = fresh
    let current = fresh.routes.first { $0.guid == selectedDeckID }
    handshakeGate.observe(current)
    return handshakeGate.accepts(route, selected: current)
  }

  // PRODUCTION_MODEL_LOCKOUT_METHODS
}

@main struct StartupGuidanceRegression {
  static func require(_ ok: Bool, _ label: String) {
    precondition(ok, "FAIL: \(label)")
    print("PASS: \(label)")
  }

  static func makeRoute() throws -> FoundationRoute {
    var bytes = Data()
    func put<T: FixedWidthInteger>(_ v: T) {
      var le = v.littleEndian
      withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
    }
    put(UInt32(1)); put(UInt32(48))
    for _ in 0..<4 { put(UInt64(1)) }
    put(UInt32(1)); put(UInt16(1)); put(UInt16(0))
    return try FoundationRoute(data: bytes)
  }

  @MainActor static func main() async throws {
    let route = try makeRoute()
    let deck = DiscoveredDeck(guid: 1, generation: 1, node: 1, state: 1, vendor: "Offline", model: "Fixture")

    // 1. Exhaustive DriverBridgeError -> ObservedDriverAttachment mapping
    let quarantineError = DriverBridgeError.driverReceiveQuarantined(
      status: DriverCallGuidance.notReadyStatus)
    require(quarantineError.locksControlSession,
      "confirmed state-5 error locks control session")
    require(!DriverBridgeError.callFailed(selector: 73, status: DriverCallGuidance.busyStatus).locksControlSession,
      "raw kIOReturnBusy call failure is not itself a confirmed quarantine or lockout enum")
    require(
      OfflineHandshakeModel.driverAttachment(for: quarantineError, requiredBuild: 207) == .unobserved,
      "confirmed state-5 error maps to unobserved attachment in compatibility report")

    // 2. Automatic startup handshake hitting kIOReturnBusy (0xE00002D5) on selector 73
    do {
      let bridge = FakeBridge(route: route)
      await bridge.configure(inventoryBusy: true)
      let model = OfflineHandshakeModel(bridge: bridge, deck: deck, route: route)
      await model.runHandshake()
      require(model.controlLockedOut, "busy startup inspection locks session")
      require(model.detail.contains("0xE00002D5") && model.detail.contains("physical STOP"),
        "startup inspection lockout replaces stale discovery note with busy + STOP guidance")
      require(!model.detail.lowercased().contains("quarantin")
        && !model.handshakeFeedback.lowercased().contains("quarantin"),
        "startup kIOReturnBusy never claims driver quarantine")
    }

    // 3. Automatic startup handshake hitting kIOReturnBusy (0xE00002D5) on selector 76
    do {
      let bridge = FakeBridge(route: route)
      await bridge.configure(capabilityBusy: true)
      let model = OfflineHandshakeModel(bridge: bridge, deck: deck, route: route)
      await model.runHandshake()
      require(model.controlLockedOut, "busy startup capability probe locks session")
      require(model.detail.contains("0xE00002D5") && !model.detail.lowercased().contains("quarantin"),
        "capability probe kIOReturnBusy propagates busy detail without claiming quarantine")
    }

    // 4. Wind observation hitting kIOReturnBusy during active REWIND propagates lockout + detail
    do {
      let bridge = FakeBridge(route: route)
      await bridge.configure(windBusy: true)
      let model = OfflineHandshakeModel(bridge: bridge, deck: deck, route: route)
      let receipt = URL(fileURLWithPath: "/offline-wind-receipt")
      model.controlReport = ControlAttemptReport(
        disposition: .protocolAcceptedMotionUnverified,
        command: .rewind,
        result: nil,
        receiptURL: receipt,
        message: "Protocol ACCEPTED is recorded; motion remains unverified.",
        requiresSupervisedStop: true,
        firstError: nil,
        cleanupErrors: [])
      model.startWindObservation(deck: deck, route: route, receipt: receipt)
      let deadline = ContinuousClock.now.advanced(by: .seconds(2))
      while model.windObservationActive && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
      }
      await model.windObserver.stopAndJoin()
      require(model.controlLockedOut && model.requiresSupervisedStop,
        "wind status busy lockout propagates controlLockedOut while preserving STOP obligation")
      require(model.detail.contains("0xE00002D5") && !model.detail.lowercased().contains("quarantin"),
        "wind status lockout preserves 0xE00002D5 busy cause instead of generic status error")
    }

    // 5. Whole-tape uncertain control & ownership release propagate lockout detail
    do {
      let bridge = FakeBridge(route: route)
      let model = OfflineHandshakeModel(bridge: bridge, deck: deck, route: route)
      let uncertain = ControlAttemptReport(
        disposition: .uncertainLockedOut,
        command: .play,
        result: nil,
        receiptURL: URL(fileURLWithPath: "/offline-play-uncertain"),
        message: DriverCallGuidance.uncertainControlMessage(
          selector: 65, status: DriverCallGuidance.busyStatus),
        requiresSupervisedStop: true,
        firstError: nil,
        cleanupErrors: [])
      model.wholeTapeControlCompleted(uncertain)
      require(model.controlLockedOut && model.detail.contains("0xE00002D5")
        && model.detail.contains("physical STOP") && !model.detail.lowercased().contains("quarantin"),
        "whole-tape uncertain busy control updates detail and keeps physical STOP")

      let bridge2 = FakeBridge(route: route)
      await bridge2.configure(locked: true)
      let model2 = OfflineHandshakeModel(bridge: bridge2, deck: deck, route: route)
      model2.wholeTapeActive = true
      model2.releaseWholeTapeOwnership()
      require(!model2.wholeTapeActive && model2.controlLockedOut
        && model2.detail.contains("physical STOP"),
        "releasing whole-tape ownership after bridge lockout updates model lockout and STOP detail")
    }

    print("STARTUP_GUIDANCE_OFFLINE_PASS: busy/not-ready causes, strict state-5 quarantine boundary, and STOP preservation verified")
  }
}
