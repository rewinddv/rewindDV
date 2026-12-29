// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Session-only operator threshold for the optional DV no-frame gap advisory
/// during Automated Whole Tape Capture.
public enum DVGapNotificationThreshold: Int, CaseIterable, Equatable, Sendable, Identifiable {
  case off = 0
  case minutes1 = 1
  case minutes2 = 2
  case minutes3 = 3
  case minutes5 = 5
  case minutes10 = 10

  public var id: Int { rawValue }

  public var thresholdNanoseconds: UInt64? {
    guard self != .off else { return nil }
    return UInt64(rawValue) * 60 * 1_000_000_000
  }

  public var displayTitle: String {
    switch self {
    case .off:
      "Off"
    case .minutes1:
      "1 minute"
    case .minutes2, .minutes3, .minutes5, .minutes10:
      "\(rawValue) minutes"
    }
  }

  public var durationDescription: String {
    switch self {
    case .off:
      "0 minutes"
    case .minutes1:
      "1 minute"
    case .minutes2, .minutes3, .minutes5, .minutes10:
      "\(rawValue) minutes"
    }
  }
}

/// Per-segment receive loss, partial-payload, media-format, and storage-pressure
/// observations paired with `LiveCaptureStatusState`.
public struct DVGapNotificationCounters: Equatable, Sendable {
  public var knownDroppedPackets: UInt64
  public var incompleteFrames: UInt64
  public var continuityBreaks: UInt64
  public var rejectedPackets: UInt64
  public var dvPayloadRecords: UInt64
  public var hasPartialDVFrame: Bool
  public var writerUnderPressure: Bool
  public var writerPressureObservations: UInt64
  public var hasMixedOrHDVInput: Bool

  public init(
    knownDroppedPackets: UInt64 = 0,
    incompleteFrames: UInt64 = 0,
    continuityBreaks: UInt64 = 0,
    rejectedPackets: UInt64 = 0,
    dvPayloadRecords: UInt64 = 0,
    hasPartialDVFrame: Bool = false,
    writerUnderPressure: Bool = false,
    writerPressureObservations: UInt64 = 0,
    hasMixedOrHDVInput: Bool = false
  ) {
    self.knownDroppedPackets = knownDroppedPackets
    self.incompleteFrames = incompleteFrames
    self.continuityBreaks = continuityBreaks
    self.rejectedPackets = rejectedPackets
    self.dvPayloadRecords = dvPayloadRecords
    self.hasPartialDVFrame = hasPartialDVFrame
    self.writerUnderPressure = writerUnderPressure
    self.writerPressureObservations = writerPressureObservations
    self.hasMixedOrHDVInput = hasMixedOrHDVInput
  }

  public func hasNewLoss(since baseline: Self) -> Bool {
    knownDroppedPackets > baseline.knownDroppedPackets
      || incompleteFrames > baseline.incompleteFrames
      || continuityBreaks > baseline.continuityBreaks
      || rejectedPackets > baseline.rejectedPackets
  }
}

/// Observational advisory for a sustained absence of complete DV frames while
/// the selected deck continues reporting confirmed forward `PLAY`.
///
/// Never attributes the gap to blank tape or end-of-tape, and never initiates
/// transport commands or stops reception.
public struct DVGapAdvisory: Equatable, Sendable {
  public static let notificationTitle = "No complete DV frames during PLAY"

  public let threshold: DVGapNotificationThreshold
  public let anchorFrameCount: UInt64
  public let elapsedSeconds: UInt64
  public let message: String

  public init(
    threshold: DVGapNotificationThreshold,
    anchorFrameCount: UInt64,
    elapsedSeconds: UInt64
  ) {
    self.threshold = threshold
    self.anchorFrameCount = anchorFrameCount
    self.elapsedSeconds = elapsedSeconds
    self.message =
      "Deck reports PLAY. No complete DV frames for \(threshold.durationDescription). Capture is still running."
  }
}

public enum DVGapNotificationAction: Equatable, Sendable {
  case none
  case notifyOnce(DVGapAdvisory)
}

/// Tracks per-gap arming and disarming across receive batches and transport
/// observations.
///
/// Arms only when a new complete DV frame arrives cleanly during fresh,
/// confirmed forward `PLAY` on the same route in the current segment. Disarms
/// on loss, partial DV payload without a completed frame, writer pressure,
/// stale/uncertain/non-`PLAY` transport, route changes, resets, or mixed/HDV
/// input, requiring a subsequent clean complete DV frame to rearm.
public struct DVGapArmingState: Equatable, Sendable {
  fileprivate struct SegmentKey: Equatable, Sendable {
    let routeIdentity: String?
    let receiveStartedAtNanoseconds: UInt64?
  }

  fileprivate var trackedSegment: SegmentKey?
  private var lastCompleteDVFrames: UInt64 = 0
  private var lastCounters = DVGapNotificationCounters()
  public private(set) var armedAnchorFrameCount: UInt64?
  public private(set) var armedAnchorAtNanoseconds: UInt64?

  public init() {}

  public var isArmed: Bool { armedAnchorFrameCount != nil }

  public mutating func reset() {
    trackedSegment = nil
    lastCompleteDVFrames = 0
    lastCounters = DVGapNotificationCounters()
    armedAnchorFrameCount = nil
    armedAnchorAtNanoseconds = nil
  }

  public mutating func disarm() {
    armedAnchorFrameCount = nil
    armedAnchorAtNanoseconds = nil
  }

