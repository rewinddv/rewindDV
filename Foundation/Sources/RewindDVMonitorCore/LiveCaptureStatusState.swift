// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Display-only summary pairing route-bound deck transport reports with the raw
/// receiver's assembled DV frame counter.
///
/// Presentation only: this state never sends transport commands, alters polling
/// cadence, terminates reception, or attributes missing frames to a specific
/// cause (unrecorded section, tape damage, or transport/receive fault).
public struct LiveCaptureStatusState: Equatable, Sendable {
  public enum ReportedDeckMotion: Equatable, Sendable {
    case play
    case slowForward
    case stopped
    case paused
    case rewind
    case fastForward
    case reversePlay
    case transitioning
    case ejected
    case faultStop
    case other
    case unknown

    public var displayText: String {
      switch self {
      case .play: "Deck reports PLAY"
      case .slowForward: "Deck reports SLOW FORWARD"
      case .stopped: "Deck reports STOP"
      case .paused: "Deck reports PAUSED"
      case .rewind: "Deck reports REWIND"
      case .fastForward: "Deck reports FAST FORWARD"
      case .reversePlay: "Deck reports REVERSE PLAY"
      case .transitioning: "Deck reports IN TRANSITION"
      case .ejected: "Deck reports EJECTED"
      case .faultStop: "Deck reports EMERGENCY/DEW STOP"
      case .other: "Deck reports OTHER STATE"
      case .unknown: "Deck motion unknown"
      }
    }
  }

  public enum ReceivePhase: Equatable, Sendable {
    case inactive
    case receivingHDVPayload
    case receivingDVAndHDV
    case noHDVPayload(elapsedSeconds: UInt64)
    case waitingForFirstCompleteDVFrame(elapsedSeconds: UInt64)
    case receivingCompleteDVFrames
    case noCompleteDVFrames(elapsedSeconds: UInt64)

    public var displayText: String? {
      switch self {
      case .inactive:
        nil
      case .receivingHDVPayload:
        "Receiving HDV payload records"
      case .receivingDVAndHDV:
        "Receiving complete DV frames and HDV payload records"
      case .noHDVPayload(let elapsedSeconds):
        "No HDV payload records for \(LiveCaptureStatusState.formatDuration(seconds: elapsedSeconds))"
      case .waitingForFirstCompleteDVFrame(let elapsedSeconds):
        elapsedSeconds == 0
          ? "Waiting for first complete DV frame"
          : "Waiting for first complete DV frame (\(LiveCaptureStatusState.formatDuration(seconds: elapsedSeconds)))"
      case .receivingCompleteDVFrames:
        "Receiving complete DV frames"
      case .noCompleteDVFrames(let elapsedSeconds):
        "No complete DV frames for \(LiveCaptureStatusState.formatDuration(seconds: elapsedSeconds))"
      }
    }

    public var isAttentionState: Bool {
      switch self {
      case .noCompleteDVFrames, .noHDVPayload:
        true
      case .waitingForFirstCompleteDVFrame(let elapsedSeconds):
        elapsedSeconds >= 5
      case .inactive, .receivingHDVPayload, .receivingDVAndHDV, .receivingCompleteDVFrames:
        false
      }
    }
  }

  public static let defaultTransportStaleAfterNanoseconds: UInt64 = 5_000_000_000
  public static let defaultFrameGapThresholdNanoseconds: UInt64 = 1_000_000_000

  public let transportStaleAfterNanoseconds: UInt64
  public let frameGapThresholdNanoseconds: UInt64

  public private(set) var routeIdentity: String?
  public private(set) var receiveActive = false
  public private(set) var hdvPayloadRecords: UInt64 = 0
  public private(set) var lastHDVPayloadAtNanoseconds: UInt64?
  private var selectionObserved = false
  private var selectedRouteIdentity: String?

  public var isVisibleForSelection: Bool {
    !selectionObserved || (routeIdentity != nil && routeIdentity == selectedRouteIdentity)
  }
  public private(set) var lastReportedMotion: ReportedDeckMotion = .unknown
  public private(set) var lastTransportObservedAtNanoseconds: UInt64?
  public private(set) var receiveStartedAtNanoseconds: UInt64?
  public private(set) var completeDVFrames: UInt64 = 0
  public private(set) var lastCompleteDVFrameAtNanoseconds: UInt64?
  public private(set) var hasObservedCompleteDVFrame = false
  public private(set) var hasObservedCompleteDVFrameDuringConfirmedPlay = false
  public private(set) var lastCompleteDVFrameArrivedDuringConfirmedPlay = false

