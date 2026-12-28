// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import RewindDVArchiveCore
@testable import RewindDVMonitorCore

private func validHostBundleInfo() -> [String: Any] {
  [
    "CFBundleShortVersionString": ProductIdentity.version,
    "CFBundleVersion": ProductIdentity.appBuild,
    "RewindDVProductVersion": ProductIdentity.version,
    "RewindDVReleaseChannel": ProductIdentity.channel,
    "RewindDVRequiredDriverBuild": ProductIdentity.driverBuild,
    "RewindDVRequiredDriverVersion": ProductIdentity.driverVersion,
  ]
}

private func makeDVPayloadPacket(sourceNode: UInt8 = 1) -> Data {
  var packet = Data(count: 16 + 480)
  packet[8] = sourceNode & 0x3f
  packet[9] = 120
  packet[10] = 0
  packet[12] = 0x80
  return packet
}

private func makeHDVPayloadPacket(sourceNode: UInt8 = 1) -> Data {
  var packet = Data(count: 16 + 24)
  packet[8] = sourceNode & 0x3f
  packet[9] = 6
  packet[10] = 0xc4
  packet[12] = 0xa0
  packet[13] = 0
  return packet
}

private func makeEmptyHDVEnvelopePacket(sourceNode: UInt8 = 1) -> Data {
  var packet = Data(count: 16)
  packet[8] = sourceNode & 0x3f
  packet[9] = 6
  packet[10] = 0xc4
  packet[12] = 0xa0
  packet[13] = 0
  return packet
}

private func makeInvalidGeometryMPEGClaimPacket(sourceNode: UInt8 = 1) -> Data {
  var packet = Data(count: 16 + 17)
  packet[8] = sourceNode & 0x3f
  packet[9] = 6
  packet[10] = 0xc4
  packet[12] = 0xa0
  packet[13] = 0
  return packet
}

@Test func renderedReportMatchesPublicIssueTemplateStructureAndUncheckedPrivacyBox() throws {
  let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let templateURL = repoRoot.appendingPathComponent(".github/ISSUE_TEMPLATE/test-report.md")
  let template = try String(contentsOf: templateURL, encoding: .utf8)
  let sections = template.components(separatedBy: "\n---\n")
  let templateBody = try #require(sections.count >= 2 ? sections.dropFirst().joined(separator: "\n---\n").trimmingCharacters(in: .whitespacesAndNewlines) : nil)
  let templateLines = templateBody.components(separatedBy: "\n")

  let rendered = SanitizedCompatibilityReport.render(.init(
    validatedAppVersion: SanitizedCompatibilityReport.validatedAppVersion(from: validHostBundleInfo()),
    requiredDriverBuild: SanitizedCompatibilityReport.validatedRequiredDriverBuild(from: validHostBundleInfo()),
    observedDriverAttachment: .from(assessment: .exact, requiredBuild: 207),
    hardwareDisabled: false,
    macOSVersion: "Version 26.2 (Build 25C56)"))
  let renderedLines = rendered.components(separatedBy: "\n")

  #expect(renderedLines.count == templateLines.count)
  for (renderedLine, templateLine) in zip(renderedLines, templateLines) {
    if templateLine.hasPrefix("- [ ] ") {
      #expect(renderedLine == templateLine)
    } else if templateLine.hasPrefix("- ") {
      #expect(renderedLine.hasPrefix(templateLine + " "))
    } else {
      #expect(renderedLine == templateLine)
    }
  }
  #expect(!rendered.contains("- [x]"))
  #expect(!rendered.contains("- [X]"))
}

