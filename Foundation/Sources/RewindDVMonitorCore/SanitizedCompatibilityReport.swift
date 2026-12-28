// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation
#if canImport(RewindDVArchiveCore)
import RewindDVArchiveCore
#endif

/// Pure, local-only Markdown formatter aligned with `.github/ISSUE_TEMPLATE/test-report.md`.
///
/// Privacy and evidence boundary: this type accepts only explicitly allowlisted
/// metadata, typed readiness assessments, observed payload/frame format facts,
/// and numeric/boolean verification counters. It never accepts file paths,
/// arbitrary URLs, GUIDs, raw Config ROM device strings, SHA-256 capture hashes, raw
/// wire bytes, or free-form diagnostic logs. Unobserved values always render as
/// `unknown`, and the privacy attestation checkbox always remains unchecked.
public enum SanitizedCompatibilityReport {
  public enum ReadinessAssessment: Equatable, Sendable {
    case absent
    case differentBuilds([UInt64?])
    case exact
    case ambiguous(Int)
  }

  public enum ObservedDriverAttachment: Equatable, Sendable {
    case unobserved
    case noneAttached
    case exact(UInt64)
    case differentBuilds([UInt64?])
    case ambiguousExact(build: UInt64, count: Int)

    public static func from(
      assessment: ReadinessAssessment?,
      requiredBuild: UInt64?
    ) -> ObservedDriverAttachment {
      guard let assessment else { return .unobserved }
      switch assessment {
      case .absent:
        return .noneAttached
      case .exact:
        guard let requiredBuild, requiredBuild > 0 else { return .unobserved }
        return .exact(requiredBuild)
      case .differentBuilds(let builds):
        return builds.isEmpty ? .unobserved : .differentBuilds(builds)
      case .ambiguous(let count):
        guard let requiredBuild, requiredBuild > 0, count > 1 else { return .unobserved }
        return .ambiguousExact(build: requiredBuild, count: count)
      }
    }

    public var displayText: String {
      switch self {
      case .unobserved:
        return "unknown"
      case .noneAttached:
        return "none attached"
      case .exact(let build):
        return build > 0 ? "B\(build)" : "unknown"
      case .differentBuilds(let builds):
        guard !builds.isEmpty else { return "unknown" }
        return builds
          .map { build in
            guard let build, build > 0 else { return "unidentified build" }
            return "B\(build)"
          }
          .joined(separator: ", ")
      case .ambiguousExact(let build, let count):
        guard build > 0, count > 1 else { return "unknown" }
        return "B\(build) (ambiguous: \(count) instances)"
      }
    }
  }

  public enum ObservedMediaFormat: Equatable, Sendable {
    case unobserved
    case dv(system: CaptureElapsedState.DVSystem?, conflictingSystems: Bool)
    case hdv
    case mixedDVAndHDV(dvSystem: CaptureElapsedState.DVSystem?, conflictingDVSystems: Bool)
    case mixedDVAndMPEGClaim(dvSystem: CaptureElapsedState.DVSystem?, conflictingDVSystems: Bool)

    /// Distinguishes observed payload records from empty CIP envelopes or
    /// exporter routing flags. Empty packets never establish a recorded format.
    public init(
      mediaFormats: ReceiveMediaFormatEvidence,
      captureElapsed: CaptureElapsedState,
      hasReceiveSession: Bool
    ) {
      guard hasReceiveSession else {
        self = .unobserved
        return
      }
      let hasDV = mediaFormats.dvPayloadRecords > 0
      let hasHDV = mediaFormats.hdvPayloadRecords > 0
      let hasMPEGClaim = mediaFormats.hdvClaimedPayloadRecords > 0
      if hasDV && hasHDV {
        self = .mixedDVAndHDV(
          dvSystem: captureElapsed.system,
          conflictingDVSystems: captureElapsed.conflictingSystems)
      } else if hasDV && hasMPEGClaim {
        self = .mixedDVAndMPEGClaim(
          dvSystem: captureElapsed.system,
          conflictingDVSystems: captureElapsed.conflictingSystems)
      } else if hasDV {
        self = .dv(
          system: captureElapsed.system,
          conflictingSystems: captureElapsed.conflictingSystems)
      } else if hasHDV {
        self = .hdv
      } else {
        self = .unobserved
      }
    }

