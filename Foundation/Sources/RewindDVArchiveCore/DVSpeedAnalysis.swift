// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation
import CryptoKit
import Darwin

/// No deck calls and no playback decoder. Only complete ordered original DV
/// frames enter the comparison. Coordinates always refer to the uncollapsed file.
public enum DVSpeedAnalysis {
  public enum Context: String, Codable, Sendable, CaseIterable {
    case unknown, dvSP, dvLP, dvcam, converted, hdv
    public var native: Bool { self == .dvSP || self == .dvLP || self == .dvcam }
  }
  public enum Choice: String, Codable, Sendable { case original, video, audio, whole }
  public struct Observation: Codable, Sendable, Equatable {
    public let first: Int
    public let end: Int
    public let elapsedNanoseconds: UInt64
    public let operand: UInt8
    public let reported: UInt8
    public let captureSHA256: String
    public init(first: Int, end: Int, elapsedNanoseconds: UInt64, operand: UInt8, reported: UInt8, captureSHA256: String) {
      self.first = first; self.end = end; self.elapsedNanoseconds = elapsedNanoseconds
      self.operand = operand; self.reported = reported; self.captureSHA256 = captureSHA256
    }
  }
  public struct Labels: Codable, Sendable, Equatable {
    public let outputs: Int, timecodes: Int, trackPositions: Int
    public let timecodeAdvance: Int?, trackAdvance: Int?
    public let recordedSpeedCodes: [UInt32]
    public let disagreements: Int
    public let timecodeRatio: Double?, trackRatio: Double?
    public let interpretation: String
  }
  public struct Measurement: Codable, Sendable, Equatable {
    public let sample: Observation
    public let deliveredFPS: Double
    public let referenceAdvance: Int?
    public let referenceRatio: Double?
    public let uncertainty: Double?
    public let matchedOutputs: Int
    public let repeatFraction: Double
    public let explanation: String
    public var labels: Labels?
    public var referenceSHA256: String?
    public var referenceRange: Range<Int>?
    public var referenceLabels: Labels?
  }
  public struct Mapping: Codable, Sendable, Equatable {
    public var first: Int
    public var end: Int
    public let receivedByteOffset: UInt64
    public var source: Int?
    public var sourceByteOffset: UInt64?
    public var basis: String
  }
  public struct Differences: Codable, Sendable, Equatable {
    public var compared = 0, whole = 0, videoDIF = 0, picture = 0, status = 0
    public var audioPayload = 0, aaux = 0, vaux = 0, subcode = 0, header = 0
    public var audioErrorWords = 0, audioUnassessed = 0
  }
  public struct Source: Codable, Equatable, Sendable {
    public let snapshot: DVReviewedRangeExporter.Snapshot
    public let statusHistogram: [Int]
    public let repeatedPictures: Int
    public let repeatedWholeFrames: Int
    public let packetEvidence: DVTapeEvidenceMapExporter.ArchiveReportProvenance?
    public let acquisitionDefects: Bool?
    public let knownDerivative: Bool
    public let audioErrors: Int
    public let unassessedAudioFrames: Int
    public var unassessedNativeFrames = 0
    public var repeatedAudioPayloads = 0
    public var repeatedAudioDIFs = 0
  }
  public struct Candidate: Codable, Sendable, Equatable {
    public let frame: Int
    public let donor: Int?
    public let donorEnd: Int?
    public let originalSHA256: String
    public let donorSHA256: String?
    public let choices: [Choice]
    public let reason: String
    public let wordComparison: AudioMatch?
    public let anchors: [Int]
    public var eligible: Bool { !choices.isEmpty }
  }
  public struct Report: Codable, Equatable, Sendable {
    public let schema: String
    public let reference: Source, received: Source
    public let context: Context
    public let target: Range<Int>?
    public let mappedTargetFrames: Int?
    public let mapAcquisition: DVTapeEvidenceMapExporter.AcquisitionReportClassification?
    public let timeline: [Mapping]
    public let equal: Differences
    public let candidates: [Candidate]
    public let measurement: Measurement?
    public let audioWindow: AudioMatch?
    public let policy: String
    public let refusal: String?
    public var reviewable: [Candidate] { candidates.filter(\.eligible) }
  }
  // Mark only newly created output, never an input. The filename and
  // directory marker remain visible if a filesystem drops extended attributes.
  static let derivativeAttribute = "net.rewinddigital.RewindDV.speed-derivative"
  static func isSpeedDerivative(_ url:URL,fd:Int32) -> Bool {
    let parent = url.deletingLastPathComponent()
    return url.lastPathComponent.lowercased().hasPrefix("speed-derivative.dv") ||
      FileManager.default.fileExists(atPath:parent.appendingPathComponent("speed-review.json").path) ||
      fgetxattr(fd,derivativeAttribute,nil,0,0,0) >= 0
  }
  static func error(_ text: String) -> DVIngestError { .invalidEvidence("variable-speed comparison: " + text) }
  static func hex(_ input: Data) -> String { DVMultiPass.hash(input) }
  static func json<T: Encodable>(_ value: T) throws -> Data { try DVMultiPass.encode(value) }
  typealias Digest = SHA256.Digest
  struct Run {
    let first: Int, offset: UInt64, picture: Digest
    var end: Int, divergent: Bool
  }

