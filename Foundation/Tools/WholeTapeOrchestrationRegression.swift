// OFFLINE ONLY. Compile with WholeTapeCaptureModel and archive/wire sources,
// NEVER with real DriverBridge/LiveMonitorModel/RewindDVApp. All replies and
// verification results below are synthetic; this is not hardware/byte proof.
import AppKit
import Combine
import CryptoKit
import Foundation

struct FixtureMediaFormats { var requiresHDVExport = false; var isMixed = false }

private extension FoundationRoute {
  var raw: Data {
    var data = Data(repeating: 0, count: 48)
    func put<T: FixedWidthInteger>(_ value: T, _ offset: Int) {
      var value = value.littleEndian
      withUnsafeBytes(of: &value) { data.replaceSubrange(offset..<(offset + $0.count), with: $0) }
    }
    put(UInt32(1),0); put(UInt32(48),4); put(guid,8); put(driverInstanceID,16)
    put(deviceIncarnation,24); put(routeEpoch,32); put(generation,40); put(nodeID,44)
    return data
  }
}

enum ControlAttemptDisposition { case protocolAcceptedMotionUnverified, uncertainLockedOut }
struct ControlAttemptReport {
  let disposition: ControlAttemptDisposition
  let command: DeckCommand
  let receiptURL: URL
  let message = "SYNTHETIC CONTROL — NO HARDWARE"
}

@MainActor final class DriverBridge {
  enum Scenario { case busResetResume, busResetTwice, busResetDuringRearm, busResetStopWaiting, busResetUnsafe, blankTape, operatorStop, lostStatus, alreadyBOT, uncorroboratedBOT, stoppedBeforePlayObserved,
    hdvTape, hdvFailedVerification, hdvZeroPackets,
    operatorZero, operatorOther, operatorFailedVerification, operatorMissingVerification, operatorHDV, journalWriteFailure,
    preflightStop, rewindStop, pendingStatusStop, finalizationStop,
    recoveryBounded, recoveryStatusGap, recoveryUncertainPlay, recoveryRouteLoss,
    recoveryStopFailure, recoveryEarlyStop, recoveryNaturalStop, recoveryNoAdmission, recoveryJournalWriteFailure,
    gapScripted }
  let scenario: Scenario, parent: URL
  var route: FoundationRoute
  var reconnectQueries = 0
  var slowTest = false
  var pendingSlow = false, pauseBeforeSlow = false, protective = false
  var routeAdvanced = false
  var commands: [DeckCommand] = []
  var phase: DeckCommand?
  var phaseQueries = 0
  var statusPending = false
  var lastStatusReturnedAt: UInt64 = 0
  var stableStops = 0
  var live: LiveMonitorModel?
  var scriptedPlayStep: ((Int) -> [UInt8]?)?
  var onNonPlayInspect: (() -> Void)?
  init(_ scenario: Scenario, route: FoundationRoute, parent: URL) {
    self.scenario = scenario; self.route = route; self.parent = parent
  }
  func rediscoverAfterBusReset(previous: FoundationRoute) throws -> (DiscoveredDeck, FoundationRoute)? {
    precondition(live?.canReconnectAfterBusReset == true && !statusPending)
    reconnectQueries += 1
    if scenario == .busResetStopWaiting { return nil }
    if !routeAdvanced {
      var bytes = previous.raw
      func put<T: FixedWidthInteger>(_ value: T, _ offset: Int) {
        var value = value.littleEndian
        withUnsafeBytes(of: &value) { bytes.replaceSubrange(offset..<(offset + $0.count), with: $0) }
      }
      put(previous.routeEpoch + 1, 32); put(previous.generation + 1, 40)
      route = try FoundationRoute(data: bytes); routeAdvanced = true
    }
    return (DiscoveredDeck(guid: 1, generation: route.generation, node: 1, state: 1,
      vendor: "Synthetic", model: "No hardware"), route)
  }
  func receipt() throws -> URL {
    let url = parent.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    try Data("SYNTHETIC TEST RECEIPT; NO FCP OR DRIVER ACCESS".utf8).write(to: url.appendingPathComponent("flight.ndjson"))
    return url
  }
  func inspectDevice(_ deck: DiscoveredDeck, tapeStateOnly: Bool = false,
    transportOnly: Bool = false, expectedRoute: FoundationRoute? = nil) async throws -> DeviceInspectionReport {
    precondition(expectedRoute == route && !statusPending)
    statusPending = true
    defer {
      lastStatusReturnedAt = DispatchTime.now().uptimeNanoseconds
      statusPending = false
    }
    try await Task.sleep(for: .milliseconds(20))
    phaseQueries += 1
    if phase != .play { onNonPlayInspect?() }
    var response: [UInt8]? = [0x0c, 0x20, 0xc4, 0x60]
    if phase == .rewind, phaseQueries == 1, scenario != .alreadyBOT, scenario != .uncorroboratedBOT {
      response = [0x0c,0x20,0xc4,0x65]
    }
    if phase == .play {
      precondition(live?.active == true, "Content/status gap must never terminate receiver")
      switch scenario {
      case .busResetResume, .busResetTwice, .busResetDuringRearm, .busResetStopWaiting, .busResetUnsafe:
        let resetLimit = scenario == .busResetTwice ? 2 : 1
        if phaseQueries == 2, live!.receiveStarts <= resetLimit {
          try live!.emitReset(unsafe: scenario == .busResetUnsafe)
          routeAdvanced = false
        }
        response = phaseQueries >= 7 ? [0x0c,0x20,0xc4,0x60] : [0x0c,0x20,0xc3,0x75]
      case .blankTape, .alreadyBOT, .finalizationStop, .recoveryNaturalStop,
           .hdvTape, .hdvFailedVerification, .hdvZeroPackets:
        response = phaseQueries >= 7 ? [0x0c,0x20,0xc4,0x60] : phaseQueries == 2 || phaseQueries == 3 ? nil : [0x0c,0x20,0xc3,0x75]
      case .operatorStop, .pendingStatusStop, .operatorZero, .operatorOther, .operatorFailedVerification, .operatorMissingVerification, .operatorHDV, .journalWriteFailure:
        live?.completeFrames = 6
        response = [0x0c,0x20,0xc3,0x75]
      case .lostStatus: response = nil
      case .stoppedBeforePlayObserved: response = [0x0c,0x20,0xc4,0x60]
      case .uncorroboratedBOT, .preflightStop, .rewindStop: preconditionFailure("This scenario must never issue PLAY")
      case .recoveryBounded, .recoveryUncertainPlay, .recoveryRouteLoss, .recoveryStopFailure, .recoveryEarlyStop, .recoveryJournalWriteFailure:
        response = [0x0c,0x20,0xc3,0x75]
      case .recoveryStatusGap: response = nil
      case .recoveryNoAdmission: preconditionFailure("Refused reservation cannot PLAY")
      case .gapScripted:
        response = scriptedPlayStep?(phaseQueries) ?? [0x0c, 0x20, 0xc4, 0x60]
      }
    }
    if slowTest, let phase, phase == .play || phase.isSlow {
      live?.completeFrames = UInt64(commands.count * 500 + phaseQueries * 12)
      response = [12,32,195,phase.isSlow ? UInt8(phase.rawValue) : 117]
    }
    if protective && phase?.isSlow == true { response = [12,32,196,49] }
    if phase == .stop, phaseQueries <= 2 || scenario == .recoveryStopFailure {
      if let live { precondition(live.active, "STOP accepted is not mechanical stop") }
      response = [0x0c,0x20,0xc3,0x75]
    }
    if response == [0x0c,0x20,0xc4,0x60] { stableStops += 1 } else { stableStops = 0 }
    var entries: [DeviceInspectionEntry] = tapeStateOnly
      ? [.init(query: .tapeMediumInfo, disposition: "synthetic", facts: [], response: [0x0c,0x20,0xda,0x32,0x31],validatedObservation:true)] : []
    if let response {
      entries.append(.init(query:.tapeTransportState,disposition:"synthetic",facts:[],response:response,validatedObservation:true))
    }
    if tapeStateOnly, scenario == .alreadyBOT {
      entries.append(.init(query: .tapeAbsoluteTrackNumber, disposition: "synthetic", facts: [],
        response: [0x0c,0x20,0x52,0x71,0,0,0,0xff]))
    }
    return DeviceInspectionReport(deck: deck, observedAt: Date(), receiptURL: try receipt(), entries: entries,
      completion: "SYNTHETIC OBSERVATION", controlLockedOut: scenario == .recoveryRouteLoss && phase == .play,
      route: route, validatedTransportState: response)
  }
  func perform(_ command: DeckCommand, selectedDeck: DiscoveredDeck, explicitlyArmed: Bool,
    expectedRoute: FoundationRoute? = nil, slowIntent: SlowIntent? = nil) async throws -> ControlAttemptReport {
    precondition(!statusPending, "STOP must join pending STATUS; no concurrent FCP")
    precondition(expectedRoute == route && explicitlyArmed)
    if command.isSlow && pauseBeforeSlow {
      pendingSlow = true
      try await Task.sleep(for:.milliseconds(200))
      pendingSlow = false
      if slowIntent?.permitted == false { throw SlowIntent.RevokedBeforeSubmission() }
    }
    if slowTest && command != .stop { precondition(slowIntent?.permitted == true && live?.active == true) }
    commands.append(command); phase = command; phaseQueries = 0; stableStops = 0
    return .init(disposition: scenario == .recoveryUncertainPlay && command == .play ? .uncertainLockedOut : .protocolAcceptedMotionUnverified,
      command: command, receiptURL: try receipt())
  }
}

