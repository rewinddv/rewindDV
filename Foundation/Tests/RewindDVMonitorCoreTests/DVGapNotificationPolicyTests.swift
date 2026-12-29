// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import RewindDVMonitorCore

private let playBytes: [UInt8] = [0x0c, 0x20, 0xc3, 0x75]
private let transitionPlayBytes: [UInt8] = [0x0b, 0x20, 0xc3, 0x75]
private let stopBytes: [UInt8] = [0x0c, 0x20, 0xc4, 0x60]
private let fastForwardBytes: [UInt8] = [0x0c, 0x20, 0xc4, 0x75]
private let oneSecond: UInt64 = 1_000_000_000
private let oneMinute: UInt64 = 60 * oneSecond

@Test func thresholdCatalogDefaultsToOffAndUsesExactObservationalCopy() {
  #expect(DVGapNotificationThreshold.allCases.map(\.rawValue) == [0, 1, 2, 3, 5, 10])
  #expect(DVGapNotificationThreshold.allCases.map(\.displayTitle) == [
    "Off", "1 minute", "2 minutes", "3 minutes", "5 minutes", "10 minutes",
  ])
  #expect(DVGapNotificationThreshold.off.thresholdNanoseconds == nil)
  #expect(DVGapNotificationThreshold.minutes1.thresholdNanoseconds == oneMinute)
  #expect(DVGapNotificationThreshold.minutes2.thresholdNanoseconds == 2 * oneMinute)
  #expect(DVGapNotificationThreshold.minutes3.thresholdNanoseconds == 3 * oneMinute)
  #expect(DVGapNotificationThreshold.minutes5.thresholdNanoseconds == 5 * oneMinute)
  #expect(DVGapNotificationThreshold.minutes10.thresholdNanoseconds == 10 * oneMinute)

  let threeMinuteAdvisory = DVGapAdvisory(
    threshold: .minutes3, anchorFrameCount: 90, elapsedSeconds: 180)
  #expect(
    threeMinuteAdvisory.message
      == "Deck reports PLAY. No complete DV frames for 3 minutes. Capture is still running.")
  #expect(!threeMinuteAdvisory.message.lowercased().contains("blank"))

  let oneMinuteAdvisory = DVGapAdvisory(
    threshold: .minutes1, anchorFrameCount: 30, elapsedSeconds: 60)
  #expect(
    oneMinuteAdvisory.message
      == "Deck reports PLAY. No complete DV frames for 1 minute. Capture is still running.")
}

@Test func blankLeaderAndSpinUpTransitionNeverArmGapNotification() {
  let route = "route-1"
  var status = LiveCaptureStatusState()
  var tracker = DVGapNotificationTracker()
  let counters = DVGapNotificationCounters()

  status.beginReceive(routeIdentity: route, atUptimeNanoseconds: 0)

  // Frames arriving during AV/C IN TRANSITION (0x0b) before confirmed PLAY (0x0c)
  // must not arm the gap advisory.
  status.observeTransport(response: transitionPlayBytes, routeIdentity: route, atUptimeNanoseconds: 100_000_000)
  status.observeCompleteDVFrames(2, atUptimeNanoseconds: 200_000_000)
  #expect(!status.hasObservedCompleteDVFrameDuringConfirmedPlay)
  #expect(
    tracker.evaluate(
      threshold: .minutes1, status: status, counters: counters,
      stopRequested: false, atUptimeNanoseconds: 200_000_000) == .none)
  #expect(!tracker.isArmed)

  // Confirmed PLAY begins at 1s, but no new complete DV frame arrives during PLAY.
  for second: UInt64 in 1...130 {
    let now = second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: now)
    let action = tracker.evaluate(
      threshold: .minutes1,
      status: status,
      counters: counters,
      stopRequested: false,
      atUptimeNanoseconds: now)
    #expect(action == .none)
    #expect(!tracker.isArmed)
    #expect(tracker.activeAdvisory == nil)
  }
}