@Test func defaultUnobservedInputRendersUnknownAcrossAllUnobservedFields() {
  let rendered = SanitizedCompatibilityReport.render(.init(requiredDriverBuild: 207))
  #expect(rendered.contains("- rewindDV app version (About rewindDV): unknown"))
  #expect(rendered.contains("- Driver build (report separately from app version): required: B207; observed attached: unknown"))
  #expect(rendered.contains("- Canonical release tag/URL or full public source commit: unknown"))
  #expect(rendered.contains("- Physical hardware test or synthetic/offline test: unknown"))
  #expect(rendered.contains("- Mac model / Apple Silicon generation: unknown"))
  #expect(rendered.contains("- macOS version/build: unknown"))
  #expect(rendered.contains("- Deck/camcorder manufacturer and model / output settings: unknown"))
  #expect(rendered.contains("- FireWire adapter chain and controller topology (no unique device IDs): unknown"))
  #expect(rendered.contains("- Recorded format (DV / DVCAM / Digital8 / HDV), system mode (NTSC/PAL), SP/LP where applicable: unknown"))
  #expect(rendered.contains("- Destination filesystem: unknown"))
  #expect(rendered.contains("- Actual test duration / whole-tape or bounded test: unknown"))
  #expect(rendered.contains("- Steps performed: unknown"))
  #expect(rendered.contains("- Expected / actual result: unknown"))
  #expect(rendered.contains("- Success/failure stage (connection, playback, capture, stop/finalization, verification, export): unknown"))
  #expect(rendered.contains("- Did physical STOP intervention become necessary? unknown"))
  #expect(rendered.contains("- Sanitized loss/verification summary: unknown"))
  #expect(rendered.contains("- Support ZIP retained locally? (Do not attach it.) unknown"))
  #expect(rendered.contains("- Do you need a private transfer channel? unknown"))
  #expect(rendered.contains("- [ ] I posted only a sanitized summary"))
}

@Test func driverBuildDistinguishesNoAssessmentFromNoneAttachedAndAmbiguousMatches() {
  let noAssessment = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: nil, requiredBuild: 207)
  let noneAttached = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .absent, requiredBuild: 207)
  let exact = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .exact, requiredBuild: 207)
  let wrongSingle = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .differentBuilds([206]), requiredBuild: 207)
  let unidentified = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .differentBuilds([nil]), requiredBuild: 207)
  let mixedWrong = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .differentBuilds([205, nil]), requiredBuild: 207)
  let emptyWrong = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .differentBuilds([]), requiredBuild: 207)
  let ambiguousTwo = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .ambiguous(2), requiredBuild: 207)
  let ambiguousThree = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .ambiguous(3), requiredBuild: 207)
  let ambiguousInvalid = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .ambiguous(1), requiredBuild: 207)
  let exactMissingRequired = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .exact, requiredBuild: nil)
  let ambiguousMissingRequired = SanitizedCompatibilityReport.ObservedDriverAttachment.from(
    assessment: .ambiguous(2), requiredBuild: nil)

  #expect(noAssessment == .unobserved)
  #expect(noAssessment.displayText == "unknown")
  #expect(noneAttached == .noneAttached)
  #expect(noneAttached.displayText == "none attached")
  #expect(exact.displayText == "B207")
  #expect(wrongSingle.displayText == "B206")
  #expect(unidentified.displayText == "unidentified build")
  #expect(mixedWrong.displayText == "B205, unidentified build")
  #expect(emptyWrong == .unobserved)
  #expect(ambiguousTwo.displayText == "B207 (ambiguous: 2 instances)")
  #expect(ambiguousThree.displayText == "B207 (ambiguous: 3 instances)")
  #expect(ambiguousInvalid == .unobserved)
  #expect(exactMissingRequired == .unobserved)
  #expect(ambiguousMissingRequired == .unobserved)

  let unknownRendered = SanitizedCompatibilityReport.render(.init(
    requiredDriverBuild: 207, observedDriverAttachment: noAssessment))
  let absentRendered = SanitizedCompatibilityReport.render(.init(
    requiredDriverBuild: 207, observedDriverAttachment: noneAttached))
  let ambiguousRendered = SanitizedCompatibilityReport.render(.init(
    requiredDriverBuild: 207, observedDriverAttachment: ambiguousTwo))
  #expect(unknownRendered.contains("required: B207; observed attached: unknown"))
  #expect(absentRendered.contains("required: B207; observed attached: none attached"))
  #expect(absentRendered.contains("services visible at the last readiness check"))
  #expect(ambiguousRendered.contains("required: B207; observed attached: B207 (ambiguous: 2 instances)"))
}