    public var displayText: String {
      switch self {
      case .unobserved:
        return "unknown"
      case .dv(let system, let conflicting):
        if conflicting {
          return "DV DIF stream observed (conflicting 525/60 and 625/50 frame sizes); physical cassette type (DV/DVCAM/Digital8) and SP/LP unknown"
        }
        switch system {
        case .ntsc525_60:
          return "DV DIF stream observed (NTSC 525/60); physical cassette type (DV/DVCAM/Digital8) and SP/LP unknown"
        case .pal625_50:
          return "DV DIF stream observed (PAL 625/50); physical cassette type (DV/DVCAM/Digital8) and SP/LP unknown"
        case nil:
          return "DV DIF CIP payloads observed (system mode unknown); physical cassette type (DV/DVCAM/Digital8) and SP/LP unknown"
        }
      case .hdv:
        return "HDV MPEG-2 TS CIP payloads observed; system mode, physical cassette type and SP/LP unknown"
      case .mixedDVAndHDV(let system, let conflicting):
        return Self.mixedDisplayText(
          secondFormat: "HDV MPEG-2 TS",
          dvSystem: system,
          conflictingDVSystems: conflicting)
      case .mixedDVAndMPEGClaim(let system, let conflicting):
        let dv = Self.dv(system: system, conflictingSystems: conflicting)
        return dv.displayText + ". Additional unverified MPEG claim (invalid geometry)."
      }
    }

    private static func mixedDisplayText(
      secondFormat: String,
      dvSystem: CaptureElapsedState.DVSystem?,
      conflictingDVSystems: Bool
    ) -> String {
      if conflictingDVSystems {
        return "mixed DV DIF (conflicting 525/60 and 625/50 frame sizes) and \(secondFormat) CIP payloads observed; physical cassette type and SP/LP unknown"
      }
      switch dvSystem {
      case .ntsc525_60:
        return "mixed DV DIF (NTSC 525/60) and \(secondFormat) CIP payloads observed; physical cassette type and SP/LP unknown"
      case .pal625_50:
        return "mixed DV DIF (PAL 625/50) and \(secondFormat) CIP payloads observed; physical cassette type and SP/LP unknown"
      case nil:
        return "mixed DV DIF and \(secondFormat) CIP payloads observed; system mode, physical cassette type and SP/LP unknown"
      }
    }
  }

  public struct DVVerificationCounts: Equatable, Sendable {
    public let completeDVFrames: UInt64
    public let dvBytes: UInt64
    public let rawRecordCount: UInt64
    public let knownDroppedPackets: UInt64
    public let hostRingDrops: UInt64
    public let oversizedPackets: UInt64
    public let cipDiscontinuities: UInt64
    public let incompleteFrames: UInt64
    public let rejectedPackets: UInt64
    public let rawTransportGapEvents: UInt64
    public let terminalPartialFrames: UInt64?
    public let exactLostFrameCount: UInt64?
    public let busResetTerminated: Bool
    public let integritySHA256Verified: Bool
    public let nativeDVRereadVerified: Bool
    public let finalAcknowledgementConfirmed: Bool

    public init(
      completeDVFrames: UInt64,
      dvBytes: UInt64,
      rawRecordCount: UInt64,
      knownDroppedPackets: UInt64,
      hostRingDrops: UInt64,
      oversizedPackets: UInt64,
      cipDiscontinuities: UInt64,
      incompleteFrames: UInt64,
      rejectedPackets: UInt64,
      rawTransportGapEvents: UInt64,
      terminalPartialFrames: UInt64?,
      exactLostFrameCount: UInt64?,
      busResetTerminated: Bool,
      integritySHA256Verified: Bool,
      nativeDVRereadVerified: Bool,
      finalAcknowledgementConfirmed: Bool
    ) {
      self.completeDVFrames = completeDVFrames
      self.dvBytes = dvBytes
      self.rawRecordCount = rawRecordCount
      self.knownDroppedPackets = knownDroppedPackets
      self.hostRingDrops = hostRingDrops
      self.oversizedPackets = oversizedPackets
      self.cipDiscontinuities = cipDiscontinuities
      self.incompleteFrames = incompleteFrames
      self.rejectedPackets = rejectedPackets
      self.rawTransportGapEvents = rawTransportGapEvents
      self.terminalPartialFrames = terminalPartialFrames
      self.exactLostFrameCount = exactLostFrameCount
      self.busResetTerminated = busResetTerminated
      self.integritySHA256Verified = integritySHA256Verified
      self.nativeDVRereadVerified = nativeDVRereadVerified
      self.finalAcknowledgementConfirmed = finalAcknowledgementConfirmed
    }