  final class Input {
    let url: URL
    let file: DVReviewedRangeExporter.RegularSource
    let snapshot: DVReviewedRangeExporter.Snapshot
    init(_ url: URL, verified: DVReviewedRangeExporter.Snapshot? = nil) throws {
      self.url = url
      snapshot = try verified ?? DVReviewedRangeExporter.inspect(source: url, preserveUnknownRegions: true)
      guard snapshot.frameCount <= 450_000 else { throw error("analysis index limit exceeded. Compare smaller original ranges.") }
      file = try .init(url)
    }
    deinit { file.close() }
    func frame(_ number: Int) throws -> Data {
      let id = try snapshot.frame(UInt64(number))
      guard lseek(file.fd, off_t(id.byteOffset), SEEK_SET) == off_t(id.byteOffset) else { throw error("source seek failed") }
      let data = try file.readExactly(id.byteCount)
      try DVRecordingEpoch.validateFrame(data, offset: id.byteOffset)
      return data
    }
    func verify() throws {
      try file.rewind()
      let digest = try file.hashToEOF()
      guard digest.sha256 == snapshot.sourceSHA256, digest.bytes == snapshot.sourceByteCount else { throw error("source changed") }
      try file.requireStableAndCurrentPath(url)
    }
  }

  /// Compact index, bounded independently of payload size. No retained DV frames.
  /// Keep every physical ordinal even when the compressed picture is held.
  struct Index {
    var runs = [Run]()
    var unique = [Digest:Int]()
    var suspect = [Int]()
    var histogram = [Int](repeating: 0, count: 16)
    var exactRepeats = 0
    var errors = 0, unassessed = 0
    mutating func scan(_ input: Input) throws -> Source {
      var previous: Data?
      var repeatedSound = 0, repeatedSoundDIF = 0
      var lastHistogram = [Int](repeating:0,count:16)
      var lastAudioErrors = 0, lastValid = false, lastFlagged = false, lastNative = false, unqualified = 0
      for i in 0..<Int(input.snapshot.frameCount) {
        try Task.checkCancellation()
        let data = try input.frame(i)
        let identical = previous == data
        let pictureHash:Digest
        if identical, let prior = runs.last {
          exactRepeats += 1
          repeatedSound += 1; repeatedSoundDIF += 1
          pictureHash = prior.picture
        } else {
          if let previous, previous.count == data.count {
            let equal = audioRepeat(previous,data)
            if equal.payload { repeatedSound += 1 }
            if equal.dif { repeatedSoundDIF += 1 }
          }
          lastHistogram = Array(repeating:0,count:16)
          let p = picture(data,histogram:&lastHistogram)
          let sound = AudioFrame(data)
          pictureHash = p.digest; lastFlagged = p.flagged
          lastValid = sound.valid; lastAudioErrors = sound.invalid
          lastNative = nativeSD(data)
        }
        for n in histogram.indices { histogram[n] += lastHistogram[n] }
        errors += lastAudioErrors
        if !lastValid { unassessed += 1 }
        if !lastNative { unqualified += 1 }
        if lastFlagged || lastAudioErrors > 0 {
          guard suspect.count < 50_000 else { throw error("too many suspect frames for bounded review") }
          suspect.append(i)
        }
        if let last = runs.last, last.picture == pictureHash {
          let n = runs.count - 1
          runs[n].end += 1
          if !identical { runs[n].divergent = true }
        } else {
          unique[pictureHash] = unique[pictureHash] == nil ? runs.count : -1
          runs.append(Run(first:i, offset:try input.snapshot.frame(UInt64(i)).byteOffset, picture:pictureHash,
            end:i+1, divergent:false))
        }
        previous = data
      }
      let parent = input.url.deletingLastPathComponent()
      let report = parent.appendingPathComponent("verification.json")
      let verified = input.url.lastPathComponent == "capture.dv" && FileManager.default.fileExists(atPath: report.path)
        ? try DVTapeEvidenceMapExporter.readVerification(report, snapshot:input.snapshot) : nil
      let derivative = isSpeedDerivative(input.url,fd:input.file.fd) || ["merge.json","provenance.json"].contains {
        FileManager.default.fileExists(atPath:parent.appendingPathComponent($0).path)
      } || ["merged.dv","reviewed-range.dv","speed-derivative.dv"].contains(input.url.lastPathComponent)
      return Source(snapshot:input.snapshot, statusHistogram:histogram,
        repeatedPictures:Int(input.snapshot.frameCount)-runs.count, repeatedWholeFrames:exactRepeats,
        packetEvidence:verified?.provenance, acquisitionDefects:verified.map { $0.verification.needsLossReview || $0.verification.legacyStoppedSnapshotUsed || !$0.verification.finalAcknowledgementConfirmed },
        knownDerivative:derivative, audioErrors:errors, unassessedAudioFrames:unassessed,unassessedNativeFrames:unqualified,
        repeatedAudioPayloads:repeatedSound,repeatedAudioDIFs:repeatedSoundDIF)
    }
  }