@Test func releaseIdentityRequiresExplicitValidatedBundleMetadata() {
  let valid = validHostBundleInfo()
  #expect(
    SanitizedCompatibilityReport.validatedAppVersion(from: valid)
      == "\(ProductIdentity.display) (App build \(ProductIdentity.appBuild))")
  #expect(SanitizedCompatibilityReport.validatedRequiredDriverBuild(from: valid) == UInt64(ProductIdentity.driverBuild))

  var mismatched = valid
  mismatched["CFBundleVersion"] = "999"
  #expect(SanitizedCompatibilityReport.validatedAppVersion(from: mismatched) == nil)
  #expect(SanitizedCompatibilityReport.validatedAppVersion(from: [:]) == nil)

  for badBuild in ["", "0", "0207", "B207", "207.0", "4294967296", "-1"] {
    #expect(SanitizedCompatibilityReport.validatedRequiredDriverBuild(
      from: ["RewindDVRequiredDriverBuild": badBuild]) == nil)
  }

  let sha = "4b0f351a11c61fe270ab6c6958519732211722eb"
  #expect(SanitizedCompatibilityReport.canonicalSourceReference(from: sha) == sha)
  #expect(
    SanitizedCompatibilityReport.canonicalSourceReference(
      from: "Public ad-hoc engineering alpha; source \(sha); hardware installation unqualified") == sha)
  #expect(SanitizedCompatibilityReport.canonicalSourceReference(from: "beta-0.1.27") == "beta-0.1.27")
  #expect(SanitizedCompatibilityReport.canonicalSourceReference(from: "alpha-0.0.87") == "alpha-0.0.87")
  #expect(SanitizedCompatibilityReport.canonicalSourceReference(from: "rc-1.0.0") == "unknown")
  #expect(SanitizedCompatibilityReport.canonicalSourceReference(from: "v1.0.0") == "unknown")
  let releaseURL = "https://github.com/rewinddv/rewindDV/releases/tag/beta-0.1.27"
  #expect(SanitizedCompatibilityReport.canonicalSourceReference(from: releaseURL) == releaseURL)
  let commitURL = "https://github.com/rewinddv/rewindDV/commit/\(sha)"
  #expect(SanitizedCompatibilityReport.canonicalSourceReference(from: commitURL) == commitURL)

  for rejected in [
    nil,
    "",
    "Native Release source candidate; hardware qualification pending",
    "Alpha 0.0.81 / Build183 engineering alpha; ad-hoc signed, not notarized",
    "source 4b0f351",
    "source \(sha)-dirty",
    "source \(sha); source 6bf2b37a3e0b4f415f431721a6a613be8171c1e3",
    "source \(sha); source invalid",
    sha.uppercased(),
    "beta-0.01.27",
    "https://example.com/rewinddv/releases/tag/beta-0.1.27",
    "beta-0.1.27\n/Users/alice/secret",
  ] {
    #expect(SanitizedCompatibilityReport.canonicalSourceReference(from: rejected) == "unknown")
  }

  let spoofedApp = SanitizedCompatibilityReport.render(.init(
    validatedAppVersion: "rewindDV 0.1.27 /Users/alice/evil",
    hardwareDisabled: true,
    macOSVersion: "Version Sony DCRVX2000"))
  #expect(spoofedApp.contains("- rewindDV app version (About rewindDV): unknown"))
  #expect(spoofedApp.contains("- macOS version/build: unknown"))
  #expect(spoofedApp.contains("- Physical hardware test or synthetic/offline test: synthetic/offline (hardware disabled)"))
}