    public init(_ verification: DVIngestVerification) {
      self.init(
        completeDVFrames: verification.completeDVFrames,
        dvBytes: verification.dvBytes,
        rawRecordCount: verification.rawRecordCount,
        knownDroppedPackets: verification.knownDroppedPackets,
        hostRingDrops: verification.hostRingDrops,
        oversizedPackets: verification.oversizedPackets,
        cipDiscontinuities: verification.CIPDiscontinuities,
        incompleteFrames: verification.incompleteFrames,
        rejectedPackets: verification.rejectedPackets,
        rawTransportGapEvents: verification.rawTransportGapEvents,
        terminalPartialFrames: verification.terminalPartialFrames,
        exactLostFrameCount: verification.exactLostFrameCount,
        busResetTerminated: verification.busResetTerminated,
        integritySHA256Verified: verification.integritySHA256Verified,
        nativeDVRereadVerified: verification.nativeDVRereadVerified,
        finalAcknowledgementConfirmed: verification.finalAcknowledgementConfirmed)
    }
  }

  public struct HDVVerificationCounts: Equatable, Sendable {
    public let transportPacketCount: UInt64
    public let transportBytes: UInt64
    public let rawRecordCount: UInt64
    public let knownDroppedPackets: UInt64
    public let hostRingDrops: UInt64
    public let oversizedPackets: UInt64
    public let rawTransportGapEvents: UInt64
    public let rejectedPreservedPackets: UInt64
    public let leadingSourceFragments: UInt64
    public let discardedSourceFragments: UInt64
    public let cipDBCDiscontinuities: UInt64
    public let transportSyncByteErrors: UInt64
    public let transportErrorIndicatorPackets: UInt64
    public let transportStructureErrors: UInt64
    public let continuityCounterObservations: UInt64
    public let exactLostTransportPacketCount: UInt64?
    public let busResetTerminated: Bool
    public let integritySHA256Verified: Bool
    public let nativeTSRereadVerified: Bool
    public let finalAcknowledgementConfirmed: Bool

    public init(
      transportPacketCount: UInt64,
      transportBytes: UInt64,
      rawRecordCount: UInt64,
      knownDroppedPackets: UInt64,
      hostRingDrops: UInt64,
      oversizedPackets: UInt64,
      rawTransportGapEvents: UInt64,
      rejectedPreservedPackets: UInt64,
      leadingSourceFragments: UInt64,
      discardedSourceFragments: UInt64,
      cipDBCDiscontinuities: UInt64,
      transportSyncByteErrors: UInt64,
      transportErrorIndicatorPackets: UInt64,
      transportStructureErrors: UInt64,
      continuityCounterObservations: UInt64,
      exactLostTransportPacketCount: UInt64?,
      busResetTerminated: Bool,
      integritySHA256Verified: Bool,
      nativeTSRereadVerified: Bool,
      finalAcknowledgementConfirmed: Bool
    ) {
      self.transportPacketCount = transportPacketCount
      self.transportBytes = transportBytes
      self.rawRecordCount = rawRecordCount
      self.knownDroppedPackets = knownDroppedPackets
      self.hostRingDrops = hostRingDrops
      self.oversizedPackets = oversizedPackets
      self.rawTransportGapEvents = rawTransportGapEvents
      self.rejectedPreservedPackets = rejectedPreservedPackets
      self.leadingSourceFragments = leadingSourceFragments
      self.discardedSourceFragments = discardedSourceFragments
      self.cipDBCDiscontinuities = cipDBCDiscontinuities
      self.transportSyncByteErrors = transportSyncByteErrors
      self.transportErrorIndicatorPackets = transportErrorIndicatorPackets
      self.transportStructureErrors = transportStructureErrors
      self.continuityCounterObservations = continuityCounterObservations
      self.exactLostTransportPacketCount = exactLostTransportPacketCount
      self.busResetTerminated = busResetTerminated
      self.integritySHA256Verified = integritySHA256Verified
      self.nativeTSRereadVerified = nativeTSRereadVerified
      self.finalAcknowledgementConfirmed = finalAcknowledgementConfirmed
    }