  // Adjacent delivery order, independent of picture runs. Payload here
  // includes padding. Count AAUX + headers separately from encoded bytes.
  static func audioRepeat(_ previous:Data,_ current:Data) -> (payload:Bool,dif:Bool) {
    guard previous.count == current.count, previous.count == 120000 || previous.count == 144000 else { return (false,false) }
    return previous.withUnsafeBytes { (x:UnsafeRawBufferPointer) in current.withUnsafeBytes { (y:UnsafeRawBufferPointer) in
      var same = true
      for sequence in stride(from:0,to:x.count,by:12000) {
        for block in 0..<9 {
          let at = sequence + (6+16*block)*80
          let a = x.baseAddress!+at, b = y.baseAddress!+at
          if memcmp(a+8,b+8,72) != 0 { return (false,false) }
          if same && memcmp(a,b,8) != 0 { same = false }
        }
      }
      return (true,same)
    }}
  }

  // Mirror the IEC application and SD geometry checks in DVFrameForensics
  // without retaining or rendering the full per-block inventory of each frame.
  static func nativeSD(_ data:Data) -> Bool {
    data.withUnsafeBytes { (p:UnsafeRawBufferPointer) -> Bool in
      guard p.count == 120000 || p.count == 144000 else { return false }
      var source = false
      let system:UInt8 = p.count == 144000 ? 32 : 0
      for offset in stride(from:0,to:p.count,by:12000) {
        for k in 4...7 where p[offset+k] & 7 != 0 { return false }
        guard p[offset+6] & 128 == 0 else { return false }
        for block in 0..<150 {
          let at = offset+block*80
          guard p[at+1] & 12 == 4 else { return false }
          if (3...5).contains(block) {
            for k in stride(from:at+3,through:at+73,by:5) where p[k] == 0x60 {
              guard p[k+3] & 63 == system else { return false }
              source = true
            }
          } else if p[at] >> 5 == 3 && p[at+3] == 0x50 && p[at+6] & 63 != system { return false }
        }
      }
      return source
    }
  }

  /// Ordered video DIF bytes 3...79, clearing only STA (upper nibble of
  /// byte 3). QNO stays in the comparison. No decoded-pixel substitution.
  static func picture(_ data: Data, histogram: inout [Int]) -> (digest: Digest, flagged: Bool) {
    var bytes = Data(count:data.count / 12000 * 135 * 77)
    var flagged = false
    data.withUnsafeBytes { (src:UnsafeRawBufferPointer) in
      bytes.withUnsafeMutableBytes { (dst:UnsafeMutableRawBufferPointer) in
        var j = 0
        for i in stride(from:0,to:src.count,by:80) where src[i] >> 5 == 4 {
          let sta = Int(src[i+3] >> 4)
          histogram[sta] += 1
          if sta != 0 { flagged = true }
          dst[j] = src[i+3] & 15
          memcpy(dst.baseAddress! + j + 1,src.baseAddress! + i + 4,76)
          j += 77
        }
      }
    }
    return (SHA256.hash(data:bytes),flagged)
  }