@Test func mediaFormatRequiresObservedPayloadRecordsAndIgnoresEmptyHDVEnvelopes() {
  var emptyHDV = ReceiveMediaFormatEvidence()
  _ = emptyHDV.observe(makeEmptyHDVEnvelopePacket(), transferStatus: 0x11, sourceNode: 1)
  #expect(emptyHDV.sawHDVEnvelope)
  #expect(emptyHDV.requiresHDVExport)
  #expect(emptyHDV.hdvPayloadRecords == 0)
  #expect(
    SanitizedCompatibilityReport.ObservedMediaFormat(
      mediaFormats: emptyHDV, captureElapsed: CaptureElapsedState(), hasReceiveSession: true)
      == .unobserved)

  var invalidMPEG = ReceiveMediaFormatEvidence()
  _ = invalidMPEG.observe(makeInvalidGeometryMPEGClaimPacket(), transferStatus: 0x11, sourceNode: 1)
  #expect(invalidMPEG.hdvClaimedPayloadRecords == 1)
  #expect(invalidMPEG.hdvPayloadRecords == 0)
  #expect(
    SanitizedCompatibilityReport.ObservedMediaFormat(
      mediaFormats: invalidMPEG, captureElapsed: CaptureElapsedState(), hasReceiveSession: true)
      == .unobserved)

  var dvEvidence = ReceiveMediaFormatEvidence()
  _ = dvEvidence.observe(makeDVPayloadPacket(), transferStatus: 0x11, sourceNode: 1)
  #expect(
    SanitizedCompatibilityReport.ObservedMediaFormat(
      mediaFormats: dvEvidence, captureElapsed: CaptureElapsedState(), hasReceiveSession: false)
      == .unobserved)

  var ntscElapsed = CaptureElapsedState()
  ntscElapsed.observeCompleteDVFrame(byteCount: 120_000)
  let dvNTSC = SanitizedCompatibilityReport.ObservedMediaFormat(
    mediaFormats: dvEvidence, captureElapsed: ntscElapsed, hasReceiveSession: true)
  #expect(dvNTSC.displayText.contains("DV DIF stream observed (NTSC 525/60)"))
  #expect(dvNTSC.displayText.contains("SP/LP unknown"))

  var palElapsed = CaptureElapsedState()
  palElapsed.observeCompleteDVFrame(byteCount: 144_000)
  let dvPAL = SanitizedCompatibilityReport.ObservedMediaFormat(
    mediaFormats: dvEvidence, captureElapsed: palElapsed, hasReceiveSession: true)
  #expect(dvPAL.displayText.contains("DV DIF stream observed (PAL 625/50)"))

  var conflictElapsed = CaptureElapsedState()
  conflictElapsed.observeCompleteDVFrame(byteCount: 120_000)
  conflictElapsed.observeCompleteDVFrame(byteCount: 144_000)
  let dvConflict = SanitizedCompatibilityReport.ObservedMediaFormat(
    mediaFormats: dvEvidence, captureElapsed: conflictElapsed, hasReceiveSession: true)
  #expect(dvConflict.displayText.contains("conflicting 525/60 and 625/50"))

  let dvUnknownSystem = SanitizedCompatibilityReport.ObservedMediaFormat(
    mediaFormats: dvEvidence, captureElapsed: CaptureElapsedState(), hasReceiveSession: true)
  #expect(dvUnknownSystem.displayText.contains("system mode unknown"))

  var hdvEvidence = ReceiveMediaFormatEvidence()
  _ = hdvEvidence.observe(makeHDVPayloadPacket(), transferStatus: 0x11, sourceNode: 1)
  let hdv = SanitizedCompatibilityReport.ObservedMediaFormat(
    mediaFormats: hdvEvidence, captureElapsed: CaptureElapsedState(), hasReceiveSession: true)
  #expect(hdv == .hdv)
  #expect(hdv.displayText.contains("HDV MPEG-2 TS CIP payloads observed"))

  var mixedEvidence = dvEvidence
  _ = mixedEvidence.observe(makeHDVPayloadPacket(), transferStatus: 0x11, sourceNode: 1)
  let mixed = SanitizedCompatibilityReport.ObservedMediaFormat(
    mediaFormats: mixedEvidence, captureElapsed: ntscElapsed, hasReceiveSession: true)
  #expect(mixed.displayText.contains("mixed DV DIF (NTSC 525/60) and HDV MPEG-2 TS CIP payloads observed"))
}

