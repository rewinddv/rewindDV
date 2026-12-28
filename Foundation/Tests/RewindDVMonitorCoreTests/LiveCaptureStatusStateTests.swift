// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import RewindDVMonitorCore

private let playBytes: [UInt8] = [0x0c, 0x20, 0xc3, 0x75]
private let playTransitionBytes: [UInt8] = [0x0b, 0x20, 0xc3, 0x75]
private let stopBytes: [UInt8] = [0x0c, 0x20, 0xc4, 0x60]
private let pauseBytes: [UInt8] = [0x0c, 0x20, 0xc3, 0x7d]
private let rewindBytes: [UInt8] = [0x0c, 0x20, 0xc4, 0x65]
private let fastForwardBytes: [UInt8] = [0x0c, 0x20, 0xc4, 0x75]
private let routeA = "576537095852663628:123:1:1:7:1"
private let routeB = "576537095852663628:123:1:2:8:1"
private let oneSecond: UInt64 = 1_000_000_000

@Test func blankLeaderShowsWaitingBeforeFirstCompleteFrameAndTransitionsOnArrival() {
  var state = LiveCaptureStatusState()
  #expect(state.displayText(atUptimeNanoseconds: 0) == nil)

  state.beginReceive(routeIdentity: routeA, atUptimeNanoseconds: 10 * oneSecond)
  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: 10 * oneSecond)
  #expect(
    state.displayText(atUptimeNanoseconds: 10 * oneSecond + 500_000_000)
      == "Deck reports PLAY · Waiting for first complete DV frame")

  // Repeated PLAY status polls during a blank leader must not reset the waiting duration.
  for second in 1...14 {
    state.observeTransport(
      response: playBytes,
      routeIdentity: routeA,
      atUptimeNanoseconds: (10 + UInt64(second)) * oneSecond)
  }
  #expect(
    state.displayText(atUptimeNanoseconds: 24 * oneSecond)
      == "Deck reports PLAY · Waiting for first complete DV frame (14 sec)")
  #expect(!state.hasObservedCompleteDVFrame)
  #expect(!state.hasObservedCompleteDVFrameDuringConfirmedPlay)
  #expect(state.postFrameGapNanoseconds(atUptimeNanoseconds: 24 * oneSecond) == nil)

  // First complete DV frame arrives during confirmed PLAY.
  state.observeCompleteDVFrames(1, atUptimeNanoseconds: 24 * oneSecond + 200_000_000)
  #expect(state.hasObservedCompleteDVFrame)
  #expect(state.hasObservedCompleteDVFrameDuringConfirmedPlay)
  #expect(
    state.displayText(atUptimeNanoseconds: 24 * oneSecond + 500_000_000)
      == "Deck reports PLAY · Receiving complete DV frames")
}

@Test func repeatedPlayReportsPreserveMidCaptureGapTimerAndResumedFramesResetIt() {
  var state = LiveCaptureStatusState()
  let start = 100 * oneSecond
  state.beginReceive(routeIdentity: routeA, atUptimeNanoseconds: start)
  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: start)
  state.observeCompleteDVFrames(300, atUptimeNanoseconds: start + 10 * oneSecond)
  #expect(state.currentGapAnchorFrameCount == 300)

  // Simulate 1 min 12 sec without new complete DV frames while 1 Hz PLAY reports continue.
  let gapBase = start + 10 * oneSecond
  for second in 1...72 {
    state.observeTransport(
      response: playBytes,
      routeIdentity: routeA,
      atUptimeNanoseconds: gapBase + UInt64(second) * oneSecond)
    // Status-only batches with unchanged frame count must not reset the gap timer.
    state.observeCompleteDVFrames(300, atUptimeNanoseconds: gapBase + UInt64(second) * oneSecond)
  }

  let at72Seconds = gapBase + 72 * oneSecond
  #expect(
    state.displayText(atUptimeNanoseconds: at72Seconds)
      == "Deck reports PLAY · No complete DV frames for 1 min 12 sec")
  #expect(state.postFrameGapNanoseconds(atUptimeNanoseconds: at72Seconds) == 72 * oneSecond)

  // Complete DV frames resume -> gap clears immediately and gap anchor advances for any future gap.
  let resumeAt = at72Seconds + 33_366_667
  state.observeCompleteDVFrames(301, atUptimeNanoseconds: resumeAt)
  #expect(
    state.displayText(atUptimeNanoseconds: resumeAt + 200_000_000)
      == "Deck reports PLAY · Receiving complete DV frames")
  #expect(state.postFrameGapNanoseconds(atUptimeNanoseconds: resumeAt + 200_000_000) == nil)
  #expect(state.currentGapAnchorFrameCount == 301)

  // A later second gap starts counting fresh from 0 rather than carrying the prior 72 sec.
  let secondGapAt5s = resumeAt + 5 * oneSecond
  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: secondGapAt5s)
  #expect(
    state.displayText(atUptimeNanoseconds: secondGapAt5s)
      == "Deck reports PLAY · No complete DV frames for 5 sec")
}