    public init(_ verification: HDVIngestVerification) {
      self.init(
        transportPacketCount: verification.transportPacketCount,
        transportBytes: verification.transportBytes,
        rawRecordCount: verification.rawRecordCount,
        knownDroppedPackets: verification.knownDroppedPackets,
        hostRingDrops: verification.hostRingDrops,
        oversizedPackets: verification.oversizedPackets,
        rawTransportGapEvents: verification.rawTransportGapEvents,
        rejectedPreservedPackets: verification.transportSummary.rejectedPreservedPackets,
        leadingSourceFragments: verification.transportSummary.leadingSourceFragments,
        discardedSourceFragments: verification.transportSummary.discardedSourceFragments,
        cipDBCDiscontinuities: verification.transportSummary.CIPDBCDiscontinuities,
        transportSyncByteErrors: verification.transportSummary.transportSyncByteErrors,
        transportErrorIndicatorPackets: verification.transportSummary.transportErrorIndicatorPackets,
        transportStructureErrors: verification.transportSummary.transportStructureErrors,
        continuityCounterObservations: verification.transportSummary.continuityCounterObservations,
        exactLostTransportPacketCount: verification.exactLostTransportPacketCount,
        busResetTerminated: verification.busResetTerminated,
        integritySHA256Verified: verification.integritySHA256Verified,
        nativeTSRereadVerified: verification.nativeTSRereadVerified,
        finalAcknowledgementConfirmed: verification.finalAcknowledgementConfirmed)
    }
  }

  /// Counters for an ended receive session where offline media verification
  /// did not run (either monitor-only or an interrupted/unverified capture).
  /// Each counter is optional so unavailable counts render as `unknown` rather
  /// than a fabricated zero.
  public struct UnverifiedReceiveCounts: Equatable, Sendable {
    public let ingestRequested: Bool
    public let packetsSeen: UInt64?
    public let completeDVFrames: UInt64?
    public let knownDroppedPackets: UInt64?
    public let oversizedPackets: UInt64?
    public let dvAssemblerContinuityBreaks: UInt64?
    public let incompleteFrames: UInt64?
    public let rejectedPackets: UInt64?
    public let busResetObserved: Bool?

    public init(
      ingestRequested: Bool = true,
      mediaFormat: ObservedMediaFormat = .unobserved,
      packetsSeen: UInt64? = nil,
      completeDVFrames: UInt64? = nil,
      knownDroppedPackets: UInt64? = nil,
      oversizedPackets: UInt64? = nil,
      dvAssemblerContinuityBreaks: UInt64? = nil,
      incompleteFrames: UInt64? = nil,
      rejectedPackets: UInt64? = nil,
      busResetObserved: Bool? = nil
    ) {
      // MPEG claims bypass the DV assembler. Its counters cannot describe an
      // HDV, mixed or unidentified session, even when the final values are zero.
      let dvOnly: Bool
      if case .dv = mediaFormat { dvOnly = true } else { dvOnly = false }
      self.ingestRequested = ingestRequested
      self.packetsSeen = packetsSeen
      self.completeDVFrames = dvOnly ? completeDVFrames : nil
      self.knownDroppedPackets = knownDroppedPackets
      self.oversizedPackets = oversizedPackets
      self.dvAssemblerContinuityBreaks = dvOnly ? dvAssemblerContinuityBreaks : nil
      self.incompleteFrames = dvOnly ? incompleteFrames : nil
      self.rejectedPackets = dvOnly ? rejectedPackets : nil
      self.busResetObserved = busResetObserved
    }
  }

  public enum ObservedVerificationSummary: Equatable, Sendable {
    case unobserved
    case dvVerified(DVVerificationCounts)
    case hdvVerified(HDVVerificationCounts)
    case unverifiedReceiveSession(UnverifiedReceiveCounts)