@Test func verificationSummaryDistinguishesUnavailableUnknownFromMeasuredZero() {
  let unavailable = SanitizedCompatibilityReport.ObservedVerificationSummary.unverifiedReceiveSession(
    .init(busResetObserved: false))
  #expect(unavailable.displayText.hasPrefix("unverified ended capture session:"))
  #expect(unavailable.displayText.contains("packetsSeen=unknown"))
  #expect(unavailable.displayText.contains("completeDVFrames=unknown"))
  #expect(unavailable.displayText.contains("knownDroppedPackets=unknown"))
  #expect(unavailable.displayText.contains("oversizedPackets=unknown"))
  #expect(unavailable.displayText.contains("dvAssemblerContinuityBreaks=unknown"))
  #expect(unavailable.displayText.contains("incompleteFrames=unknown"))
  #expect(unavailable.displayText.contains("rejectedPackets=unknown"))
  #expect(unavailable.displayText.contains("offlineVerification=unknown"))
  #expect(!unavailable.displayText.contains("=0"))

  let measuredZero = SanitizedCompatibilityReport.ObservedVerificationSummary.unverifiedReceiveSession(
    .init(
      mediaFormat: .dv(system: nil, conflictingSystems: false),
      packetsSeen: 1000,
      completeDVFrames: 0,
      knownDroppedPackets: 0,
      oversizedPackets: 0,
      dvAssemblerContinuityBreaks: 0,
      incompleteFrames: 0,
      rejectedPackets: 0,
      busResetObserved: true))
  #expect(measuredZero.displayText.contains("packetsSeen=1000"))
  #expect(measuredZero.displayText.contains("completeDVFrames=0"))
  #expect(measuredZero.displayText.contains("knownDroppedPackets=0"))
  #expect(measuredZero.displayText.contains("busResetObserved=yes"))
  #expect(measuredZero.displayText.contains("offlineVerification=unknown"))

  let monitorOnly = SanitizedCompatibilityReport.ObservedVerificationSummary.unverifiedReceiveSession(
    .init(
      ingestRequested: false,
      mediaFormat: .dv(system: nil, conflictingSystems: false),
      packetsSeen: 900,
      completeDVFrames: 3,
      knownDroppedPackets: 0,
      oversizedPackets: 0,
      dvAssemblerContinuityBreaks: 0,
      incompleteFrames: 0,
      rejectedPackets: 0,
      busResetObserved: false))
  #expect(monitorOnly.displayText.hasPrefix("monitor-only receive session (no archival capture):"))
  #expect(monitorOnly.displayText.contains("completeDVFrames=3"))
  #expect(!monitorOnly.displayText.contains("offlineVerification="))

  let segmented = SanitizedCompatibilityReport.render(.init(
    requiredDriverBuild: 207,
    observedDriverAttachment: .from(assessment: .exact, requiredBuild: 207),
    mediaFormat: .dv(system: .ntsc525_60, conflictingSystems: false),
    verificationSummary: .dvVerified(.init(
      completeDVFrames: 500,
      dvBytes: 60_000_000,
      rawRecordCount: 125_000,
      knownDroppedPackets: 0,
      hostRingDrops: 0,
      oversizedPackets: 0,
      cipDiscontinuities: 0,
      incompleteFrames: 0,
      rejectedPackets: 0,
      rawTransportGapEvents: 0,
      terminalPartialFrames: nil,
      exactLostFrameCount: nil,
      busResetTerminated: false,
      integritySHA256Verified: true,
      nativeDVRereadVerified: true,
      finalAcknowledgementConfirmed: true)),
    priorInterruptedSegments: 1))
  #expect(segmented.contains("DV system based on previewed frames"))
  #expect(segmented.contains("current continuation segment only (priorInterruptedSegments=1)"))
  #expect(segmented.contains("segmented continuation (priorInterruptedSegments=1; final segment only, earlier segments and reset-gap loss excluded): DV verification: completeDVFrames=500"))
}