@Test func exactThresholdNotifiesOncePerGapAndResetsWhenFramesResume() {
  let route = "route-1"
  var status = LiveCaptureStatusState()
  var tracker = DVGapNotificationTracker()
  let counters = DVGapNotificationCounters(dvPayloadRecords: 30_000)

  status.beginReceive(routeIdentity: route, atUptimeNanoseconds: 0)
  let firstAnchorTime: UInt64 = 10 * oneSecond
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: firstAnchorTime)
  status.observeCompleteDVFrames(120, atUptimeNanoseconds: firstAnchorTime)
  #expect(
    tracker.evaluate(
      threshold: .minutes3, status: status, counters: counters,
      stopRequested: false, atUptimeNanoseconds: firstAnchorTime) == .none)
  #expect(tracker.isArmed)

  // Keep PLAY fresh up to 1 nanosecond before the 3-minute threshold.
  for second: UInt64 in 11...189 {
    let now = second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: now)
    #expect(
      tracker.evaluate(
        threshold: .minutes3, status: status, counters: counters,
        stopRequested: false, atUptimeNanoseconds: now) == .none)
    #expect(tracker.activeAdvisory == nil)
  }

  let justBefore = firstAnchorTime + 3 * oneMinute - 1
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: justBefore)
  #expect(
    tracker.evaluate(
      threshold: .minutes3, status: status, counters: counters,
      stopRequested: false, atUptimeNanoseconds: justBefore) == .none)
  #expect(tracker.activeAdvisory == nil)

  // Exact 3-minute boundary fires once.
  let exactThreshold = firstAnchorTime + 3 * oneMinute
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: exactThreshold)
  let fired = tracker.evaluate(
    threshold: .minutes3, status: status, counters: counters,
    stopRequested: false, atUptimeNanoseconds: exactThreshold)
  guard case .notifyOnce(let advisory) = fired else {
    Issue.record("Expected .notifyOnce at exact threshold boundary")
    return
  }
  #expect(advisory.elapsedSeconds == 180)
  #expect(advisory.anchorFrameCount == 120)
  #expect(
    advisory.message
      == "Deck reports PLAY. No complete DV frames for 3 minutes. Capture is still running.")
  #expect(tracker.activeAdvisory == advisory)

  // Subsequent polls in the same gap keep the advisory active without re-notifying.
  let laterInSameGap = exactThreshold + 15 * oneSecond
  for t in stride(from: exactThreshold + oneSecond, through: laterInSameGap, by: Int(oneSecond)) {
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: t)
    #expect(
      tracker.evaluate(
        threshold: .minutes3, status: status, counters: counters,
        stopRequested: false, atUptimeNanoseconds: t) == .none)
  }
  #expect(tracker.activeAdvisory?.message == advisory.message)

  // Resumed complete DV frames immediately clear the advisory and rearm on the new frame.
  let resumeTime = laterInSameGap + oneSecond
  let resumedCounters = DVGapNotificationCounters(dvPayloadRecords: 37_500)
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: resumeTime)
  status.observeCompleteDVFrames(150, atUptimeNanoseconds: resumeTime)
  #expect(
    tracker.evaluate(
      threshold: .minutes3, status: status, counters: resumedCounters,
      stopRequested: false, atUptimeNanoseconds: resumeTime) == .none)
  #expect(tracker.activeAdvisory == nil)
  #expect(tracker.isArmed)

  // A second distinct gap after frame 150 notifies once again at its threshold,
  // even if currentAdvisory is inspected first during a delayed-delivery re-check.
  for second in 1...179 {
    let t = resumeTime + UInt64(second) * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: t)
    #expect(
      tracker.evaluate(
        threshold: .minutes3, status: status, counters: resumedCounters,
        stopRequested: false, atUptimeNanoseconds: t) == .none)
  }
  let secondThreshold = resumeTime + 3 * oneMinute
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: secondThreshold)
  let previewedSecond = tracker.currentAdvisory(
    threshold: .minutes3, status: status, counters: resumedCounters,
    stopRequested: false, atUptimeNanoseconds: secondThreshold)
  #expect(previewedSecond?.anchorFrameCount == 150)
  let secondFired = tracker.evaluate(
    threshold: .minutes3, status: status, counters: resumedCounters,
    stopRequested: false, atUptimeNanoseconds: secondThreshold)
  guard case .notifyOnce(let secondAdvisory) = secondFired else {
    Issue.record("Expected .notifyOnce for second distinct gap")
    return
  }
  #expect(secondAdvisory.anchorFrameCount == 150)
}