@MainActor final class RewindDVModel {
  let bridge: DriverBridge, selectedDeck: DiscoveredDeck?, selectedRoute: FoundationRoute?
  func permitsSlow(_ trial:SlowTrial) -> Bool { trial.route == selectedRoute }
  var sample: DVSpeedAnalysis.Observation?
  func recordSlow(_ trial:SlowTrial, observation:DVSpeedAnalysis.Observation?, note:String) { sample = observation }
  var requiresSupervisedStop = false
  var isBusy = false
  var wholeTapeActive: Bool { owned }
  var controlReport: ControlAttemptReport?
  private var owned = false
  init(_ bridge: DriverBridge) {
    self.bridge = bridge; selectedRoute = bridge.route
    selectedDeck = DiscoveredDeck(guid: 1, generation: 1, node: 1, state: 1, vendor: "Synthetic", model: "No hardware")
  }
  func acquireWholeTapeOwnership() -> Bool { if owned { return false }; owned = true; return true }
  func releaseWholeTapeOwnership() { owned = false }
  func wholeTapeControlCompleted(_ report: ControlAttemptReport) { requiresSupervisedStop = report.command != .stop }
  func wholeTapeStopObserved() { requiresSupervisedStop = false }
  func pauseExternalTransportObservation() async {}
  var optionalTimecodeSamples = 0
  func sampleDeckTimecode(deck: DiscoveredDeck, route: FoundationRoute,
    transport: [UInt8]?, receiving: Bool, stopping: Bool, wholeTapeOwner: Bool = false) async {
    precondition(!receiving && !stopping && wholeTapeOwner && owned)
    precondition(bridge.phase == .rewind, "Timecode must not compete with capture or STOP")
    optionalTimecodeSamples += 1
  }
}