    public var displayText: String {
      switch self {
      case .unobserved:
        return "unknown"
      case .dvVerified(let c):
        return [
          "DV verification: completeDVFrames=\(c.completeDVFrames)",
          "dvBytes=\(c.dvBytes)",
          "rawRecordCount=\(c.rawRecordCount)",
          "knownDroppedPackets=\(c.knownDroppedPackets)",
          "hostRingDrops=\(c.hostRingDrops)",
          "oversizedPackets=\(c.oversizedPackets)",
          "CIPDiscontinuities=\(c.cipDiscontinuities)",
          "incompleteFrames=\(c.incompleteFrames)",
          "rejectedPackets=\(c.rejectedPackets)",
          "rawTransportGapEvents=\(c.rawTransportGapEvents)",
          "terminalPartialFrames=\(Self.optionalCount(c.terminalPartialFrames))",
          "exactLostFrameCount=\(Self.optionalCount(c.exactLostFrameCount))",
          "busResetTerminated=\(Self.boolText(c.busResetTerminated))",
          "integritySHA256Verified=\(Self.boolText(c.integritySHA256Verified))",
          "nativeDVRereadVerified=\(Self.boolText(c.nativeDVRereadVerified))",
          "finalAcknowledgementConfirmed=\(Self.boolText(c.finalAcknowledgementConfirmed))",
          "hardwareContinuity=unknown",
        ].joined(separator: ", ")
      case .hdvVerified(let c):
        return [
          "HDV verification: transportPacketCount=\(c.transportPacketCount)",
          "transportBytes=\(c.transportBytes)",
          "rawRecordCount=\(c.rawRecordCount)",
          "knownDroppedPackets=\(c.knownDroppedPackets)",
          "hostRingDrops=\(c.hostRingDrops)",
          "oversizedPackets=\(c.oversizedPackets)",
          "rawTransportGapEvents=\(c.rawTransportGapEvents)",
          "rejectedPreservedPackets=\(c.rejectedPreservedPackets)",
          "leadingSourceFragments=\(c.leadingSourceFragments)",
          "discardedSourceFragments=\(c.discardedSourceFragments)",
          "CIPDBCDiscontinuities=\(c.cipDBCDiscontinuities)",
          "transportSyncByteErrors=\(c.transportSyncByteErrors)",
          "transportErrorIndicatorPackets=\(c.transportErrorIndicatorPackets)",
          "transportStructureErrors=\(c.transportStructureErrors)",
          "continuityCounterObservations=\(c.continuityCounterObservations)",
          "exactLostTransportPacketCount=\(Self.optionalCount(c.exactLostTransportPacketCount))",
          "busResetTerminated=\(Self.boolText(c.busResetTerminated))",
          "integritySHA256Verified=\(Self.boolText(c.integritySHA256Verified))",
          "nativeTSRereadVerified=\(Self.boolText(c.nativeTSRereadVerified))",
          "finalAcknowledgementConfirmed=\(Self.boolText(c.finalAcknowledgementConfirmed))",
          "hardwareContinuity=unknown",
        ].joined(separator: ", ")
      case .unverifiedReceiveSession(let c):
        let prefix = c.ingestRequested
          ? "unverified ended capture session"
          : "monitor-only receive session (no archival capture)"
        var fields = [
          "\(prefix): packetsSeen=\(Self.optionalCount(c.packetsSeen))",
          "completeDVFrames=\(Self.optionalCount(c.completeDVFrames))",
          "knownDroppedPackets=\(Self.optionalCount(c.knownDroppedPackets))",
          "oversizedPackets=\(Self.optionalCount(c.oversizedPackets))",
          "dvAssemblerContinuityBreaks=\(Self.optionalCount(c.dvAssemblerContinuityBreaks))",
          "incompleteFrames=\(Self.optionalCount(c.incompleteFrames))",
          "rejectedPackets=\(Self.optionalCount(c.rejectedPackets))",
          "busResetObserved=\(c.busResetObserved.map(Self.boolText) ?? "unknown")",
        ]
        if c.ingestRequested {
          fields.append("offlineVerification=unknown")
        }
        fields.append("hardwareContinuity=unknown")
        return fields.joined(separator: ", ")
      }
    }

    private static func optionalCount(_ value: UInt64?) -> String {
      value.map(String.init) ?? "unknown"
    }

    private static func boolText(_ value: Bool) -> String {
      value ? "yes" : "no"
    }
  }

  public struct Input: Equatable, Sendable {
    public var validatedAppVersion: String?
    public var requiredDriverBuild: UInt64?
    public var observedDriverAttachment: ObservedDriverAttachment
    public var candidateRevisionMetadata: String?
    public var hardwareDisabled: Bool
    public var macOSVersion: String?
    public var mediaFormat: ObservedMediaFormat
    public var verificationSummary: ObservedVerificationSummary
    public var priorInterruptedSegments: Int