  public init(
    transportStaleAfterNanoseconds: UInt64 = Self.defaultTransportStaleAfterNanoseconds,
    frameGapThresholdNanoseconds: UInt64 = Self.defaultFrameGapThresholdNanoseconds
  ) {
    self.transportStaleAfterNanoseconds = transportStaleAfterNanoseconds
    self.frameGapThresholdNanoseconds = frameGapThresholdNanoseconds
  }

  /// Decodes a validated 4-byte AV/C tape-subunit transport response (TA 2004005 tables 46/47).
  public static func decodeTransport(_ response: [UInt8]?) -> ReportedDeckMotion {
    guard let bytes = response, bytes.count == 4, bytes[1] == 0x20 else { return .unknown }
    if bytes[0] == 0x0b { return .transitioning }
    guard bytes[0] == 0x0c else { return .unknown }
    switch (bytes[2], bytes[3]) {
    case (0xc3, 0x75): return .play
    case (0xc3, 0x31...0x37): return .slowForward
    case (0xc4, 0x60): return .stopped
    case (0xc3, 0x7d), (0xc3, 0x6d): return .paused
    case (0xc4, 0x45), (0xc4, 0x65): return .rewind
    case (0xc4, 0x75): return .fastForward
    case (0xc3, 0x65): return .reversePlay
    case (0xc1, 0x60): return .ejected
    case (0xc4, 0x30), (0xc4, 0x31): return .faultStop
    default: return .other
    }
  }

  public static func formatDuration(seconds: UInt64) -> String {
    if seconds < 60 {
      return "\(seconds) sec"
    }
    if seconds < 3_600 {
      let minutes = seconds / 60
      let remainder = seconds % 60
      return "\(minutes) min \(remainder) sec"
    }
    let hours = seconds / 3_600
    let minutes = (seconds / 60) % 60
    let remainder = seconds % 60
    return "\(hours) hr \(minutes) min \(remainder) sec"
  }

  public mutating func beginReceive(
    routeIdentity: String?,
    atUptimeNanoseconds instant: UInt64
  ) {
    let normalized = routeIdentity?.isEmpty == true ? nil : routeIdentity
    if normalized == nil || self.routeIdentity != normalized {
      lastReportedMotion = .unknown
      lastTransportObservedAtNanoseconds = nil
    }
    self.routeIdentity = normalized
    receiveActive = true
    hdvPayloadRecords = 0
    lastHDVPayloadAtNanoseconds = nil
    receiveStartedAtNanoseconds = instant
    completeDVFrames = 0
    lastCompleteDVFrameAtNanoseconds = nil
    hasObservedCompleteDVFrame = false
    hasObservedCompleteDVFrameDuringConfirmedPlay = false
    lastCompleteDVFrameArrivedDuringConfirmedPlay = false
  }

  public mutating func endReceive() {
    receiveActive = false
  }

  /// Clears all previous timing, frame-progress and transport state on a bus reset.
  public mutating func resetForBusReset() {
    routeIdentity = nil
    receiveActive = false
    hdvPayloadRecords = 0
    lastHDVPayloadAtNanoseconds = nil
    lastReportedMotion = .unknown
    lastTransportObservedAtNanoseconds = nil
    receiveStartedAtNanoseconds = nil
    completeDVFrames = 0
    lastCompleteDVFrameAtNanoseconds = nil
    hasObservedCompleteDVFrame = false
    hasObservedCompleteDVFrameDuringConfirmedPlay = false
    lastCompleteDVFrameArrivedDuringConfirmedPlay = false
  }

  public mutating func observeRouteChange(to newRouteIdentity: String?) {
    let normalized = newRouteIdentity?.isEmpty == true ? nil : newRouteIdentity
    guard !selectionObserved || normalized != selectedRouteIdentity else { return }
    selectionObserved = true
    selectedRouteIdentity = normalized
    // A selection change cannot rebind the active receiver's frame evidence.
    if !receiveActive { routeIdentity = normalized }
    invalidateTransport()
  }

  public mutating func invalidateTransport() {
    lastReportedMotion = .unknown
    lastTransportObservedAtNanoseconds = nil
  }