@Test func staleTransportAndRouteChangesDegradeDeckMotionToUnknown() {
  var state = LiveCaptureStatusState(transportStaleAfterNanoseconds: 5 * oneSecond)
  let t0 = 50 * oneSecond
  state.beginReceive(routeIdentity: routeA, atUptimeNanoseconds: t0)
  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: t0)
  state.observeCompleteDVFrames(10, atUptimeNanoseconds: t0 + oneSecond)

  // Fresh at exactly 5 seconds; stale past 5 seconds.
  state.observeCompleteDVFrames(150, atUptimeNanoseconds: t0 + 5 * oneSecond)
  #expect(
    state.displayText(atUptimeNanoseconds: t0 + 5 * oneSecond)
      == "Deck reports PLAY · Receiving complete DV frames")

  state.observeCompleteDVFrames(180, atUptimeNanoseconds: t0 + 6 * oneSecond)
  #expect(
    state.displayText(atUptimeNanoseconds: t0 + 6 * oneSecond)
      == "Deck motion unknown · Receiving complete DV frames")

  // Refreshing PLAY on routeA restores PLAY, then a report from routeB or route change clears to unknown.
  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: t0 + 7 * oneSecond)
  #expect(state.effectiveDeckMotion(atUptimeNanoseconds: t0 + 7 * oneSecond) == .play)

  state.observeTransport(response: playBytes, routeIdentity: routeB, atUptimeNanoseconds: t0 + 8 * oneSecond)
  #expect(state.effectiveDeckMotion(atUptimeNanoseconds: t0 + 8 * oneSecond) == .unknown)

  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: t0 + 9 * oneSecond)
  #expect(state.effectiveDeckMotion(atUptimeNanoseconds: t0 + 9 * oneSecond) == .play)
  state.observeRouteChange(to: routeB)
  state.observeTransport(response: playBytes, routeIdentity: routeB, atUptimeNanoseconds: t0 + 9 * oneSecond)
  #expect(state.routeIdentity == routeA)
  #expect(state.displayText(atUptimeNanoseconds: t0 + 9 * oneSecond) == nil)
  state.observeRouteChange(to: routeA)
  #expect(state.effectiveDeckMotion(atUptimeNanoseconds: t0 + 9 * oneSecond) == .unknown)
  state.observeTransport(response: playBytes, routeIdentity: routeB, atUptimeNanoseconds: t0 + 9 * oneSecond)
  #expect(state.effectiveDeckMotion(atUptimeNanoseconds: t0 + 9 * oneSecond) == .unknown)
  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: t0 + 9 * oneSecond)
  #expect(state.effectiveDeckMotion(atUptimeNanoseconds: t0 + 9 * oneSecond) == .play)
}

@Test func previewFreezeDoesNotStartGapTimerWhileCompleteFramesContinueArriving() {
  var signal = LiveSignalPresentation()
  var status = LiveCaptureStatusState()
  let t0 = 10 * oneSecond

  signal.begin(at: 10.0)
  status.beginReceive(routeIdentity: routeA, atUptimeNanoseconds: t0)
  status.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: t0)

  // Preview fails/freezes while raw receiver continues assembling 30 fps complete DV frames.
  for index in 1...120 {
    let timeSeconds = 10.0 + Double(index) / 30.0
    let timeNs = t0 + UInt64(index) * 33_333_333
    signal.observePackets(UInt64(index * 300), at: timeSeconds)
    signal.observeFrame(at: timeSeconds)
    signal.videoFailedToPresent()
    if index.isMultiple(of: 30) {
      status.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: timeNs)
    }
    status.observeCompleteDVFrames(UInt64(index), atUptimeNanoseconds: timeNs)
    #expect(
      status.displayText(atUptimeNanoseconds: timeNs)
        == "Deck reports PLAY · Receiving complete DV frames")
    #expect(status.postFrameGapNanoseconds(atUptimeNanoseconds: timeNs) == nil)
  }

  // Preview recovery warning remains distinct on LiveSignalPresentation while gap timer stays off.
  #expect(signal.state(at: 14.0) == .videoRecovering)
}