  public mutating func observe(
    status: LiveCaptureStatusState,
    counters: DVGapNotificationCounters,
    atUptimeNanoseconds now: UInt64
  ) {
    guard status.receiveActive else {
      reset()
      return
    }

    let segment = SegmentKey(
      routeIdentity: status.routeIdentity,
      receiveStartedAtNanoseconds: status.receiveStartedAtNanoseconds)
    if trackedSegment != segment || status.completeDVFrames < lastCompleteDVFrames {
      trackedSegment = segment
      lastCompleteDVFrames = 0
      lastCounters = DVGapNotificationCounters()
      disarm()
    }

    let framesAdvanced = status.completeDVFrames > lastCompleteDVFrames
    let counterLoss = counters.hasNewLoss(since: lastCounters)
    let pressureOccurred =
      counters.writerUnderPressure
      || counters.writerPressureObservations > lastCounters.writerPressureObservations
    let partialPayloadWithoutFrame =
      !framesAdvanced && counters.dvPayloadRecords > lastCounters.dvPayloadRecords
    let freshConfirmedPlay =
      status.isVisibleForSelection
      && status.effectiveDeckMotion(atUptimeNanoseconds: now) == .play
      && status.hasObservedCompleteDVFrameDuringConfirmedPlay
    let mixedOrHDV = status.hdvPayloadRecords > 0 || counters.hasMixedOrHDVInput

    lastCompleteDVFrames = status.completeDVFrames
    lastCounters = counters

    if !freshConfirmedPlay
      || mixedOrHDV
      || pressureOccurred
      || counterLoss
      || partialPayloadWithoutFrame
      || counters.hasPartialDVFrame
    {
      disarm()
      return
    }

    if framesAdvanced, status.lastCompleteDVFrameArrivedDuringConfirmedPlay {
      armedAnchorFrameCount = status.completeDVFrames
      armedAnchorAtNanoseconds = status.lastCompleteDVFrameAtNanoseconds ?? now
    }
  }
}

/// Atomic per-poll observation combining transport/frame state with per-batch
/// receive counters and live arming state.
public struct DVGapObservationSnapshot: Equatable, Sendable {
  public var status: LiveCaptureStatusState
  public var counters: DVGapNotificationCounters
  public var preObservedArming: DVGapArmingState?

  public init(
    status: LiveCaptureStatusState = .init(),
    counters: DVGapNotificationCounters = .init(),
    preObservedArming: DVGapArmingState? = nil
  ) {
    self.status = status
    self.counters = counters
    self.preObservedArming = preObservedArming
  }
}

/// Evaluates whether Automated Whole Tape Capture should emit a single
/// macOS/in-app gap advisory for the current DV capture segment.
public struct DVGapNotificationTracker: Equatable, Sendable {
  private struct GapIdentity: Equatable, Sendable {
    let segment: DVGapArmingState.SegmentKey
    let anchorFrameCount: UInt64
  }

  private var arming = DVGapArmingState()
  private var notifiedGap: GapIdentity?
  public private(set) var activeAdvisory: DVGapAdvisory?

  public init() {}

  public var isArmed: Bool { arming.isArmed }

  public mutating func reset() {
    arming.reset()
    notifiedGap = nil
    activeAdvisory = nil
  }

  /// Refreshes live arming and `activeAdvisory` without marking the current gap
  /// as notified, used for mid-sleep banner clearing and delayed-delivery
  /// eligibility re-checks.
  public mutating func currentAdvisory(
    threshold: DVGapNotificationThreshold,
    status: LiveCaptureStatusState,
    counters: DVGapNotificationCounters,
    preObservedArming: DVGapArmingState? = nil,
    stopRequested: Bool,
    supervisedPass: Bool = false,
    atUptimeNanoseconds now: UInt64
  ) -> DVGapAdvisory? {
    if let preObservedArming {
      arming = preObservedArming
    }
    arming.observe(status: status, counters: counters, atUptimeNanoseconds: now)

    if stopRequested || supervisedPass {
      arming.disarm()
      activeAdvisory = nil
      return nil
    }

    guard let thresholdNanoseconds = threshold.thresholdNanoseconds,
      arming.trackedSegment != nil,
      let anchorFrameCount = arming.armedAnchorFrameCount,
      let gapNanoseconds = status.postFrameGapNanoseconds(atUptimeNanoseconds: now),
      gapNanoseconds >= thresholdNanoseconds
    else {
      activeAdvisory = nil
      return nil
    }

    let advisory = DVGapAdvisory(
      threshold: threshold,
      anchorFrameCount: anchorFrameCount,
      elapsedSeconds: gapNanoseconds / 1_000_000_000)
    activeAdvisory = advisory
    return advisory
  }

  public mutating func evaluate(
    threshold: DVGapNotificationThreshold,
    status: LiveCaptureStatusState,
    counters: DVGapNotificationCounters,
    preObservedArming: DVGapArmingState? = nil,
    stopRequested: Bool,
    supervisedPass: Bool = false,
    atUptimeNanoseconds now: UInt64
  ) -> DVGapNotificationAction {
    guard let advisory = currentAdvisory(
      threshold: threshold,
      status: status,
      counters: counters,
      preObservedArming: preObservedArming,
      stopRequested: stopRequested,
      supervisedPass: supervisedPass,
      atUptimeNanoseconds: now),
      let segment = arming.trackedSegment
    else {
      return .none
    }

    let gap = GapIdentity(segment: segment, anchorFrameCount: advisory.anchorFrameCount)
    if notifiedGap == gap {
      return .none
    }
    notifiedGap = gap
    return .notifyOnce(advisory)
  }
}