@Test func lossWithProgressPartialPayloadAndPressureDisarmUntilSubsequentCleanFrame() {
  let route = "route-1"
  var status = LiveCaptureStatusState()
  var tracker = DVGapNotificationTracker()

  status.beginReceive(routeIdentity: route, atUptimeNanoseconds: 0)
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: oneSecond)
  status.observeCompleteDVFrames(10, atUptimeNanoseconds: oneSecond)
  _ = tracker.evaluate(
    threshold: .minutes1,
    status: status,
    counters: DVGapNotificationCounters(dvPayloadRecords: 2_500),
    stopRequested: false,
    atUptimeNanoseconds: oneSecond)
  #expect(tracker.isArmed)

  // 1. Loss and frame progress arriving together: loss wins and disarms.
  let dirtyProgressTime = 2 * oneSecond
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: dirtyProgressTime)
  status.observeCompleteDVFrames(12, atUptimeNanoseconds: dirtyProgressTime)
  let dirtyCounters = DVGapNotificationCounters(incompleteFrames: 1, dvPayloadRecords: 3_000)
  #expect(
    tracker.evaluate(
      threshold: .minutes1, status: status, counters: dirtyCounters,
      stopRequested: false, atUptimeNanoseconds: dirtyProgressTime) == .none)
  #expect(!tracker.isArmed)
  for second: UInt64 in 3...70 {
    let now = second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: now)
    #expect(
      tracker.evaluate(
        threshold: .minutes1, status: status, counters: dirtyCounters,
        stopRequested: false, atUptimeNanoseconds: now) == .none)
  }

  // 2. Subsequent clean frame rearms (past dropout stays in incompleteFrames == 1).
  let rearmTime: UInt64 = 75 * oneSecond
  let rearmedCounters = DVGapNotificationCounters(incompleteFrames: 1, dvPayloadRecords: 3_250)
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: rearmTime)
  status.observeCompleteDVFrames(13, atUptimeNanoseconds: rearmTime)
  _ = tracker.evaluate(
    threshold: .minutes1, status: status, counters: rearmedCounters,
    stopRequested: false, atUptimeNanoseconds: rearmTime)
  #expect(tracker.isArmed)

  // 3. Partial DV payload without a completed frame (all 4 loss counters remain flat!) disarms.
  let partialPayloadCounters = DVGapNotificationCounters(
    incompleteFrames: 1, dvPayloadRecords: 3_280)
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: 76 * oneSecond)
  _ = tracker.evaluate(
    threshold: .minutes1, status: status, counters: partialPayloadCounters,
    stopRequested: false, atUptimeNanoseconds: 76 * oneSecond)
  #expect(!tracker.isArmed)
  for second: UInt64 in 77...140 {
    let now = second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: now)
    #expect(
      tracker.evaluate(
        threshold: .minutes1, status: status, counters: partialPayloadCounters,
        stopRequested: false, atUptimeNanoseconds: now) == .none)
  }

  // 4. Buffered partial DV frame alongside frame progress also disarms.
  let partialBufferTime: UInt64 = 145 * oneSecond
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: partialBufferTime)
  status.observeCompleteDVFrames(14, atUptimeNanoseconds: partialBufferTime)
  _ = tracker.evaluate(
    threshold: .minutes1,
    status: status,
    counters: DVGapNotificationCounters(
      incompleteFrames: 1, dvPayloadRecords: 3_550, hasPartialDVFrame: true),
    stopRequested: false,
    atUptimeNanoseconds: partialBufferTime)
  #expect(!tracker.isArmed)

  // 5. Rearm on clean frame 15, then writer pressure disarms and STAYS disarmed
  // even after pressure clears, until a subsequent clean frame (16) arrives.
  let frame15Time: UInt64 = 150 * oneSecond
  let clean15Counters = DVGapNotificationCounters(incompleteFrames: 1, dvPayloadRecords: 3_750)
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: frame15Time)
  status.observeCompleteDVFrames(15, atUptimeNanoseconds: frame15Time)
  _ = tracker.evaluate(
    threshold: .minutes1, status: status, counters: clean15Counters,
    stopRequested: false, atUptimeNanoseconds: frame15Time)
  #expect(tracker.isArmed)

  // Pressure flares briefly at 155s, then clears at 156s without a new frame.
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: 155 * oneSecond)
  _ = tracker.evaluate(
    threshold: .minutes1,
    status: status,
    counters: DVGapNotificationCounters(
      incompleteFrames: 1, dvPayloadRecords: 3_750,
      writerUnderPressure: true, writerPressureObservations: 1),
    stopRequested: false,
    atUptimeNanoseconds: 155 * oneSecond)
  #expect(!tracker.isArmed)

  let pressureClearedCounters = DVGapNotificationCounters(
    incompleteFrames: 1, dvPayloadRecords: 3_750,
    writerUnderPressure: false, writerPressureObservations: 1)
  for second: UInt64 in 156...220 {
    let now = second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: now)
    #expect(
      tracker.evaluate(
        threshold: .minutes1, status: status, counters: pressureClearedCounters,
        stopRequested: false, atUptimeNanoseconds: now) == .none)
    #expect(!tracker.isArmed)
  }

  // Subsequent clean frame 16 rearms despite past dropout & past pressure observation,
  // and notifies once on the following clean gap.
  let frame16Time: UInt64 = 225 * oneSecond
  let clean16Counters = DVGapNotificationCounters(
    incompleteFrames: 1, dvPayloadRecords: 4_000,
    writerUnderPressure: false, writerPressureObservations: 1)
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: frame16Time)
  status.observeCompleteDVFrames(16, atUptimeNanoseconds: frame16Time)
  _ = tracker.evaluate(
    threshold: .minutes1, status: status, counters: clean16Counters,
    stopRequested: false, atUptimeNanoseconds: frame16Time)
  #expect(tracker.isArmed)

  for second: UInt64 in 1...59 {
    let now = frame16Time + second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: now)
    #expect(
      tracker.evaluate(
        threshold: .minutes1, status: status, counters: clean16Counters,
        stopRequested: false, atUptimeNanoseconds: now) == .none)
  }
  let cleanGapThreshold = frame16Time + oneMinute
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: cleanGapThreshold)
  let action = tracker.evaluate(
    threshold: .minutes1, status: status, counters: clean16Counters,
    stopRequested: false, atUptimeNanoseconds: cleanGapThreshold)
  guard case .notifyOnce(let advisory) = action else {
    Issue.record("Expected clean gap after subsequent clean frame 16 to notify once")
    return
  }
  #expect(advisory.anchorFrameCount == 16)
}

