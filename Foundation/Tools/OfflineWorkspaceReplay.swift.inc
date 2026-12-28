// Test-only state adapter. Compiled in the same file as the production model. No bridge call.

extension LiveMonitorModel {
  func beginOfflineWorkspaceReplay() async {
    let now = DispatchTime.now().uptimeNanoseconds
    captureStatus.update(atUptimeNanoseconds: now) {
      $0.beginReceive(routeIdentity: "offline-replay:1:1:1:1:0", atUptimeNanoseconds: now)
      $0.observeTransport(
        response: [0x0c, 0x20, 0xc3, 0x75],
        routeIdentity: "offline-replay:1:1:1:1:0",
        atUptimeNanoseconds: now)
    }
    active = true; hasCurrentPreview = true; ingestRequested = true; receiverReady = true
    await preview.begin();markCaptureTransportPlaying()
  }
  func observeOfflineWorkspaceFrame(_ frame: Data, ordinal: UInt64, publish: Bool) {
    let now = DispatchTime.now().uptimeNanoseconds
    var next = captureElapsed;next.observeCompleteDVFrame(byteCount: frame.count)
    if next != captureElapsed { captureElapsed = next }
    preview.offerPreservedFrame(frame, ordinal: ordinal, sourceTimecode: LiveDVMedia(frame: frame)?.timecode)
    captureStatus.update(atUptimeNanoseconds: now) {
      $0.observeTransport(
        response: [0x0c, 0x20, 0xc3, 0x75],
        routeIdentity: "offline-replay:1:1:1:1:0",
        atUptimeNanoseconds: now)
      $0.observeCompleteDVFrames(ordinal + 1, atUptimeNanoseconds: now)
    }
    if publish {
      detail = "OFFLINE REPLAY — saved DV, no hardware access"
      packetsSeen = (ordinal+1)*300;knownDroppedPackets = 0;oversizedPackets = 0
      completeFrames = ordinal+1;incompleteFrames = 0;continuityBreaks = 0;rejectedPackets = 0
      deliverySkips = 0;pendingDurabilityRecords = 0;durableRecords = (ordinal+1)*300;writerUnderPressure = false
    }
  }
  func endOfflineWorkspaceReplay() async {
    markCaptureTransportStopped()
    captureStatus.update { $0.endReceive() }
    await preview.end()
    active = false
  }
}