  static func countMatches(_ a: Data, _ b: Data, in total: inout Differences) {
    guard a.count == b.count else { return }
    if a == b {
      total.compared += 1; total.whole += 1; total.header += 1; total.subcode += 1
      total.vaux += 1; total.videoDIF += 1; total.aaux += 1; total.audioPayload += 1; total.status += 1
      return
    }
    var equal = [Bool](repeating:true,count:8)
    a.withUnsafeBytes { (x: UnsafeRawBufferPointer) in b.withUnsafeBytes { (y: UnsafeRawBufferPointer) in
      func same(_ start:Int,_ length:Int) -> Bool { memcmp(x.baseAddress!+start,y.baseAddress!+start,length) == 0 }
      for i in stride(from:0,to:x.count,by:80) {
        let section = Int(x[i] >> 5)
        if !same(i,80) { equal[section] = false }
        if section == 3 {
          if !same(i+3,5) { equal[5] = false }
          if !same(i+8,72) { equal[6] = false }
        }
        if section == 4, x[i+3] >> 4 != y[i+3] >> 4 { equal[7] = false }
      }
    }}
    total.compared += 1
    if equal[0] { total.header += 1 }
    if equal[1] { total.subcode += 1 }
    if equal[2] { total.vaux += 1 }
    if equal[4] { total.videoDIF += 1 }
    if equal[5] { total.aaux += 1 }
    if equal[6] { total.audioPayload += 1 }
    if equal[7] { total.status += 1 }
  }