@Test func formatterExcludesPathsHashesRawBytesGUIDsAndDeviceStrings() {
  let pathA = "/Users/alice/Pictures/DubaiTrip/WholeTape Capture/capture.dv"
  let pathB = "/Volumes/ArchiveDrive/flights/flight.ndjson"
  let guid = "0x080046010289632C"
  let deviceString = "Sony DCR-VX2000 SN:987654"
  let rawHash = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let dvHash = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  let journalHash = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  let manifestHash = "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
  let wireBase64 = Data(repeating: 0x5a, count: 128).base64EncodedString()

  let dvVerification = DVIngestVerification(
    schemaVersion: 1,
    completeDVFrames: 1800,
    dvBytes: 216_000_000,
    rawRecordCount: 450_000,
    rawRecordBytes: 220_000_000,
    rawRecordSHA256: rawHash,
    nativeDVSHA256: dvHash,
    journalSHA256: journalHash,
    frameManifestSHA256: manifestHash,
    frameManifestBytes: 12_345,
    hostRingDrops: 0,
    oversizedPackets: 0,
    knownDroppedPackets: 0,
    CIPDiscontinuities: 0,
    rejectedPackets: 0,
    incompleteFrames: 0,
    finalAcknowledgementConfirmed: true,
    legacyStoppedSnapshotUsed: false,
    rawTransportGapEvents: 0,
    integritySHA256Verified: true,
    nativeDVRereadVerified: true,
    hardwareContinuity: "leaked \(deviceString) \(pathA)",
    exactLostFrameCount: nil,
    sourceMediaDamage: "leaked \(guid)",
    captureFile: pathA,
    frameManifestFile: pathB,
    verificationFile: "/Users/alice/verification.json",
    finalStatusWireBase64: wireBase64,
    dbcDiscontinuitiesAfterEmptyPackets: 0,
    dbcDiscontinuitiesDiscardingPartialFrames: 0,
    terminalPartialFrames: nil)

  let dvRendered = SanitizedCompatibilityReport.render(.init(
    validatedAppVersion: SanitizedCompatibilityReport.validatedAppVersion(from: validHostBundleInfo()),
    requiredDriverBuild: 207,
    observedDriverAttachment: .from(assessment: .exact, requiredBuild: 207),
    candidateRevisionMetadata: "\(deviceString) \(pathA) \(guid)",
    hardwareDisabled: false,
    macOSVersion: "Version 26.2 (Build 25C56) \(guid) \(pathB)",
    mediaFormat: .dv(system: .ntsc525_60, conflictingSystems: false),
    verificationSummary: .dvVerified(.init(dvVerification))))

  #expect(dvRendered.contains("completeDVFrames=1800"))
  #expect(dvRendered.contains("knownDroppedPackets=0"))
  #expect(dvRendered.contains("terminalPartialFrames=unknown"))
  #expect(dvRendered.contains("exactLostFrameCount=unknown"))
  #expect(dvRendered.contains("integritySHA256Verified=yes"))
  #expect(dvRendered.contains("- Canonical release tag/URL or full public source commit: unknown"))
  #expect(dvRendered.contains("- macOS version/build: unknown"))

  var assembler = HDVTransportAssembler()
  _ = assembler.consumePreservedPacket(makeHDVPayloadPacket(), transferStatus: 0x11,
    expectedSourceNode: 1, recordSequence: 1, rawPayloadByteOffset: 0)
  let partial = assembler.finish().summary
  #expect(partial.discardedSourceFragments == 1)
  let hdvVerification = HDVIngestVerification(
    schemaVersion: 1,
    transportPacketCount: 5000,
    transportBytes: 940_000,
    rawRecordCount: 4000,
    rawRecordBytes: 1_200_000,
    rawRecordSHA256: rawHash,
    nativeTSSHA256: dvHash,
    journalSHA256: journalHash,
    packetManifestSHA256: manifestHash,
    packetManifestBytes: 9000,
    hostRingDrops: 0,
    oversizedPackets: 0,
    knownDroppedPackets: 0,
    rawTransportGapEvents: 0,
    transportSummary: partial,
    diagnosticSample: [
      HDVTransportDiagnostic(
        kind: .rejectedPreservedPacket,
        message: "leaked \(deviceString) \(pathA) \(guid)",
        recordSequence: 1)
    ],
    diagnosticSampleTruncated: false,
    finalAcknowledgementConfirmed: true,
    integritySHA256Verified: true,
    nativeTSRereadVerified: true,
    hardwareContinuity: "leaked \(guid)",
    exactLostTransportPacketCount: nil,
    sourceMediaDamage: "leaked \(deviceString)",
    captureFile: pathA,
    packetManifestFile: pathB,
    verificationFile: "/Users/alice/hdv-verification.json",
    finalStatusWireBase64: wireBase64)

  let hdvRendered = SanitizedCompatibilityReport.render(.init(
    validatedAppVersion: SanitizedCompatibilityReport.validatedAppVersion(from: validHostBundleInfo()),
    requiredDriverBuild: 207,
    observedDriverAttachment: .from(assessment: .exact, requiredBuild: 207),
    candidateRevisionMetadata: nil,
    hardwareDisabled: false,
    macOSVersion: "Version 26.2 (Build 25C56)",
    mediaFormat: .hdv,
    verificationSummary: .hdvVerified(.init(hdvVerification))))

  #expect(hdvRendered.contains("HDV verification: transportPacketCount=5000"))
  #expect(hdvRendered.contains("exactLostTransportPacketCount=unknown"))
  #expect(hdvRendered.contains("nativeTSRereadVerified=yes"))
  #expect(hdvRendered.contains("leadingSourceFragments=0"))
  #expect(hdvRendered.contains("discardedSourceFragments=1"))

  for rendered in [dvRendered, hdvRendered] {
    for forbidden in [
      pathA, pathB, "/Users/", "/Volumes/", guid, deviceString, "VX2000", "987654",
      rawHash, dvHash, journalHash, manifestHash, wireBase64, "leaked",
    ] {
      #expect(!rendered.contains(forbidden), "rendered report leaked forbidden token: \(forbidden)")
    }
  }
}