@Test func busResetClearsPriorTimingAndTransportState() {
  var state = LiveCaptureStatusState()
  let t0 = 20 * oneSecond
  state.beginReceive(routeIdentity: routeA, atUptimeNanoseconds: t0)
  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: t0)
  state.observeCompleteDVFrames(90, atUptimeNanoseconds: t0 + 3 * oneSecond)
  #expect(state.hasObservedCompleteDVFrame)
  #expect(state.hasObservedCompleteDVFrameDuringConfirmedPlay)

  // Bus reset clears timing, frame progress, and prior motion.
  state.resetForBusReset()
  #expect(state.displayText(atUptimeNanoseconds: t0 + 10 * oneSecond) == nil)
  #expect(!state.hasObservedCompleteDVFrame)
  #expect(!state.hasObservedCompleteDVFrameDuringConfirmedPlay)
  #expect(state.effectiveDeckMotion(atUptimeNanoseconds: t0 + 10 * oneSecond) == .unknown)

  // Reconnect in a new segment on routeB starts cleanly in the waiting state, not carrying the old segment's timer.
  let tReconnect = t0 + 12 * oneSecond
  state.beginReceive(routeIdentity: routeB, atUptimeNanoseconds: tReconnect)
  #expect(
    state.displayText(atUptimeNanoseconds: tReconnect + 2 * oneSecond)
      == "Deck motion unknown · Waiting for first complete DV frame (2 sec)")
}

@Test func decodesTransportVariantsFormattingAndHDVStream() {
  #expect(LiveCaptureStatusState.decodeTransport(playBytes) == .play)
  #expect(LiveCaptureStatusState.decodeTransport([0x0c, 0x20, 0xc3, 0x31]) == .slowForward)
  #expect(LiveCaptureStatusState.decodeTransport([0x0c, 0x20, 0xc3, 0x37]) == .slowForward)
  #expect(LiveCaptureStatusState.decodeTransport(playTransitionBytes) == .transitioning)
  #expect(LiveCaptureStatusState.decodeTransport(stopBytes) == .stopped)
  #expect(LiveCaptureStatusState.decodeTransport(pauseBytes) == .paused)
  #expect(LiveCaptureStatusState.decodeTransport(rewindBytes) == .rewind)
  #expect(LiveCaptureStatusState.decodeTransport(fastForwardBytes) == .fastForward)
  #expect(LiveCaptureStatusState.decodeTransport([0x01, 0x20, 0xc3, 0x75]) == .unknown)
  #expect(LiveCaptureStatusState.decodeTransport([0x0c, 0x20]) == .unknown)
  #expect(LiveCaptureStatusState.decodeTransport(nil) == .unknown)

  #expect(LiveCaptureStatusState.formatDuration(seconds: 5) == "5 sec")
  #expect(LiveCaptureStatusState.formatDuration(seconds: 60) == "1 min 0 sec")
  #expect(LiveCaptureStatusState.formatDuration(seconds: 72) == "1 min 12 sec")
  #expect(LiveCaptureStatusState.formatDuration(seconds: 3_725) == "1 hr 2 min 5 sec")

  // Physical PLAY observed immediately before beginReceive on the same route stays fresh, while HDV avoids DV-frame gap claims.
  var state = LiveCaptureStatusState()
  state.observeTransport(response: playBytes, routeIdentity: routeA, atUptimeNanoseconds: 5 * oneSecond)
  state.beginReceive(routeIdentity: routeA, atUptimeNanoseconds: 5 * oneSecond + 20_000_000)
  state.observeHDVPayloadRecords(0, atUptimeNanoseconds: 8 * oneSecond)
  #expect(state.receivePhase(atUptimeNanoseconds: 8 * oneSecond) == .waitingForFirstCompleteDVFrame(elapsedSeconds: 2))
  state.observeHDVPayloadRecords(1, atUptimeNanoseconds: 9 * oneSecond)
  #expect(state.displayText(atUptimeNanoseconds: 9 * oneSecond) == "Deck reports PLAY · Receiving HDV payload records")
  state.observeHDVPayloadRecords(1, atUptimeNanoseconds: 11 * oneSecond)
  #expect(state.receivePhase(atUptimeNanoseconds: 11 * oneSecond) == .noHDVPayload(elapsedSeconds: 2))
  state.observeCompleteDVFrames(1, atUptimeNanoseconds: 11 * oneSecond)
  #expect(state.receivePhase(atUptimeNanoseconds: 11 * oneSecond) == .receivingCompleteDVFrames)
  state.observeHDVPayloadRecords(2, atUptimeNanoseconds: 11 * oneSecond)
  #expect(state.receivePhase(atUptimeNanoseconds: 11 * oneSecond) == .receivingDVAndHDV)
  state.resetForBusReset()
  #expect(state.lastHDVPayloadAtNanoseconds == nil && state.hdvPayloadRecords == 0)
}