    public init(
      validatedAppVersion: String? = nil,
      requiredDriverBuild: UInt64? = nil,
      observedDriverAttachment: ObservedDriverAttachment = .unobserved,
      candidateRevisionMetadata: String? = nil,
      hardwareDisabled: Bool = false,
      macOSVersion: String? = nil,
      mediaFormat: ObservedMediaFormat = .unobserved,
      verificationSummary: ObservedVerificationSummary = .unobserved,
      priorInterruptedSegments: Int = 0
    ) {
      self.validatedAppVersion = validatedAppVersion
      self.requiredDriverBuild = requiredDriverBuild
      self.observedDriverAttachment = observedDriverAttachment
      self.candidateRevisionMetadata = candidateRevisionMetadata
      self.hardwareDisabled = hardwareDisabled
      self.macOSVersion = macOSVersion
      self.mediaFormat = mediaFormat
      self.verificationSummary = verificationSummary
      self.priorInterruptedSegments = max(0, priorInterruptedSegments)
    }
  }

  /// Populates app release identity only when explicit host bundle metadata
  /// matches compiled `ProductIdentity`. Unpackaged or mismatched bundles
  /// degrade to `nil` (`unknown`).
  public static func validatedAppVersion(from info: [String: Any]) -> String? {
    guard ProductIdentity.matchesHost(info) else { return nil }
    return "\(ProductIdentity.display) (App build \(ProductIdentity.appBuild))"
  }

  /// Parses an explicit positive integer required-driver build from bundle
  /// metadata (`RewindDVRequiredDriverBuild`), rejecting malformed values.
  public static func validatedRequiredDriverBuild(from info: [String: Any]) -> UInt64? {
    guard let raw = info["RewindDVRequiredDriverBuild"] as? String,
      !raw.isEmpty,
      raw.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
      let value = UInt64(raw), value > 0, value <= UInt64(UInt32.max),
      String(value) == raw
    else { return nil }
    return value
  }

  /// Accept exact release references and the two complete labels produced by
  /// build_adhoc_candidate.py. A source token in arbitrary local text is ambiguous.
  public static func canonicalSourceReference(from metadata: String?) -> String {
    guard let raw = metadata, raw.utf8.count <= 192 else { return "unknown" }
    if isFullLowercaseHexSHA(raw) || isCanonicalReleaseTag(raw)
      || isCanonicalReleaseURL(raw) || isCanonicalCommitURL(raw) {
      return raw
    }
    let parts = raw.components(separatedBy: "; ")
    guard parts.count == 3, parts[1].hasPrefix("source ") else { return "unknown" }
    switch (parts[0], parts[2]) {
    case ("Public ad-hoc engineering alpha", "hardware installation unqualified"),
         ("Public offline-only ad-hoc engineering alpha", "no DriverKit activation or physical acquisition"):
      let revision = String(parts[1].dropFirst("source ".count))
      return isFullLowercaseHexSHA(revision) ? revision : "unknown"
    default:
      return "unknown"
    }
  }