@MainActor final class LiveMonitorModel {
  var active = false, busy = false, lockedOut = false, receiverReady = false
  var busResetObserved = false, hasReceiveSession = false
  var canReconnectAfterBusReset: Bool { busResetObserved && !active && !busy && !lockedOut }
  var mediaFormats = FixtureMediaFormats()
  var receiveStarts = 0
  func waitForReceiveEnd() async {}
  func carryStopObligationAcrossReset(from old: FoundationRoute, to fresh: FoundationRoute) {
    precondition(canReconnectAfterBusReset && old.guid == fresh.guid && old.driverInstanceID == fresh.driverInstanceID)
  }
  func emitReset(unsafe: Bool = false) throws {
    busResetObserved = true; active = false; busy = false; receiverReady = false; lockedOut = unsafe
    var status = Data(repeating: 0, count: 128)
    func put<T: FixedWidthInteger>(_ value: T, _ offset: Int) {
      var value = value.littleEndian
      withUnsafeBytes(of: &value) { status.replaceSubrange(offset..<(offset + $0.count), with: $0) }
    }
    put(UInt32(0x58524452), 0); put(UInt16(1), 4); put(UInt16(256), 6)
    put(UInt32(4160), 8); put(UInt32(8192), 12); put(UInt64(receiveStarts), 16)
    status.replaceSubrange(24..<72, with: bridge!.route.raw)
    put(UInt32(3), 80)
    let hash = SHA256.hash(data: Data()).map { String(format: "%02x", $0) }.joined()
    func event(_ name: String, _ wire: Data) throws -> Data {
      try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "event": name,
        "wireBase64": wire.base64EncodedString(), "recordBytes": 0, "recordSHA256": hash], options: [.sortedKeys]) + Data([10])
    }
    try Data("RDRXLOG1".utf8).write(to: flightURL!.appendingPathComponent("receive.records.raw"))
    var journal = try event("receive_start_intent", bridge!.route.raw)
    journal.append(try event("receive_final_status", status)); journal.append(try event("receive_closed", Data()))
    try journal.write(to: flightURL!.appendingPathComponent("flight.ndjson"))
  }
  var awaitingTapeStop = false, receiverFailedWithoutTapeStopProof = false
  var detail = "Synthetic receive", ingestDetail = "Synthetic export"
  var frameSampleUptime: UInt64 { DispatchTime.now().uptimeNanoseconds }
  var completeFrames: UInt64 = 0
  var flightURL: URL?, verification: DVIngestVerification?
  var hdvVerification: HDVIngestVerification?
  var physicalStop = false
  var bridge: DriverBridge?
  var onFinalize: (() -> Void)?
  var finalizationCount = 0
  func prepareCaptureTransportPlay() {}
  func markCaptureTransportPlaying(atUptimeNanoseconds: UInt64? = nil) {}
  func confirmReceiverTapeStopped(on route: FoundationRoute) {}
  var lateReportCount = 0
  var reportCount = 0
  var captureStatus = LiveCaptureStatusState()
  var gapCounters = DVGapNotificationCounters()
  var gapArming = DVGapArmingState()
  var syntheticUptime: UInt64 = 0
  func observeTransportReport(
    _ response: [UInt8]?,
    route: FoundationRoute,
    atUptimeNanoseconds: UInt64 = 0,
    evaluatedAtUptimeNanoseconds: UInt64? = nil
  ) {
    guard let bridge else { return }
    reportCount += 1
    if atUptimeNanoseconds == 0 || atUptimeNanoseconds > bridge.lastStatusReturnedAt {
      lateReportCount += 1
    }
    let evaluationInstant = evaluatedAtUptimeNanoseconds ?? atUptimeNanoseconds
    gapArming.observe(status: captureStatus, counters: gapCounters, atUptimeNanoseconds: atUptimeNanoseconds)
    captureStatus.observeTransport(
      response: response,
      routeIdentity: route.routeIdentityString,
      atUptimeNanoseconds: atUptimeNanoseconds)
    gapArming.observe(status: captureStatus, counters: gapCounters, atUptimeNanoseconds: evaluationInstant)
  }
  func invalidateTransportStatus(atUptimeNanoseconds: UInt64 = 0) {
    captureStatus.invalidateTransport()
    gapArming.disarm()
  }
  func resetCaptureStatusForBusReset(atUptimeNanoseconds: UInt64 = 0) {
    captureStatus.resetForBusReset()
    gapCounters = .init()
    gapArming.reset()
  }
  func recordSyntheticBatch(
    completeDVFrames: UInt64? = nil,
    counters: DVGapNotificationCounters? = nil,
    atUptimeNanoseconds instant: UInt64
  ) {
    if let counters { gapCounters = counters }
    if let completeDVFrames {
      completeFrames = completeDVFrames
      captureStatus.observeCompleteDVFrames(completeDVFrames, atUptimeNanoseconds: instant)
    }
    gapArming.observe(status: captureStatus, counters: gapCounters, atUptimeNanoseconds: instant)
  }
  func gapObservationSnapshot() -> DVGapObservationSnapshot {
    DVGapObservationSnapshot(
      status: captureStatus,
      counters: gapCounters,
      preObservedArming: gapArming)
  }
  func markCaptureTransportStopped(atUptimeNanoseconds: UInt64? = nil) {
    if bridge?.phase == .stop {
      precondition(physicalStop || (bridge?.stableStops ?? 0) >= 2,
        "Elapsed clock must not claim STOP from one transient observation")
    }
  }
  func start(bridge: DriverBridge, deck: DiscoveredDeck, ingestParent: URL? = nil,
             captureFolderKind: CaptureDirectory.Kind = .manual,
    expectedRoute: FoundationRoute? = nil) {
    self.bridge = bridge; bridge.live = self
    precondition((bridge.stableStops >= 2 || receiveStarts > 0) && expectedRoute == bridge.route)
    receiveStarts += 1; busResetObserved = false; hasReceiveSession = true; verification = nil
    flightURL = try! CaptureDirectory.create(parent: ingestParent!, kind: .wholeTapePayload)
    captureStatus.beginReceive(routeIdentity: expectedRoute?.routeIdentityString, atUptimeNanoseconds: syntheticUptime)
    gapCounters = .init(); gapArming.reset()
    active = true; receiverReady = true
    if receiveStarts > 1 { bridge.phaseQueries = 0 }
    if bridge.scenario == .busResetDuringRearm && receiveStarts == 2 {
      try! emitReset(); bridge.routeAdvanced = false
    }
  }
  func stopAndWait() async {
    precondition(physicalStop || (bridge?.stableStops ?? 0) >= 2)
    finalizationCount += 1
    onFinalize?()
    try? await Task.sleep(for: .milliseconds(20))
    active = false; receiverReady = false
    if busResetObserved { return }
    if let scenario = bridge?.scenario,
      [.hdvTape, .hdvFailedVerification, .hdvZeroPackets, .operatorHDV].contains(scenario) {
      let packets: UInt64 = scenario == .hdvZeroPackets ? 0 : 1
      hdvVerification = HDVIngestVerification(schemaVersion: 1,
        transportPacketCount: packets, transportBytes: packets * 188,
        rawRecordCount: 1, rawRecordBytes: 272, rawRecordSHA256: "SYNTHETIC",
        nativeTSSHA256: "SYNTHETIC", journalSHA256: "SYNTHETIC",
        packetManifestSHA256: "SYNTHETIC", packetManifestBytes: 1,
        hostRingDrops: 0, oversizedPackets: 0, knownDroppedPackets: 0,
        rawTransportGapEvents: 0, transportSummary: .init(), diagnosticSample: [],
        diagnosticSampleTruncated: false, finalAcknowledgementConfirmed: true,
        integritySHA256Verified: scenario != .hdvFailedVerification,
        nativeTSRereadVerified: true, hardwareContinuity: "SYNTHETIC",
        exactLostTransportPacketCount: nil, sourceMediaDamage: "SYNTHETIC",
        captureFile: "synthetic-not-created.m2t", packetManifestFile: "none",
        verificationFile: "synthetic-hdv-verification.json", finalStatusWireBase64: "")
      try! JSONEncoder().encode(hdvVerification!).write(to: flightURL!.appendingPathComponent("synthetic-hdv-verification.json"))
      return
    }
    // Stub verifier covers controller transitions only; real verifier has its
    // own byte/hash/journal tests. No fabricated DV file is emitted here.
    if bridge?.scenario == .operatorMissingVerification { return }
    let finalFrames: UInt64 = bridge?.scenario == .operatorStop ? 1_899 : bridge?.scenario == .operatorOther ? 42 : 0
    verification = DVIngestVerification(schemaVersion: 1, completeDVFrames: finalFrames, dvBytes: finalFrames * 120_000,
      rawRecordCount: 0, rawRecordBytes: 0, rawRecordSHA256: "synthetic", nativeDVSHA256: bridge?.slowTest == true ? String(repeating:"a",count:64) : nil,
      journalSHA256: "synthetic", frameManifestSHA256: "synthetic", frameManifestBytes: 0,
      hostRingDrops: 0, oversizedPackets: 0, knownDroppedPackets: 0, CIPDiscontinuities: 0,
      rejectedPackets: 0, incompleteFrames: 0, finalAcknowledgementConfirmed: true,
      legacyStoppedSnapshotUsed: false, rawTransportGapEvents: 0, integritySHA256Verified: bridge?.scenario != .operatorFailedVerification,
      nativeDVRereadVerified: finalFrames > 0, hardwareContinuity: "SYNTHETIC", exactLostFrameCount: nil,
      sourceMediaDamage: "SYNTHETIC", captureFile: bridge?.slowTest == true ? "synthetic-not-created.dv" : nil, frameManifestFile: "none",
      verificationFile: "synthetic-verification.json", finalStatusWireBase64: "")
    try! JSONEncoder().encode(verification!).write(to: flightURL!.appendingPathComponent("synthetic-verification.json"))
  }
}

/// Simulate a system service which does not resume when its caller is cancelled.
@MainActor private final class HeldNotification {
  private var continuation: CheckedContinuation<Void, Never>?
  private var completion: CheckedContinuation<Bool, Never>?
  var pending: Bool { continuation != nil }

  func hold() async {
    precondition(!pending)
    await withCheckedContinuation { continuation = $0 }
    completion?.resume(returning: Task.isCancelled)
    completion = nil
  }

  func release() async -> Bool {
    precondition(pending)
    return await withCheckedContinuation { result in
      completion = result
      continuation?.resume()
      continuation = nil
    }
  }
}