  /// Consumes an already-collected route-bound transport STATUS observation.
  /// Repeated PLAY observations refresh freshness without resetting any waiting or gap timer.
  public mutating func observeTransport(
    response: [UInt8]?,
    routeIdentity observedRoute: String,
    atUptimeNanoseconds instant: UInt64
  ) {
    guard !observedRoute.isEmpty,
      !selectionObserved || observedRoute == selectedRouteIdentity else { return }
    if !receiveActive {
      routeIdentity = observedRoute
    } else if routeIdentity != observedRoute {
      invalidateTransport()
      return
    }
    let decoded = Self.decodeTransport(response)
    guard decoded != .unknown else {
      invalidateTransport()
      return
    }
    lastReportedMotion = decoded
    lastTransportObservedAtNanoseconds = instant
  }

  /// Consumes the raw receiver's monotonic assembled-frame count (independent of preview/renderer).
  public mutating func observeCompleteDVFrames(
    _ count: UInt64,
    atUptimeNanoseconds instant: UInt64
  ) {
    guard receiveActive, count > completeDVFrames else { return }
    completeDVFrames = count
    hasObservedCompleteDVFrame = true
    lastCompleteDVFrameAtNanoseconds = instant
    let confirmedPlay = effectiveDeckMotion(atUptimeNanoseconds: instant) == .play
    lastCompleteDVFrameArrivedDuringConfirmedPlay = confirmedPlay
    if confirmedPlay {
      hasObservedCompleteDVFrameDuringConfirmedPlay = true
    }
  }

  /// Counts only source-bound payload records with supported MPEG CIP geometry.
  /// Export routing and empty envelopes cannot establish payload progress.
  public mutating func observeHDVPayloadRecords(_ count: UInt64, atUptimeNanoseconds instant: UInt64) {
    guard receiveActive, count > hdvPayloadRecords else { return }
    hdvPayloadRecords = count
    lastHDVPayloadAtNanoseconds = instant
  }

  private func elapsed(since instant: UInt64, at now: UInt64) -> UInt64 {
    now >= instant ? now - instant : 0
  }

  public func effectiveDeckMotion(atUptimeNanoseconds now: UInt64) -> ReportedDeckMotion {
    guard routeIdentity != nil, isVisibleForSelection,
      lastReportedMotion != .unknown,
      let observedAt = lastTransportObservedAtNanoseconds else {
      return .unknown
    }
    let age = now >= observedAt ? now - observedAt : 0
    guard age <= transportStaleAfterNanoseconds else { return .unknown }
    return lastReportedMotion
  }

  public func receivePhase(atUptimeNanoseconds now: UInt64) -> ReceivePhase {
    guard receiveActive else { return .inactive }
    let dvAge = lastCompleteDVFrameAtNanoseconds.map { elapsed(since: $0, at: now) }
    let hdvAge = lastHDVPayloadAtNanoseconds.map { elapsed(since: $0, at: now) }
    let receivingDV = dvAge.map { $0 < frameGapThresholdNanoseconds } ?? false
    let receivingHDV = hdvAge.map { $0 < frameGapThresholdNanoseconds } ?? false
    if receivingDV && receivingHDV { return .receivingDVAndHDV }
    if receivingDV { return .receivingCompleteDVFrames }
    if receivingHDV { return .receivingHDVPayload }
    if let hdvAge, hdvAge < (dvAge ?? .max) {
      return .noHDVPayload(elapsedSeconds: hdvAge / 1_000_000_000)
    }
    if let dvAge { return .noCompleteDVFrames(elapsedSeconds: dvAge / 1_000_000_000) }
    let age = elapsed(since: receiveStartedAtNanoseconds ?? now, at: now)
    let seconds = age >= frameGapThresholdNanoseconds ? age / 1_000_000_000 : 0
    return .waitingForFirstCompleteDVFrame(elapsedSeconds: seconds)
  }

  /// Unique post-frame gap anchor for downstream single-notification-per-gap policies.
  public var currentGapAnchorFrameCount: UInt64? {
    hasObservedCompleteDVFrame ? completeDVFrames : nil
  }

  public func postFrameGapNanoseconds(atUptimeNanoseconds now: UInt64) -> UInt64? {
    guard receiveActive, hdvPayloadRecords == 0, hasObservedCompleteDVFrame,
      let anchor = lastCompleteDVFrameAtNanoseconds else { return nil }
    let elapsed = now >= anchor ? now - anchor : 0
    return elapsed >= frameGapThresholdNanoseconds ? elapsed : nil
  }

  public func displayText(atUptimeNanoseconds now: UInt64) -> String? {
    let phase = receivePhase(atUptimeNanoseconds: now)
    guard isVisibleForSelection, let receiveText = phase.displayText else { return nil }
    let deckText = effectiveDeckMotion(atUptimeNanoseconds: now).displayText
    return "\(deckText) · \(receiveText)"
  }
}