@Test func stalePlayNonPlayRouteChangeMixedHDVBusResetAndStopDisarmUntilCleanFrame() {
  let route = "route-1"
  var status = LiveCaptureStatusState()
  var tracker = DVGapNotificationTracker()
  let counters = DVGapNotificationCounters()

  status.beginReceive(routeIdentity: route, atUptimeNanoseconds: 0)
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: oneSecond)
  status.observeCompleteDVFrames(25, atUptimeNanoseconds: oneSecond)
  _ = tracker.evaluate(
    threshold: .minutes1, status: status, counters: counters,
    stopRequested: false, atUptimeNanoseconds: oneSecond)
  #expect(tracker.isArmed)

  // 1. Stale PLAY (>5s without fresh PLAY, or slow poll/receipt save >5s after poll start)
  // disarms, and returning to fresh PLAY without a new complete DV frame remains disarmed.
  let staleTime = 8 * oneSecond
  #expect(status.effectiveDeckMotion(atUptimeNanoseconds: staleTime) == .unknown)
  #expect(
    tracker.evaluate(
      threshold: .minutes1, status: status, counters: counters,
      stopRequested: false, atUptimeNanoseconds: staleTime) == .none)
  #expect(!tracker.isArmed)

  // Slow poll / slow receipt write: PLAY report stamped at poll start (1s) evaluated
  // after >5s (7s) also disarms even on a freshly armed tracker.
  var slowPollStatus = LiveCaptureStatusState()
  var slowPollTracker = DVGapNotificationTracker()
  slowPollStatus.beginReceive(routeIdentity: route, atUptimeNanoseconds: 0)
  slowPollStatus.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: oneSecond)
  slowPollStatus.observeCompleteDVFrames(25, atUptimeNanoseconds: oneSecond)
  _ = slowPollTracker.evaluate(
    threshold: .minutes1, status: slowPollStatus, counters: counters,
    stopRequested: false, atUptimeNanoseconds: oneSecond)
  #expect(slowPollTracker.isArmed)
  slowPollStatus.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: 2 * oneSecond)
  _ = slowPollTracker.evaluate(
    threshold: .minutes1, status: slowPollStatus, counters: counters,
    stopRequested: false, atUptimeNanoseconds: 8 * oneSecond)
  #expect(!slowPollTracker.isArmed)

  // Frame arriving while PLAY is stale (after an earlier confirmed-PLAY frame) must
  // not rearm even if evaluate is next called only after fresh PLAY returns.
  slowPollStatus.observeCompleteDVFrames(30, atUptimeNanoseconds: 9 * oneSecond)
  #expect(!slowPollStatus.lastCompleteDVFrameArrivedDuringConfirmedPlay)
  slowPollStatus.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: 10 * oneSecond)
  _ = slowPollTracker.evaluate(
    threshold: .minutes1, status: slowPollStatus, counters: counters,
    stopRequested: false, atUptimeNanoseconds: 10 * oneSecond)
  #expect(!slowPollTracker.isArmed)

  for second: UInt64 in 9...75 {
    let now = second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: now)
    #expect(
      tracker.evaluate(
        threshold: .minutes1, status: status, counters: counters,
        stopRequested: false, atUptimeNanoseconds: now) == .none)
    #expect(!tracker.isArmed)
  }

  // Rearm on clean frame 30, then test non-PLAY (FAST FORWARD) disarming.
  let frame30Time = 80 * oneSecond
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: frame30Time)
  status.observeCompleteDVFrames(30, atUptimeNanoseconds: frame30Time)
  _ = tracker.evaluate(
    threshold: .minutes1, status: status, counters: counters,
    stopRequested: false, atUptimeNanoseconds: frame30Time)
  #expect(tracker.isArmed)

  status.observeTransport(response: fastForwardBytes, routeIdentity: route, atUptimeNanoseconds: 82 * oneSecond)
  _ = tracker.evaluate(
    threshold: .minutes1, status: status, counters: counters,
    stopRequested: false, atUptimeNanoseconds: 82 * oneSecond)
  #expect(!tracker.isArmed)

  // Rearm on clean frame 35, trigger active advisory, then verify STOP, mixed/HDV,
  // route change, supervisedPass, and bus reset disarm immediately.
  let frame35Time = 90 * oneSecond
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: frame35Time)
  status.observeCompleteDVFrames(35, atUptimeNanoseconds: frame35Time)
  for second: UInt64 in 0...59 {
    let now = frame35Time + second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: now)
    _ = tracker.evaluate(
      threshold: .minutes1, status: status, counters: counters,
      stopRequested: false, atUptimeNanoseconds: now)
  }

  // Simultaneous manual STOP at exact threshold wins and disarms.
  let threshold35 = frame35Time + oneMinute
  status.observeTransport(response: playBytes, routeIdentity: route, atUptimeNanoseconds: threshold35)
  var stopTracker = tracker
  #expect(
    stopTracker.evaluate(
      threshold: .minutes1, status: status, counters: counters,
      stopRequested: true, atUptimeNanoseconds: threshold35) == .none)
  #expect(!stopTracker.isArmed && stopTracker.activeAdvisory == nil)

  // Supervised pass disarms.
  var supervisedTracker = tracker
  #expect(
    supervisedTracker.evaluate(
      threshold: .minutes1, status: status, counters: counters,
      stopRequested: false, supervisedPass: true, atUptimeNanoseconds: threshold35) == .none)
  #expect(!supervisedTracker.isArmed && supervisedTracker.activeAdvisory == nil)

  // Mixed / HDV input disarms.
  var mixedTracker = tracker
  #expect(
    mixedTracker.evaluate(
      threshold: .minutes1, status: status,
      counters: DVGapNotificationCounters(hasMixedOrHDVInput: true),
      stopRequested: false, atUptimeNanoseconds: threshold35) == .none)
  #expect(!mixedTracker.isArmed && mixedTracker.activeAdvisory == nil)

  // Route change disarms.
  var routeChangedStatus = status
  routeChangedStatus.observeRouteChange(to: "other-route")
  var routeTracker = tracker
  #expect(
    routeTracker.evaluate(
      threshold: .minutes1, status: routeChangedStatus, counters: counters,
      stopRequested: false, atUptimeNanoseconds: threshold35) == .none)
  #expect(!routeTracker.isArmed && routeTracker.activeAdvisory == nil)

  // Without disarm triggers, threshold fires once; then bus reset clears arming
  // and allows segment 2 to notify cleanly even at the same anchor frame count (35).
  let fired = tracker.evaluate(
    threshold: .minutes1, status: status, counters: counters,
    stopRequested: false, atUptimeNanoseconds: threshold35)
  if case .notifyOnce = fired {} else { Issue.record("Expected .notifyOnce") }
  #expect(tracker.activeAdvisory != nil)

  status.resetForBusReset()
  let seg2Route = "route-2"
  let seg2Start: UInt64 = 300 * oneSecond
  status.beginReceive(routeIdentity: seg2Route, atUptimeNanoseconds: seg2Start)
  status.observeTransport(response: playBytes, routeIdentity: seg2Route, atUptimeNanoseconds: seg2Start + oneSecond)
  #expect(
    tracker.evaluate(
      threshold: .minutes1, status: status, counters: counters,
      stopRequested: false, atUptimeNanoseconds: seg2Start + oneSecond) == .none)
  #expect(!tracker.isArmed && tracker.activeAdvisory == nil)

  let seg2Anchor = seg2Start + 5 * oneSecond
  status.observeTransport(response: playBytes, routeIdentity: seg2Route, atUptimeNanoseconds: seg2Anchor)
  status.observeCompleteDVFrames(35, atUptimeNanoseconds: seg2Anchor)
  for second: UInt64 in 0...59 {
    let now = seg2Anchor + second * oneSecond
    status.observeTransport(response: playBytes, routeIdentity: seg2Route, atUptimeNanoseconds: now)
    _ = tracker.evaluate(
      threshold: .minutes1, status: status, counters: counters,
      stopRequested: false, atUptimeNanoseconds: now)
  }
  let seg2Threshold = seg2Anchor + oneMinute
  status.observeTransport(response: playBytes, routeIdentity: seg2Route, atUptimeNanoseconds: seg2Threshold)
  let seg2Fired = tracker.evaluate(
    threshold: .minutes1, status: status, counters: counters,
    stopRequested: false, atUptimeNanoseconds: seg2Threshold)
  guard case .notifyOnce(let seg2Advisory) = seg2Fired else {
    Issue.record("Expected segment 2 to notify even at matching anchor frame count 35")
    return
  }
  #expect(seg2Advisory.anchorFrameCount == 35)
}