  public static func compare(reference: URL, received: URL, context: Context = .unknown,
    observation: Observation? = nil, history: [Observation] = [], target: Range<Int>? = nil,
    mapAcquisition: DVTapeEvidenceMapExporter.AcquisitionReportClassification? = nil) throws -> Report {
    let base = try Input(reference), slow = try Input(received)
    var a = Index(), b = Index()
    let original = try a.scan(base), donor = try b.scan(slow)
    var refusal: String?
    if let target, target.isEmpty || target.lowerBound < 0 || target.upperBound > original.snapshot.frameCount {
      throw error("selected range is outside the reference")
    }
    if !original.snapshot.isComplete || !donor.snapshot.isComplete {
      refusal = "Unverified or truncated DIF regions. No resynchronization inferred."
    } else if original.snapshot.recordingEpochs.count != 1 || donor.snapshot.recordingEpochs.count != 1 ||
                original.snapshot.recordingEpochs.first?.system != donor.snapshot.recordingEpochs.first?.system {
      refusal = "Mixed or incompatible recording systems."
    } else if original.unassessedNativeFrames != 0 || donor.unassessedNativeFrames != 0 {
      refusal = "Unconfirmed IEC consumer DV source, SD geometry or recording system."
    } else if original.knownDerivative || donor.knownDerivative {
      refusal = "Known derivative. Independent acquisition cannot be assumed."
    } else if !context.native {
      refusal = "Native SP, readable LP or DVCAM playback must be confirmed independently. Conversion and HDV excluded."
    } else if mapAcquisition == .verificationReportObservesKnownDefects || mapAcquisition == .unknownUnacknowledgedOrLegacyReport {
      refusal = "Bound tape map reports acquisition defects or uncertain closure."
    } else if original.acquisitionDefects == true || donor.acquisitionDefects == true {
      refusal = "Acquisition defects or unconfirmed closure require independent review."
    }
    var locations = [Int:Int](), last = -1
    var timeline = [Mapping](), counts = Differences()
    var crossing = false
    for (j,r) in b.runs.enumerated() {
      try Task.checkCancellation()
      var mapping = Mapping(first:r.first,end:r.end,receivedByteOffset:r.offset,basis:"unmatched or ambiguous")
      if b.unique[r.picture] == j, let i = a.unique[r.picture], i >= 0, a.runs[i].end == a.runs[i].first+1 {
        let target = a.runs[i]
        if target.first <= last { crossing = true }
        locations[target.first] = j; last = target.first
        mapping.source = target.first; mapping.sourceByteOffset = target.offset
        mapping.basis = r.divergent ? "same picture with differing data" : "unique compressed picture only"
        let data = try base.frame(target.first)
        for n in r.first..<r.end {
          try Task.checkCancellation()
          countMatches(data,try slow.frame(n),in:&counts)
          counts.picture += 1
        }
      }
      timeline.append(mapping)
    }
    if crossing { refusal = "Crossing picture matches. Source order is ambiguous." }
    if locations.count < 4 { refusal = "Insufficient unique ordered picture anchors." }
    let repeatedBase = Set(a.runs.filter { $0.end > $0.first+1 || a.unique[$0.picture] == -1 }.map(\.first))
    var candidates = [Candidate](), audioWindow: AudioMatch?
    for i in a.suspect where target?.contains(i) != false {
      try Task.checkCancellation()
      let data = try base.frame(i), hash = hex(data)
      func reject(_ reason: String) -> Candidate {
        .init(frame:i,donor:nil,donorEnd:nil,originalSHA256:hash,donorSHA256:nil,choices:[],reason:reason,wordComparison:nil,anchors:[])
      }
      if let refusal { candidates.append(reject(refusal)); continue }
      guard !repeatedBase.contains(i), let j = locations[i-1], j >= 1, j+3 < b.runs.count,
        locations[i-2] == j-1, locations[i+1] == j+2, locations[i+2] == j+3 else {
        candidates.append(reject("Need two distinct, consecutive picture anchors on each side and one intervening run.")); continue
      }
      let k = j+1, run = b.runs[k]
      guard b.unique[run.picture] == k, !run.divergent,
        locations[i] == k || (locations[i] == nil && a.unique[run.picture] == nil) else {
        candidates.append(reject("Contradictory repeats, reused pictures or a possible concealed frame.")); continue
      }
      let c = try evaluate(i,k,base,slow,b.runs)
      candidates.append(c)
      if locations[i] == nil {
        timeline[k].basis = c.eligible ? "review only · bracketed by four pictures" : "unresolved · " + c.reason
        if c.eligible {
          timeline[k].source = i; timeline[k].sourceByteOffset = try base.snapshot.frame(UInt64(i)).byteOffset
          for n in run.first..<run.end { try Task.checkCancellation(); countMatches(data,try slow.frame(n),in:&counts) }
        }
      }
    }
    if !crossing, let i = locations.keys.sorted().first(where: { i in
      guard let j = locations[i] else { return false }
      return locations[i+1] == j+1 && locations[i+2] == j+2
    }), let j = locations[i] {
      audioWindow = try audioMatch(base:base, donor:slow, i:i, j:j, runs:b.runs)
    }
    counts.audioErrorWords = donor.audioErrors; counts.audioUnassessed = donor.unassessedAudioFrames
    let matching = history.filter { $0.captureSHA256 == donor.snapshot.sourceSHA256 }
    let bound = observation ?? (matching.count == 1 ? matching.first : nil)
    let measure = try bound.map { window in
      let labels = try timedLabels(window,input:slow,timeline:timeline)
      var result = try measurement(window,timeline:timeline,reference:original,received:donor,
        ordered:!crossing && refusal == nil,labels:labels)
      if let range = result.referenceRange {
        let interval = Observation(first:range.lowerBound,end:range.upperBound,elapsedNanoseconds:window.elapsedNanoseconds,
          operand:window.operand,reported:window.reported,captureSHA256:original.snapshot.sourceSHA256)
        let rows = range.map { Mapping(first:$0,end:$0+1,receivedByteOffset:0,source:$0,basis:"reference") }
        let evidence = try timedLabels(interval,input:base,timeline:rows)
        if evidence?.disagreements != 0 {
          result = try measurement(window,timeline:timeline,reference:original,received:donor,ordered:false,labels:labels)
        }
        result.referenceLabels = evidence
      }
      return result
    }
    try base.verify(); try slow.verify()
    return Report(schema:"rewinddv.speed-review.v1", reference:original, received:donor, context:context, target:target,
      mappedTargetFrames:target.map { range in timeline.reduce(0) { $0 + ($1.source.map(range.contains) == true ? 1 : 0) } },
      mapAcquisition:mapAcquisition,
      timeline:timeline,equal:counts,candidates:candidates,measurement:measure,audioWindow:audioWindow,
      policy:"Source ordinals are zero-based. Received ranges are half-open. Counts describe compared bytes. Missing packet evidence is unknown. Equal pictures can be freezes or concealment. Repeats do not establish independent reads. Operator context cannot prove tape identity. A reviewed candidate is never authenticated recovery.",
      refusal:refusal)
  }
}