@main struct WholeTapeOrchestrationRegression {
  @MainActor static func main() async throws {
    var priorVerification: DVIngestVerification?
    var priorFlight: URL?
    for scenario in [DriverBridge.Scenario.busResetResume, .busResetTwice, .busResetDuringRearm, .busResetStopWaiting, .busResetUnsafe, .blankTape, .operatorStop, .lostStatus, .alreadyBOT,
                     .uncorroboratedBOT, .stoppedBeforePlayObserved, .preflightStop, .rewindStop,
                     .pendingStatusStop, .finalizationStop,
                     .hdvTape, .hdvFailedVerification, .hdvZeroPackets, .operatorZero, .operatorOther,
                     .operatorFailedVerification, .operatorMissingVerification, .operatorHDV, .journalWriteFailure] {
      let parent = FileManager.default.temporaryDirectory.appendingPathComponent("RewindDV-offline-job-" + UUID().uuidString)
      try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
      var bytes = Data(repeating: 0, count: 48)
      func put<T: FixedWidthInteger>(_ value: T, _ offset: Int) {
        var value = value.littleEndian
        withUnsafeBytes(of: &value) { bytes.replaceSubrange(offset..<(offset + $0.count), with: $0) }
      }
      put(UInt32(1),0); put(UInt32(48),4)
      for offset in [8,16,24,32] { put(UInt64(1),offset) }
      put(UInt32(1),40); put(UInt16(1),44)
      let bridge = DriverBridge(scenario, route: try FoundationRoute(data: bytes), parent: parent)
      let model = RewindDVModel(bridge), live = LiveMonitorModel()
      if scenario == .preflightStop {
        precondition(priorVerification != nil)
        live.verification = priorVerification; live.flightURL = priorFlight
      }
      let holdPreparation = scenario == .blankTape
      let holdAttention = scenario == .stoppedBeforePlayObserved || scenario == .busResetUnsafe
      let held = HeldNotification()
      let terminal = HeldNotification()
      let job = WholeTapeCaptureModel(sampleInterval: .milliseconds(20),
        notificationPreparationOverride: {
          if holdPreparation { await held.hold() }
        },
        notificationDeliveryOverride: { title, _ in
          if holdAttention && title == "Tape capture needs attention" {
            await held.hold()
          } else {
            await terminal.hold()
          }
        })
      job.notifyWhenFinished = holdPreparation || holdAttention
      precondition(!job.canRequestStop && !job.canConfirmPhysicalStop)
      job.requestStop(); job.finishAfterPhysicalStop()
      precondition(!job.stopRequested, "Idle cancellation must do nothing")
      live.onFinalize = {
        precondition(job.finalizing && !job.canRequestStop && !job.canConfirmPhysicalStop)
        let wasRequested = job.stopRequested
        let status = job.status
        job.requestStop(); job.finishAfterPhysicalStop()
        precondition(job.stopRequested == wasRequested && job.status == status,
          "STOP must not interrupt or relabel final verification")
      }
      if scenario == .journalWriteFailure {
        live.onFinalize = {
          let parent = job.evidenceURL!.appendingPathComponent("journal")
          let directory = try! FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)[0]
          let count = try! FileManager.default.contentsOfDirectory(atPath: directory.path).count
          // Obstruct only the next new checkpoint; preserve all existing records.
          try! FileManager.default.createDirectory(at: directory.appendingPathComponent(String(format: "%08d.json", count)), withIntermediateDirectories: false)
        }
      }
      job.start(model: model, live: live, destination: parent)
      precondition(job.canRequestStop)
      let deadline = ContinuousClock.now.advanced(by: .seconds(15))
      var requested = false
      while job.active && ContinuousClock.now < deadline {
        if holdAttention && !requested && !held.pending {
          try await Task.sleep(for: .milliseconds(2))
          continue
        }
        if holdAttention && !requested {
          precondition(job.status.contains("Use the red STOP button") && job.canRequestStop && job.canConfirmPhysicalStop,
            "Show actionable STOP guidance while the alert is pending")
        }
        if !requested && ((scenario == .busResetStopWaiting && bridge.reconnectQueries >= 1)
          || (scenario == .busResetUnsafe && job.status.contains("Reset recovery refused"))) {
          live.physicalStop = true; job.finishAfterPhysicalStop(); requested = true
          if holdAttention {
            let cancelled = await held.release()
            precondition(cancelled, "Physical STOP must cancel the obsolete alert immediately")
          }
        }
        if !requested && bridge.statusPending &&
          ((scenario == .preflightStop && bridge.phase == nil) ||
           (scenario == .rewindStop && bridge.phase == .rewind) ||
           (scenario == .pendingStatusStop && bridge.phase == .play)) {
          job.requestStop(); requested = true
          let status = job.status
          job.requestStop()
          precondition(!job.canRequestStop && job.status == status, "Repeated STOP is idempotent")
        }
        if job.needsAttention, !requested,
          scenario == .uncorroboratedBOT || scenario == .stoppedBeforePlayObserved {
          job.requestStop(); requested = true
        }
        if bridge.phase == .play, bridge.phaseQueries >= 3, !requested {
          if [.operatorStop, .operatorZero, .operatorOther, .operatorFailedVerification, .operatorMissingVerification, .operatorHDV, .journalWriteFailure].contains(scenario) { job.requestStop(); requested = true }
          if scenario == .lostStatus { live.physicalStop = true; job.finishAfterPhysicalStop(); requested = true }
        }
        try await Task.sleep(for: .milliseconds(2))
      }
      if holdPreparation || holdAttention {
        precondition(!job.active && !model.wholeTapeActive, "Notifications must not block STOP or job cleanup")
        if holdPreparation || scenario == .stoppedBeforePlayObserved {
          let cancelled = await held.release()
          precondition(cancelled, "Obsolete notification work must be cancelled")
        }
        while !terminal.pending && ContinuousClock.now < deadline {
          try await Task.sleep(for: .milliseconds(2))
        }
        let cancelled = await terminal.release()
        precondition(!cancelled, "The final notification must survive job cleanup")
      }
      precondition(!job.active, "Offline job hung: \(job.status)")
      if scenario == .blankTape || scenario == .operatorStop {
        precondition(live.reportCount > 0 && live.lateReportCount == 0,
          "Saving receipts must not refresh the displayed transport observation")
      }
      precondition(!live.active)
      let expectedCommands: [DeckCommand] = scenario == .preflightStop ? []
        : scenario == .uncorroboratedBOT || scenario == .rewindStop ? [.rewind,.stop]
        : [.operatorStop, .stoppedBeforePlayObserved, .pendingStatusStop, .operatorZero, .operatorOther, .operatorFailedVerification, .operatorMissingVerification, .operatorHDV, .journalWriteFailure].contains(scenario) ? [.rewind,.play,.stop]
        : [.rewind,.play]
      precondition(bridge.commands == expectedCommands)
      if scenario == .blankTape || scenario == .operatorStop || scenario == .pendingStatusStop {
        precondition(model.optionalTimecodeSamples > 0, "Rewinding must offer optional deck timecode")
      }
      precondition(live.finalizationCount == (bridge.commands.contains(.play) ? 1 : 0))
      precondition(!job.canRequestStop && !job.canConfirmPhysicalStop)
      let journals = job.evidenceURL!.appendingPathComponent("journal")
      let directory = try FileManager.default.contentsOfDirectory(at: journals, includingPropertiesForKeys: nil)[0]
      if scenario == .journalWriteFailure {
        precondition(job.needsAttention && job.status.contains("could not be persisted/verified"))
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
        let blocker = try entries.first { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }!
        try FileManager.default.removeItem(at: blocker)
      }
      let recovered = try WholeTapeJobJournal.recover(from: directory)
      let resetSuccess = [.busResetResume, .busResetTwice, .busResetDuringRearm].contains(scenario)
      if resetSuccess {
        let count = scenario == .busResetResume ? 1 : 2
        precondition(job.resetRecoveryCount == count && live.receiveStarts == count + 1)
        precondition(recovered.accounting?.previousSegments?.count == count)
        precondition(recovered.accounting!.previousSegments!.allSatisfy { $0.verification?.passed == true && $0.verification?.needsLossReview == true })
        precondition(recovered.stage == .segmentedCaptureFinished && job.needsAttention)
        precondition(job.status.contains("Missing footage"))
      }
      precondition(resetSuccess || recovered.stage == (scenario == .blankTape || scenario == .alreadyBOT || scenario == .finalizationStop || scenario == .hdvTape ? .transportBoundedVerified : .interrupted))
      if scenario == .operatorStop {
        FileHandle.standardError.write(Data("JOURNAL_REPRODUCTION early=6 final=\(live.verification!.completeDVFrames) persisted=\(recovered.receivedFrames) stopRequired=\(recovered.manualStopRequired)\n".utf8))
        precondition(recovered.currentSummary.evidence?.verification?.completeDVFrames == live.verification!.completeDVFrames
          && recovered.currentSummary.evidence?.stopped == true,
          "Cancelled job summary must account for subsequent stopped and verified evidence")
        precondition(recovered.receivedFrames == 6 && recovered.manualStopRequired && recovered.stage == .interrupted,
          "Historical cancellation values must remain intact")
        precondition(job.status == recovered.currentSummary.text, "UI/report must agree with reopened production reader")
        let originalFiles = try FileManager.default.contentsOfDirectory(at: live.flightURL!, includingPropertiesForKeys: nil)
        precondition(originalFiles.map(\.lastPathComponent) == ["synthetic-verification.json"],
          "Job reconciliation must not add files to finalized capture")
      }
      if [.operatorZero, .operatorOther, .operatorFailedVerification, .operatorMissingVerification, .operatorHDV].contains(scenario) {
        precondition(recovered.stage == .interrupted && recovered.accounting?.stopped == true)
        precondition(job.status == recovered.currentSummary.text)
        if scenario == .operatorZero { precondition(recovered.accounting?.verification?.completeDVFrames == 0) }
        if scenario == .operatorOther { precondition(recovered.accounting?.verification?.completeDVFrames == 42) }
        if scenario == .operatorFailedVerification { precondition(recovered.accounting?.verification?.passed == false && job.needsAttention) }
        if scenario == .operatorMissingVerification { precondition(recovered.accounting?.verification == nil && job.needsAttention) }
        if scenario == .operatorHDV { precondition(recovered.accounting?.verification?.transportPackets == 1 && recovered.accounting?.verification?.completeDVFrames == nil) }
      }
      if scenario == .preflightStop {
        precondition(recovered.accounting?.capture == nil && recovered.accounting?.verification == nil,
          "Pre-capture cancellation must not borrow the prior session verifier")
        precondition(job.status == recovered.currentSummary.text)
      }
      if let verification = live.verification { priorVerification = verification; priorFlight = live.flightURL }
      print("OFFLINE_CONTROLLER_PASS", scenario, job.status)
    }
    try await recoveryScenarios()
    try await simulatedSlow()
    try await gapNotificationScenarios()
    print("NO DRIVER, HARDWARE, DV OUTPUT, NOTIFICATION DELIVERY OR TAPE COMMANDS WERE USED")
  }

  @MainActor static func gapNotificationScenarios() async throws {
    let oneSecond: UInt64 = 1_000_000_000
    let play: [UInt8] = [0x0c, 0x20, 0xc3, 0x75]
    let stop: [UInt8] = [0x0c, 0x20, 0xc4, 0x60]

    func makeHarness() throws -> (URL, DriverBridge, RewindDVModel, LiveMonitorModel) {
      let parent = FileManager.default.temporaryDirectory.appendingPathComponent("RewindDV-offline-gap-\(UUID())")
      try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
      var bytes = Data(repeating: 0, count: 48)
      func put<T: FixedWidthInteger>(_ value: T, _ offset: Int) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes.replaceSubrange(offset..<(offset + $0.count), with: $0) }
      }
      put(UInt32(1), 0); put(UInt32(48), 4)
      for offset in [8, 16, 24, 32] { put(UInt64(1), offset) }
      put(UInt32(1), 40); put(UInt16(1), 44)
      let bridge = DriverBridge(.gapScripted, route: try FoundationRoute(data: bytes), parent: parent)
      let model = RewindDVModel(bridge), live = LiveMonitorModel()
      return (parent, bridge, model, live)
    }

    @MainActor final class SyntheticPlayClock {
      var now: UInt64 = 0
      private var playPoll = 0
      private var awaitingObservedAt = false
      let schedule: (Int, UInt64) -> UInt64

      init(bridge: DriverBridge, live: LiveMonitorModel, schedule: @escaping (Int, UInt64) -> UInt64) {
        self.schedule = schedule
        bridge.onNonPlayInspect = { [weak self] in
          guard let self else { return }
          self.now += 10_000_000
          live.syntheticUptime = self.now
        }
      }

      func sample(bridge: DriverBridge) -> UInt64 {
        guard bridge.phase == .play else {
          awaitingObservedAt = false
          return now
        }
        if !bridge.statusPending {
          if !awaitingObservedAt && bridge.phaseQueries == playPoll {
            playPoll += 1
            awaitingObservedAt = true
            now = schedule(playPoll, now)
          } else if awaitingObservedAt && bridge.phaseQueries == playPoll {
            awaitingObservedAt = false
          }
        }
        return now
      }
    }

    // 1. All four preference combinations:
    //    (notifyWhenFinished: false/true) x (gapNotificationThreshold: .off/.minutes1)
    for (finishEnabled, threshold) in [
      (false, DVGapNotificationThreshold.off),
      (true, .off),
      (false, .minutes1),
      (true, .minutes1),
    ] {
      let (parent, bridge, model, live) = try makeHarness()
      let clock = SyntheticPlayClock(bridge: bridge, live: live) { step, current in
        step <= 17 ? UInt64(step) * 4 * oneSecond : current + 2 * oneSecond
      }
      var prepared = 0
      var delivered: [(String, String)] = []
      var sawInAppAdvisory = false
      var jobRef: WholeTapeCaptureModel?
      let job = WholeTapeCaptureModel(
        sampleInterval: .milliseconds(4),
        uptimeNanoseconds: { clock.sample(bridge: bridge) },
        notificationAuthorizationOverride: {
          prepared += 1
          return true
        },
        notificationDeliveryOverride: { title, body in
          delivered.append((title, body))
        })
      jobRef = job
      precondition(job.gapNotificationThreshold == .off && job.gapAdvisory == nil)
      job.notifyWhenFinished = finishEnabled
      job.gapNotificationThreshold = threshold

      bridge.scriptedPlayStep = { step in
        if jobRef?.gapAdvisory != nil { sawInAppAdvisory = true }
        switch step {
        case 1:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(
            completeDVFrames: 30,
            counters: DVGapNotificationCounters(dvPayloadRecords: 7_500),
            atUptimeNanoseconds: clock.now)
          return play
        case 2...17:
          return play
        default:
          return stop
        }
      }

      job.start(model: model, live: live, destination: parent)
      let deadline = ContinuousClock.now.advanced(by: .seconds(10))
      while job.active && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(4))
      }
      try await Task.sleep(for: .milliseconds(30))
      precondition(!job.active && !live.active && job.gapAdvisory == nil)
      let expectedPrepared = (finishEnabled || threshold != .off) ? 1 : 0
      precondition(prepared == expectedPrepared, "Expected \(expectedPrepared) permission prep, got \(prepared)")
      let gapAlerts = delivered.filter { $0.0 == DVGapAdvisory.notificationTitle }
      let finishAlerts = delivered.filter { $0.0 != DVGapAdvisory.notificationTitle }
      precondition(gapAlerts.count == (threshold == .off ? 0 : 1), "Unexpected gap alerts: \(gapAlerts)")
      precondition(sawInAppAdvisory == (threshold != .off), "Unexpected in-app advisory visibility")
      precondition(finishAlerts.count == (finishEnabled ? 1 : 0), "Unexpected finish alerts: \(finishAlerts)")
      if let gapBody = gapAlerts.first?.1 {
        precondition(gapBody == "Deck reports PLAY. No complete DV frames for 1 minute. Capture is still running.")
      }
      print("OFFLINE_GAP_PREFS_PASS finish=\(finishEnabled) threshold=\(threshold.displayTitle)")
    }

    // 2. Blank leader, loss+progress together (loss wins), partial DV payload with
    //    flat counters, writer pressure requiring subsequent clean frame to rearm,
    //    stale PLAY disarming, exact threshold (-1ns vs exact), and resumed frames.
    do {
      let (parent, bridge, model, live) = try makeHarness()
      let clock = SyntheticPlayClock(bridge: bridge, live: live) { step, current in
        switch step {
        case 1...17: UInt64(step) * 4 * oneSecond
        case 18: 72 * oneSecond
        case 19...34: UInt64(72 + (step - 18) * 4) * oneSecond
        case 35: 140 * oneSecond
        case 36: 144 * oneSecond
        case 37...51: UInt64(144 + (step - 36) * 4) * oneSecond
        case 52: 208 * oneSecond
        case 53: 212 * oneSecond
        case 54...68: UInt64(212 + (step - 53) * 4) * oneSecond
        case 69: 276 * oneSecond
        case 70: 283 * oneSecond // >5s jump since 276s -> stale PLAY disarms!
        case 71...85: UInt64(283 + (step - 70) * 4) * oneSecond
        case 86: 348 * oneSecond
        case 87...100: UInt64(348 + (step - 86) * 4) * oneSecond // step 100 = 404s
        case 101: 408 * oneSecond - 1 // 1ns before 1-minute threshold (3.999999999s after 404s)
        case 102: 408 * oneSecond // exact 1-minute threshold
        case 103: 412 * oneSecond
        case 104: 416 * oneSecond
        default: current + 2 * oneSecond
        }
      }
      var delivered: [(String, String)] = []
      var advisoryByStep: [Int: String] = [:]
      var jobRef: WholeTapeCaptureModel?
      let job = WholeTapeCaptureModel(
        sampleInterval: .milliseconds(4),
        uptimeNanoseconds: { clock.sample(bridge: bridge) },
        notificationAuthorizationOverride: { true },
        notificationDeliveryOverride: { title, body in delivered.append((title, body)) })
      jobRef = job
      job.notifyWhenFinished = false
      job.gapNotificationThreshold = .minutes1

      bridge.scriptedPlayStep = { step in
        if step > 1, let adv = jobRef?.gapAdvisory { advisoryByStep[step - 1] = adv }
        switch step {
        case 1...17:
          return play
        case 18:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(
            completeDVFrames: 10,
            counters: DVGapNotificationCounters(incompleteFrames: 1, dvPayloadRecords: 2_500),
            atUptimeNanoseconds: clock.now)
          return play
        case 19...34:
          return play
        case 35:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(
            completeDVFrames: 20,
            counters: DVGapNotificationCounters(incompleteFrames: 1, dvPayloadRecords: 5_000),
            atUptimeNanoseconds: clock.now)
          return play
        case 36:
          live.recordSyntheticBatch(
            counters: DVGapNotificationCounters(incompleteFrames: 1, dvPayloadRecords: 5_040),
            atUptimeNanoseconds: clock.now)
          return play
        case 37...51:
          return play
        case 52:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(
            completeDVFrames: 30,
            counters: DVGapNotificationCounters(incompleteFrames: 1, dvPayloadRecords: 7_500),
            atUptimeNanoseconds: clock.now)
          return play
        case 53:
          live.recordSyntheticBatch(
            counters: DVGapNotificationCounters(
              incompleteFrames: 1, dvPayloadRecords: 7_500,
              writerUnderPressure: true, writerPressureObservations: 1),
            atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(
            counters: DVGapNotificationCounters(
              incompleteFrames: 1, dvPayloadRecords: 7_500,
              writerUnderPressure: false, writerPressureObservations: 1),
            atUptimeNanoseconds: clock.now)
          return play
        case 54...68:
          return play
        case 69:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(
            completeDVFrames: 40,
            counters: DVGapNotificationCounters(
              incompleteFrames: 1, dvPayloadRecords: 10_000, writerPressureObservations: 1),
            atUptimeNanoseconds: clock.now)
          return play
        case 70...85:
          return play
        case 86:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(
            completeDVFrames: 50,
            counters: DVGapNotificationCounters(
              incompleteFrames: 1, dvPayloadRecords: 12_500, writerPressureObservations: 1),
            atUptimeNanoseconds: clock.now)
          return play
        case 87...103:
          return play
        case 104:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(
            completeDVFrames: 80,
            counters: DVGapNotificationCounters(
              incompleteFrames: 1, dvPayloadRecords: 20_000, writerPressureObservations: 1),
            atUptimeNanoseconds: clock.now)
          return play
        default:
          return stop
        }
      }

      job.start(model: model, live: live, destination: parent)
      let deadline = ContinuousClock.now.advanced(by: .seconds(15))
      while job.active && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(4))
      }
      try await Task.sleep(for: .milliseconds(30))
      precondition(!job.active && !live.active && bridge.commands == [.rewind, .play])
      for suppressedStep in 1...101 {
        precondition(advisoryByStep[suppressedStep] == nil, "Unexpected advisory at step \(suppressedStep)")
      }
      precondition(advisoryByStep[102] == "Deck reports PLAY. No complete DV frames for 1 minute. Capture is still running.")
      precondition(advisoryByStep[103] == advisoryByStep[102])
      precondition(advisoryByStep[104] == nil, "Resumed frames must clear advisory")
      precondition(delivered.count == 1, "Expected exactly 1 delivery, got \(delivered)")
      print("OFFLINE_GAP_SUPPRESSION_REARM_PASS")
    }

    // 3a. Denied permission: zero Mac alerts, status recorded, in-app advisory still shown.
    do {
      let (parent, bridge, model, live) = try makeHarness()
      let clock = SyntheticPlayClock(bridge: bridge, live: live) { step, current in
        step <= 17 ? UInt64(step) * 4 * oneSecond : current + 2 * oneSecond
      }
      var delivered = 0
      var sawInAppAdvisory = false
      var jobRef: WholeTapeCaptureModel?
      let job = WholeTapeCaptureModel(
        sampleInterval: .milliseconds(4),
        uptimeNanoseconds: { clock.sample(bridge: bridge) },
        notificationAuthorizationOverride: { false },
        notificationDeliveryOverride: { _, _ in delivered += 1 })
      jobRef = job
      job.notifyWhenFinished = true
      job.gapNotificationThreshold = .minutes1

      bridge.scriptedPlayStep = { step in
        if jobRef?.gapAdvisory != nil { sawInAppAdvisory = true }
        switch step {
        case 1:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(completeDVFrames: 25, counters: .init(dvPayloadRecords: 6_250), atUptimeNanoseconds: clock.now)
          return play
        case 2...17:
          return play
        default:
          return stop
        }
      }

      job.start(model: model, live: live, destination: parent)
      let deadline = ContinuousClock.now.advanced(by: .seconds(10))
      while job.active && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(4))
      }
      try await Task.sleep(for: .milliseconds(30))
      precondition(!job.active && delivered == 0 && sawInAppAdvisory)
      precondition(job.notificationStatus.contains("declined"))
      print("OFFLINE_GAP_DENIED_PERMISSION_PASS")
    }

    // 3b. Delayed permission: in-app advisory appears immediately while permission
    //     is still pending; if the gap ends before permission resolves, the delayed
    //     callback never sends a stale alert; a later eligible gap alerts normally.
    do {
      let (parent, bridge, model, live) = try makeHarness()
      let clock = SyntheticPlayClock(bridge: bridge, live: live) { step, current in
        switch step {
        case 1...17: UInt64(step) * 4 * oneSecond
        case 18...32: UInt64(68 + (step - 17) * 4) * oneSecond
        default: current + 2 * oneSecond
        }
      }
      let heldPermission = HeldNotification()
      var delivered: [(String, String)] = []
      var sawAdvisoryWhilePermissionPending = false
      var releasePermissionNow = false
      var permissionReleased = false
      var jobRef: WholeTapeCaptureModel?
      let job = WholeTapeCaptureModel(
        sampleInterval: .milliseconds(4),
        uptimeNanoseconds: { clock.sample(bridge: bridge) },
        notificationAuthorizationOverride: {
          await heldPermission.hold()
          return true
        },
        notificationDeliveryOverride: { title, body in delivered.append((title, body)) })
      jobRef = job
      job.notifyWhenFinished = false
      job.gapNotificationThreshold = .minutes1

      bridge.scriptedPlayStep = { step in
        switch step {
        case 1:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(completeDVFrames: 20, counters: .init(dvPayloadRecords: 5_000), atUptimeNanoseconds: clock.now)
          return play
        case 2...16:
          return play
        case 17:
          sawAdvisoryWhilePermissionPending = heldPermission.pending && jobRef?.gapAdvisory != nil
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(completeDVFrames: 60, counters: .init(dvPayloadRecords: 15_000), atUptimeNanoseconds: clock.now)
          releasePermissionNow = true
          return play
        case 18...32:
          return play
        default:
          return stop
        }
      }

      job.start(model: model, live: live, destination: parent)
      let deadline = ContinuousClock.now.advanced(by: .seconds(10))
      while job.active && ContinuousClock.now < deadline {
        if releasePermissionNow && !permissionReleased && heldPermission.pending {
          permissionReleased = true
          let cancelled = await heldPermission.release()
          precondition(!cancelled, "Job is still active; permission task itself was not cancelled")
          try await Task.sleep(for: .milliseconds(10))
          precondition(delivered.isEmpty, "Delayed permission must never send an alert for Gap 1 after it ended")
        }
        try await Task.sleep(for: .milliseconds(4))
      }
      try await Task.sleep(for: .milliseconds(30))
      precondition(!job.active && sawAdvisoryWhilePermissionPending && permissionReleased)
      precondition(delivered.count == 1, "Expected only Gap 2 to deliver after delayed permission, got \(delivered)")
      print("OFFLINE_GAP_DELAYED_PERMISSION_PASS")
    }

    // 3c. Simultaneous STOP wins: cancels a suspended gap delivery without waiting,
    //     clears gapAdvisory immediately, and never cancels or replaces the separate
    //     terminal "Tape job stopped" notification.
    do {
      let (parent, bridge, model, live) = try makeHarness()
      let clock = SyntheticPlayClock(bridge: bridge, live: live) { step, _ in
        UInt64(step) * 4 * oneSecond
      }
      let heldGapAlert = HeldNotification()
      let terminalStopAlert = HeldNotification()
      let job = WholeTapeCaptureModel(
        sampleInterval: .milliseconds(4),
        uptimeNanoseconds: { clock.sample(bridge: bridge) },
        notificationAuthorizationOverride: { true },
        notificationDeliveryOverride: { title, _ in
          if title == DVGapAdvisory.notificationTitle {
            await heldGapAlert.hold()
          } else {
            precondition(title == "Tape job stopped")
            await terminalStopAlert.hold()
          }
        })
      job.notifyWhenFinished = true
      job.gapNotificationThreshold = .minutes1

      bridge.scriptedPlayStep = { step in
        switch step {
        case 1:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(completeDVFrames: 15, counters: .init(dvPayloadRecords: 3_750), atUptimeNanoseconds: clock.now)
          return play
        default:
          return play
        }
      }

      job.start(model: model, live: live, destination: parent)
      let deadline = ContinuousClock.now.advanced(by: .seconds(10))
      var requestedStop = false
      while job.active && ContinuousClock.now < deadline {
        if !requestedStop && heldGapAlert.pending {
          precondition(job.gapAdvisory != nil)
          job.requestStop()
          requestedStop = true
          precondition(job.gapAdvisory == nil, "STOP must immediately clear gapAdvisory")
        }
        try await Task.sleep(for: .milliseconds(4))
      }
      precondition(requestedStop && !job.active && !model.wholeTapeActive,
        "Suspended gap alert must never delay STOP or job cleanup")
      let gapCancelled = await heldGapAlert.release()
      precondition(gapCancelled, "STOP must cancel pending gap notification immediately")
      while !terminalStopAlert.pending && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(4))
      }
      let stopNoticeCancelled = await terminalStopAlert.release()
      precondition(!stopNoticeCancelled, "Gap cancellation must never replace or cancel Tape job stopped notice")
      precondition(bridge.commands == [.rewind, .play, .stop])
      print("OFFLINE_GAP_STOP_WINS_PASS")
    }

    // 3d. Delayed permission resolving true while gap is STILL active delivers once,
    //     and delayed permission resolving true AFTER simultaneous STOP never delivers a gap alert.
    do {
      let (parent, bridge, model, live) = try makeHarness()
      let clock = SyntheticPlayClock(bridge: bridge, live: live) { step, current in
        step <= 18 ? UInt64(step) * 4 * oneSecond : current + 2 * oneSecond
      }
      let heldPermission = HeldNotification()
      var delivered: [(String, String)] = []
      var releaseWhileActive = false
      var released = false
      let job = WholeTapeCaptureModel(
        sampleInterval: .milliseconds(4),
        uptimeNanoseconds: { clock.sample(bridge: bridge) },
        notificationAuthorizationOverride: {
          await heldPermission.hold()
          return true
        },
        notificationDeliveryOverride: { title, body in delivered.append((title, body)) })
      job.notifyWhenFinished = false
      job.gapNotificationThreshold = .minutes1

      bridge.scriptedPlayStep = { step in
        switch step {
        case 1:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(completeDVFrames: 20, counters: .init(dvPayloadRecords: 5_000), atUptimeNanoseconds: clock.now)
          return play
        case 2...16:
          return play
        case 17:
          // Gap crossed threshold at step 16 and is STILL active; release permission now.
          releaseWhileActive = true
          return play
        case 18:
          return play
        default:
          return stop
        }
      }

      job.start(model: model, live: live, destination: parent)
      let deadline = ContinuousClock.now.advanced(by: .seconds(10))
      while job.active && ContinuousClock.now < deadline {
        if releaseWhileActive && !released && heldPermission.pending {
          released = true
          precondition(job.gapAdvisory != nil)
          let cancelled = await heldPermission.release()
          precondition(!cancelled)
        }
        try await Task.sleep(for: .milliseconds(4))
      }
      try await Task.sleep(for: .milliseconds(30))
      precondition(!job.active && released && delivered.count == 1)
      print("OFFLINE_GAP_DELAYED_PERMISSION_STILL_ACTIVE_PASS")
    }

    do {
      let (parent, bridge, model, live) = try makeHarness()
      let clock = SyntheticPlayClock(bridge: bridge, live: live) { step, _ in
        UInt64(step) * 4 * oneSecond
      }
      let heldPermission = HeldNotification()
      var delivered: [(String, String)] = []
      let job = WholeTapeCaptureModel(
        sampleInterval: .milliseconds(4),
        uptimeNanoseconds: { clock.sample(bridge: bridge) },
        notificationAuthorizationOverride: {
          await heldPermission.hold()
          return true
        },
        notificationDeliveryOverride: { title, body in delivered.append((title, body)) })
      job.notifyWhenFinished = false
      job.gapNotificationThreshold = .minutes1

      bridge.scriptedPlayStep = { step in
        switch step {
        case 1:
          live.captureStatus.observeTransport(response: play, routeIdentity: bridge.route.routeIdentityString, atUptimeNanoseconds: clock.now)
          live.recordSyntheticBatch(completeDVFrames: 15, counters: .init(dvPayloadRecords: 3_750), atUptimeNanoseconds: clock.now)
          return play
        default:
          return play
        }
      }

      job.start(model: model, live: live, destination: parent)
      let deadline = ContinuousClock.now.advanced(by: .seconds(10))
      var requestedStop = false
      while job.active && ContinuousClock.now < deadline {
        if !requestedStop && job.gapAdvisory != nil && heldPermission.pending {
          job.requestStop()
          requestedStop = true
          precondition(job.gapAdvisory == nil)
        }
        try await Task.sleep(for: .milliseconds(4))
      }
      precondition(requestedStop && !job.active && !model.wholeTapeActive,
        "STOP and cleanup must never wait on pending notification permission")
      let permissionCancelled = await heldPermission.release()
      precondition(permissionCancelled)
      try await Task.sleep(for: .milliseconds(30))
      precondition(delivered.isEmpty, "Delayed permission resolving after STOP must never send a gap alert")
      precondition(bridge.commands == [.rewind, .play, .stop])
      print("OFFLINE_GAP_DELAYED_PERMISSION_STOP_WINS_PASS")
    }
  }

  @MainActor static func simulatedSlow() async throws {
    enum Test { case cancel, priorToSubmission, protective, targeted }
    for test in [Test.cancel,.priorToSubmission,.protective,.targeted] {
      let scenario = DriverBridge.Scenario.operatorStop
      let parent = FileManager.default.temporaryDirectory.appendingPathComponent("RewindDV-offline-recovery-\(UUID())")
      try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
      var bytes = Data(repeating: 0, count: 48)
      func put<T: FixedWidthInteger>(_ value: T, _ offset: Int) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes.replaceSubrange(offset..<(offset + $0.count), with: $0) }
      }
      put(UInt32(1),0); put(UInt32(48),4)
      for offset in [8,16,24,32] { put(UInt64(1),offset) }
      put(UInt32(1),40); put(UInt16(1),44)
      let bridge = DriverBridge(scenario, route: try FoundationRoute(data: bytes), parent: parent)
      let model = RewindDVModel(bridge), live = LiveMonitorModel()
      bridge.slowTest = true
      bridge.pauseBeforeSlow = test == .priorToSubmission
      bridge.protective = test == .protective
      var recovery: WholeTapeCaptureModel.RecoveryRequest?
      if test == .targeted {
        let source = DVReviewedRangeExporter.Snapshot(schemaVersion:1,sourceSHA256:String(repeating:"d",count:64),
          frameCount:100,frameByteCount:120000,sourceByteCount:12000000,videoSystem:.ntsc525_60)
        let target = DVGentleRecovery.Target(first:4,endExclusive:45,reason:"Synthetic")
        let plan = try DVGentleRecovery.Plan(source:source,mapSHA256:String(repeating:"e",count:64),tapeLabel:"SYNTHETIC",
          budget:.init(passSeconds:20,cooldownSeconds:10),targets:[target])
        let journal = try DVGentleRecoveryJournal(directory:parent.appendingPathComponent("plan"),creating:plan,
          expectedSource:source,expectedMapSHA256:plan.mapSHA256)
        let when = Date().addingTimeInterval(-90)
        let reserved = try await journal.reserve(target:target.id,route:"prior",positioningSeconds:1,
          confirmedTapeAndPosition:true,now:when)
        try await journal.recordPlayIntent(reserved.id,route:"prior")
        try await journal.finish(reserved.id,result:.init(outcome:"capture_bytes_verified_alignment_unproved",
          observedSeconds:15,verificationSHA256:String(repeating:"a",count:64),nativeDVSHA256:String(repeating:"b",count:64),
          completeFrames:450,note:"synthetic"),physicalStopConfirmed:true,now:when.addingTimeInterval(15))
        recovery = .init(journal:journal,target:target.id,positioningSeconds:5,confirmedTapeAndPosition:true)
      }
      let trial = SlowTrial(.slowForward3,route:bridge.route,seconds:10,context:"dvSP")!
      let job = WholeTapeCaptureModel()
      job.notifyWhenFinished = false
      job.start(model:model,live:live,destination:parent,recovery:recovery,trial:trial)
      precondition(job.active)
      job.start(model:model,live:live,destination:parent,recovery:recovery,trial:trial)
      let limit = ContinuousClock.now.advanced(by:.seconds(26))
      while job.active && ContinuousClock.now < limit {
        if test == .cancel && bridge.phase == .slowForward3 { job.requestStop() }
        if bridge.pendingSlow {
          precondition(!job.canConfirmPhysicalStop)
          job.finishAfterPhysicalStop()
          job.requestStop()
        }
        if test == .protective && job.needsAttention && job.canConfirmPhysicalStop {
          live.physicalStop = true; job.finishAfterPhysicalStop()
        }
        try await Task.sleep(for:.milliseconds(30))
      }
      print("OFFLINE_SLOW",test,bridge.commands,job.status)
      precondition(!job.active && live.receiveStarts == 1 && live.finalizationCount == 1)
      let expected:[DeckCommand] = switch test {
      case .cancel: [.play,.slowForward3,.stop]
      case .priorToSubmission: [.play,.stop]
      case .protective: [.play,.slowForward3]
      case .targeted: [.play,.slowForward3,.play,.stop]
      }
      precondition(bridge.commands == expected)
      precondition(test == .targeted ? model.sample?.operand == 0x35 : model.sample == nil)
      if let plan = recovery?.journal.plan, let folder = recovery?.journal.directory {
        recovery = nil // Release the single-writer lease before reopening.
        let reopened = try DVGentleRecoveryJournal(directory:folder,creating:nil,
          expectedSource:plan.source,expectedMapSHA256:plan.mapSHA256)
        let snapshot = try await reopened.snapshot()
        precondition(snapshot.attempts.count == 2 && snapshot.attempts.last?.slowOperand == 0x35)
        precondition(snapshot.unresolved == nil && snapshot.chargedSeconds == 66)
      }
    }
  }

  @MainActor static func recoveryScenarios() async throws {
    for scenario in [DriverBridge.Scenario.recoveryBounded, .recoveryStatusGap, .recoveryUncertainPlay,
      .recoveryRouteLoss, .recoveryStopFailure, .recoveryEarlyStop, .recoveryNaturalStop, .recoveryNoAdmission, .recoveryJournalWriteFailure] {
      let parent = FileManager.default.temporaryDirectory.appendingPathComponent("RewindDV-offline-recovery-\(UUID())")
      try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
      var bytes = Data(repeating: 0, count: 48)
      func put<T: FixedWidthInteger>(_ value: T, _ offset: Int) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes.replaceSubrange(offset..<(offset + $0.count), with: $0) }
      }
      put(UInt32(1),0); put(UInt32(48),4)
      for offset in [8,16,24,32] { put(UInt64(1),offset) }
      put(UInt32(1),40); put(UInt16(1),44)
      let bridge = DriverBridge(scenario, route: try FoundationRoute(data: bytes), parent: parent)
      let model = RewindDVModel(bridge), live = LiveMonitorModel()
      let source = DVReviewedRangeExporter.Snapshot(schemaVersion: 1, sourceSHA256: String(repeating: "a", count: 64),
        frameCount: 100, frameByteCount: 120000, sourceByteCount: 12000000, videoSystem: .ntsc525_60)
      let target = DVGentleRecovery.Target(first: 1, endExclusive: 10, reason: "Synthetic")
      let mapHash = String(repeating: "b", count: 64)
      let plan = try DVGentleRecovery.Plan(source: source, mapSHA256: mapHash, tapeLabel: "SYNTHETIC NO HARDWARE",
        budget: .init(maximumAttempts: 1, attemptsPerTarget: 1, passSeconds: scenario == .recoveryNaturalStop ? 3 : 1,
          stopAllowanceSeconds: 5, totalReservedSeconds: 30, cooldownSeconds: 10), targets: [target])
      let journal = try DVGentleRecoveryJournal(directory: parent.appendingPathComponent("plan"), creating: plan,
        expectedSource: source, expectedMapSHA256: mapHash)
      let job = WholeTapeCaptureModel(sampleInterval: .milliseconds(20)); job.notifyWhenFinished = false
      if scenario == .recoveryJournalWriteFailure {
        live.onFinalize = {
          let checkpoints = job.evidenceURL!.appendingPathComponent("journal")
          let directory = try! FileManager.default.contentsOfDirectory(at: checkpoints, includingPropertiesForKeys: nil)[0]
          let count = try! FileManager.default.contentsOfDirectory(atPath: directory.path).count
          try! FileManager.default.createDirectory(at: directory.appendingPathComponent(String(format: "%08d.json", count)), withIntermediateDirectories: false)
        }
      }
      job.start(model: model, live: live, destination: parent,
        recovery: .init(journal: journal, target: target.id, positioningSeconds: 0,
          confirmedTapeAndPosition: scenario != .recoveryNoAdmission))
      let deadline = ContinuousClock.now.advanced(by: .seconds(15))
      var manualStop = false
      while job.active && ContinuousClock.now < deadline {
        if scenario == .recoveryEarlyStop, bridge.phase == .play, !job.stopRequested { job.requestStop() }
        if job.needsAttention && job.status.contains("Use physical STOP") {
          precondition(live.active && live.finalizationCount == 0, "Unsafe stop must retain receive")
          manualStop = true; live.physicalStop = true; job.finishAfterPhysicalStop()
        }
        try await Task.sleep(for: .milliseconds(5))
      }
      precondition(!job.active && !live.active, "Recovery did not finish: \(job.status)")
      let expected: [DeckCommand] = scenario == .recoveryNoAdmission ? []
        : [.recoveryUncertainPlay, .recoveryRouteLoss, .recoveryNaturalStop].contains(scenario) ? [.play] : [.play,.stop]
      precondition(bridge.commands == expected, "No rewind, seek, duplicate PLAY or stale STOP: \(bridge.commands)")
      precondition(manualStop == [.recoveryUncertainPlay, .recoveryRouteLoss, .recoveryStopFailure].contains(scenario))
      let snapshot = try await journal.snapshot()
      precondition(snapshot.attempts.count == (scenario == .recoveryNoAdmission ? 0 : 1))
      if scenario != .recoveryNoAdmission {
        precondition(snapshot.unresolved == nil && snapshot.chargedSeconds >= plan.budget.passSeconds + 5)
        precondition(snapshot.attempts[0].result?.verificationSHA256?.count == 64)
        precondition(snapshot.attempts[0].result?.outcome == "verified_raw_capture_no_complete_DV")
        precondition(live.finalizationCount == 1)
        if scenario == .recoveryStopFailure { precondition(snapshot.hasOverrun) }
      }
      if scenario == .recoveryJournalWriteFailure {
        precondition(job.needsAttention && job.status.contains("Job summary could not be persisted/verified"),
          "Recovery completion must retain the job accounting warning")
      }
      print("OFFLINE_RECOVERY_PASS", scenario, job.status)
    }
  }
}