@Test func reportRejectsUnrecognizedMetadataAndMalformedOSValues() {
  typealias Report = SanitizedCompatibilityReport
  let sha = String(repeating: "a", count: 40)
  for value in ["beta-0.1.28\n", "local; source \(sha); dirty",
                "source \(sha)", "https://github.com/rewinddv/rewindDV/releases/tag/v1.0.0"] {
    #expect(Report.canonicalSourceReference(from: value) == "unknown")
  }
  let current = "\(ProductIdentity.channel)-\(ProductIdentity.version)"
  let currentReport = Report.render(.init(candidateRevisionMetadata: current))
  #expect(currentReport.contains("source commit: " + current))
  let wrong = Report.render(.init(candidateRevisionMetadata: "alpha-0.0.1"))
  #expect(wrong.contains("source commit: unknown"))
  #expect(Report.render(.init(candidateRevisionMetadata: sha)).contains("confirm public revision"))
  let offline = "Public offline-only ad-hoc engineering alpha; source \(sha); no DriverKit activation or physical acquisition"
  #expect(Report.canonicalSourceReference(from: offline) == sha)
  for value in ["Version 27 My Mac", "Version 27.3 (Build 26C91) extra",
                "Version 27.3 (Build 26C91)\n", "Version 27.３ (Build 26C91)", "Version 27.3 (Build Serial)"] {
    #expect(Report.sanitizedOSVersion(value) == "unknown")
  }
  for value in ["Version 27.3.1 (Build 26C91)", "Version 26.2 (Build 25C56)", "Version 27.0 (Build 26A5001a)"] {
    #expect(Report.sanitizedOSVersion(value) == value)
  }
}

@Test func malformedMPEGClaimDoesNotEstablishASecondStream() {
  var evidence = ReceiveMediaFormatEvidence()
  evidence.observe(makeDVPayloadPacket(), transferStatus: 0x11, sourceNode: 1)
  evidence.observe(makeInvalidGeometryMPEGClaimPacket(), transferStatus: 0x11, sourceNode: 1)
  var elapsed = CaptureElapsedState()
  elapsed.observeCompleteDVFrame(byteCount: 144_000)
  let text = SanitizedCompatibilityReport.ObservedMediaFormat(
    mediaFormats: evidence, captureElapsed: elapsed, hasReceiveSession: true).displayText
  #expect(text.contains("PAL 625/50"))
  #expect(text.contains("unverified MPEG claim"))
  #expect(!text.contains("and MPEG CIP payloads observed"))
}

@Test func receiveCountsRequireProvenDVAndKeepFinalDriverCounters() {
  typealias Report = SanitizedCompatibilityReport
  let others: [Report.ObservedMediaFormat] = [
    .unobserved, .hdv, .mixedDVAndHDV(dvSystem: nil, conflictingDVSystems: false),
    .mixedDVAndMPEGClaim(dvSystem: .ntsc525_60, conflictingDVSystems: false),
  ]
  for ingest in [false, true] {
    for media in others + [.dv(system: .pal625_50, conflictingSystems: false)] {
      let text = Report.ObservedVerificationSummary.unverifiedReceiveSession(.init(
        ingestRequested: ingest, mediaFormat: media, packetsSeen: 8, completeDVFrames: 0,
        knownDroppedPackets: 0, oversizedPackets: 1, dvAssemblerContinuityBreaks: 2,
        incompleteFrames: 0, rejectedPackets: 0, busResetObserved: false)).displayText
      #expect(text.contains("packetsSeen=8"))
      #expect(text.contains("knownDroppedPackets=0"))
      #expect(text.contains("oversizedPackets=1"))
      #expect(!text.contains("CIPDiscontinuities="))
      if case .dv = media {
        #expect(text.contains("dvAssemblerContinuityBreaks=2"))
        #expect(text.contains("completeDVFrames=0"))
      } else {
        for field in ["completeDVFrames", "dvAssemblerContinuityBreaks", "incompleteFrames", "rejectedPackets"] {
          #expect(text.contains(field + "=unknown"))
        }
      }
    }
  }
  #expect(Report.ObservedVerificationSummary.unverifiedReceiveSession(.init())
    .displayText.contains("busResetObserved=unknown"))
}