  public static func sanitizedOSVersion(_ raw: String?) -> String {
    guard let raw, raw.utf8.count <= 64,
      raw.wholeMatch(of: #/Version [0-9]{1,3}(?:\.[0-9]{1,3}){1,2} \(Build [0-9]{1,3}[A-Z][0-9]{1,6}[a-z]?\)/#) != nil
    else { return "unknown" }
    return raw
  }

  public static func render(_ input: Input) -> String {
    let appVersion = sanitizedAppVersion(input.validatedAppVersion)
    let requiredText = input.requiredDriverBuild.flatMap { $0 > 0 ? "B\($0)" : nil } ?? "unknown"
    let checkScope = input.observedDriverAttachment == .unobserved
      ? "" : " (services visible at the last readiness check)"
    let driverBuild = "required: \(requiredText); observed attached: \(input.observedDriverAttachment.displayText)\(checkScope)"
    let reference = canonicalSourceReference(from: input.candidateRevisionMetadata)
    let sourceReference: String
    if reference == "unknown" {
      sourceReference = "unknown"
    } else if isFullLowercaseHexSHA(reference) || isCanonicalCommitURL(reference) {
      sourceReference = reference + " (bundle metadata, confirm public revision before sharing)"
    } else {
      let tag = "\(ProductIdentity.channel)-\(ProductIdentity.version)"
      sourceReference = reference == tag || reference.hasSuffix("/" + tag) ? reference : "unknown"
    }
    let environment = input.hardwareDisabled ? "synthetic/offline (hardware disabled)" : "unknown"
    let macOSVersion = sanitizedOSVersion(input.macOSVersion)
    // The preview may omit frames during backpressure or a terminal drain.
    let previewScope: String
    switch input.mediaFormat {
    case .dv(.some, _), .mixedDVAndHDV(.some, _), .mixedDVAndMPEGClaim(.some, _):
      previewScope = " (DV system based on previewed frames)"
    default:
      previewScope = ""
    }
    let formatText: String
    if input.priorInterruptedSegments > 0, input.mediaFormat != .unobserved {
      formatText = "\(input.mediaFormat.displayText); current continuation segment only (priorInterruptedSegments=\(input.priorInterruptedSegments))"
    } else {
      formatText = input.mediaFormat.displayText
    }
    let verificationText: String
    if input.priorInterruptedSegments > 0, input.verificationSummary != .unobserved {
      verificationText = "segmented continuation (priorInterruptedSegments=\(input.priorInterruptedSegments); final segment only, earlier segments and reset-gap loss excluded): \(input.verificationSummary.displayText)"
    } else {
      verificationText = input.verificationSummary.displayText
    }

    return """
    **Privacy:** Do not attach support ZIPs, logs, footage, personal paths, serial
    numbers/GUIDs or credentials here. This issue is public. Request a private
    transfer channel if detailed evidence is needed.

    - rewindDV app version (About rewindDV): \(appVersion)
    - Driver build (report separately from app version): \(driverBuild)
    - Canonical release tag/URL or full public source commit: \(sourceReference)
    - Physical hardware test or synthetic/offline test: \(environment)
    - Mac model / Apple Silicon generation: unknown
    - macOS version/build: \(macOSVersion)
    - Deck/camcorder manufacturer and model / output settings: unknown
    - FireWire adapter chain and controller topology (no unique device IDs): unknown
    - Recorded format (DV / DVCAM / Digital8 / HDV), system mode (NTSC/PAL), SP/LP where applicable: \(formatText)\(previewScope)
    - Destination filesystem: unknown
    - Actual test duration / whole-tape or bounded test: unknown
    - Steps performed: unknown
    - Expected / actual result: unknown
    - Success/failure stage (connection, playback, capture, stop/finalization, verification, export): unknown
    - Did physical STOP intervention become necessary? unknown
    - Sanitized loss/verification summary: \(verificationText)
    - Support ZIP retained locally? (Do not attach it.) unknown
    - Do you need a private transfer channel? unknown
    - [ ] I posted only a sanitized summary, with no private footage, raw logs, support archive, personal paths, serials/GUIDs or credentials.

    A result applies only to this tested configuration and duration; offline tests
    do not establish physical hardware qualification.
    """
  }

  private static func sanitizedAppVersion(_ raw: String?) -> String {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
      trimmed == "\(ProductIdentity.display) (App build \(ProductIdentity.appBuild))"
    else { return "unknown" }
    return trimmed
  }

  private static func isFullLowercaseHexSHA(_ text: String) -> Bool {
    text.utf8.count == 40
      && text.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
  }

  private static func isCanonicalReleaseTag(_ text: String) -> Bool {
    let versionPart: Substring
    if text.hasPrefix("alpha-") {
      versionPart = text.dropFirst("alpha-".count)
    } else if text.hasPrefix("beta-") {
      versionPart = text.dropFirst("beta-".count)
    } else {
      return false
    }
    let parts = versionPart.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return false }
    for part in parts {
      guard !part.isEmpty,
        part.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
        let value = UInt64(part), value <= 9_999,
        String(value) == part
      else { return false }
    }
    return true
  }

  private static func isCanonicalReleaseURL(_ text: String) -> Bool {
    let prefix = "https://github.com/rewinddv/rewindDV/releases/tag/"
    guard text.hasPrefix(prefix) else { return false }
    return isCanonicalReleaseTag(String(text.dropFirst(prefix.count)))
  }

  private static func isCanonicalCommitURL(_ text: String) -> Bool {
    let prefix = "https://github.com/rewinddv/rewindDV/commit/"
    guard text.hasPrefix(prefix) else { return false }
    return isFullLowercaseHexSHA(String(text.dropFirst(prefix.count)))
  }
}
