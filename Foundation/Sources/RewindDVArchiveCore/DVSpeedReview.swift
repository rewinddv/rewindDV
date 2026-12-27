// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation
import Darwin
import CryptoKit

extension DVSpeedAnalysis {
  /// Inspect only the timed interval. A gap breaks a label run. Do not
  /// extrapolate across edits or turn any recorded speed code into velocity.
  static func timedLabels(_ w:Observation,input:Input,timeline:[Mapping]) throws -> Labels? {
    guard w.first >= 0, w.first < w.end, w.end <= input.snapshot.frameCount,
      w.elapsedNanoseconds > 0, w.captureSHA256 == input.snapshot.sourceSHA256,
      w.end-w.first <= 1200, input.snapshot.recordingEpochs.count == 1,
      let epoch = input.snapshot.recordingEpochs.first else { return nil }
    var priorTC: Int?, priorDrop: Bool?, priorTrack: Int?, priorSource: Int?
    var tc = 0, tracks = 0, tcAdvance = 0, trackAdvance = 0, conflicts = 0
    var codes = Set<UInt32>()
    for row in timeline where row.end > w.first && row.first < w.end {
      for n in max(row.first,w.first)..<min(row.end,w.end) {
        try Task.checkCancellation()
        let inventory = try DVMetadataInventory.inspect(frame:input.frame(n),ordinal:UInt64(n),byteOffset:input.snapshot.frame(UInt64(n)).byteOffset)
        let semantics = DVPackSemanticReport.inspect(inventory)
        let point = DVFrameTimelineEvidence.inspect(inventory, report:semantics)
        let position = DVPositionEvidence.inspect(inventory)
        let stamps = semantics.packs.filter { $0.id.hasPrefix("subcode-frame:0x13:") }
        let time = !stamps.isEmpty && stamps.allSatisfy({ $0.id.hasSuffix(":associated") }) ? point.timecodeFrame : nil
        let track = position.classification == .consistent ? position.normalizedFrameTrackCandidates.first.map(Int.init) : nil
        for p in semantics.packs where p.typeHex == "0x51" {
          for f in p.fields where f.id == "SPD" { codes.insert(f.rawValue) }
        }
        var steps = Set<Int>()
        if let time {
          tc += 1
          if let priorTC {
            let delta = time-priorTC
            if priorDrop != point.dropFrame || !(0...1).contains(delta) { conflicts += 1 }
            else { steps.insert(delta); tcAdvance += delta }
          }
        }
        if let track {
          tracks += 1
          if let priorTrack {
            let delta = track-priorTrack, unit = Int(position.expectedTracksPerFrame)
            if delta == 0 { steps.insert(0) }
            else if delta == unit { steps.insert(1); trackAdvance += 1 }
            else { conflicts += 1 }
          }
        }
        if position.classification == .conflicting || (!stamps.isEmpty && time == nil) { conflicts += 1 }
        if let src = row.source, let previous = priorSource { steps.insert(src-previous) }
        if steps.count > 1 { conflicts += 1 }
        priorTC = time; priorDrop = point.dropFrame; priorTrack = track; priorSource = row.source
      }
    }
    let count = w.end-w.first
    let span = Double(w.elapsedNanoseconds)/1e9 * Double(epoch.cadenceNumerator)/Double(epoch.cadenceDenominator)
    let fullTC = tc == count && conflicts == 0, fullTracks = tracks == count && conflicts == 0
    return Labels(outputs:count,timecodes:tc,trackPositions:tracks,
      timecodeAdvance:fullTC ? tcAdvance : nil,trackAdvance:fullTracks ? trackAdvance : nil,
      recordedSpeedCodes:codes.sorted(),disagreements:conflicts,
      timecodeRatio:fullTC && count > 1 ? Double(tcAdvance)/span : nil,
      trackRatio:fullTracks && count > 1 ? Double(trackAdvance)/span : nil,
      interpretation:"Recorded label progression only. Existing drop-frame interpretation is inferred. AAUX codes describe recorded metadata, never mechanical speed.")
  }

  static func measurement(_ window:Observation, timeline:[Mapping], reference:Source,
    received:Source, ordered:Bool, labels:Labels? = nil) throws -> Measurement {
    guard window.captureSHA256 == received.snapshot.sourceSHA256,
      (0x31...0x37).contains(window.operand), (0x31...0x37).contains(window.reported),
      window.first >= 0, window.first < window.end, window.end <= received.snapshot.frameCount,
      window.elapsedNanoseconds > 0 else { throw error("invalid or unbound observation window") }
    let length = window.end-window.first, seconds = Double(window.elapsedNanoseconds)/1e9
    let rows = timeline.filter { $0.end > window.first && $0.first < window.end }
    let matched = rows.filter { $0.source != nil &&
      ($0.basis == "unique compressed picture only" || $0.basis == "same picture with differing data") }
    let coverage = matched.reduce(0) { $0 + min(window.end,$1.end)-max(window.first,$1.first) }
    let repeatFraction = Double(length-rows.count)/Double(length)
    func result(_ reason:String, _ advance:Int? = nil, _ ratio:Double? = nil, _ uncertainty:Double? = nil) -> Measurement {
      .init(sample:window,deliveredFPS:Double(length)/seconds,referenceAdvance:advance,referenceRatio:ratio,
        uncertainty:uncertainty,matchedOutputs:coverage,repeatFraction:repeatFraction,explanation:reason,labels:labels,referenceSHA256:reference.snapshot.sourceSHA256,
        referenceRange:advance.flatMap { count in matched.first?.source.map { $0..<($0+count) } })
    }
    guard reference.snapshot.sourceSHA256 != received.snapshot.sourceSHA256 else {
      return result("Identical inputs cannot establish independent timing")
    }
    if let labels, labels.disagreements != 0 { return result("Recorded labels contradict each other or matched picture movement") }
    guard ordered, seconds >= 3, reference.unassessedNativeFrames == 0, received.unassessedNativeFrames == 0, !reference.knownDerivative, !received.knownDerivative,
      matched.count >= 8, coverage == length,
      reference.snapshot.isComplete, received.snapshot.isComplete,
      reference.snapshot.recordingEpochs.count == 1, received.snapshot.recordingEpochs.count == 1,
      let epoch = reference.snapshot.recordingEpochs.first, epoch.system == received.snapshot.recordingEpochs.first?.system,
      received.acquisitionDefects != true, reference.acquisitionDefects != true,
      let first = matched.first?.source, let last = matched.last?.source,
      last-first+1 == matched.count else { return result("Insufficient continuous, unique, timed picture coverage") }
    let rate = Double(epoch.cadenceNumerator)/Double(epoch.cadenceDenominator)
    let span = rate*seconds
    // Best possible endpoint resolution with partially observed outer runs.
    let ratio = Double(last-first+1)/span
    for (i,row) in matched.enumerated() {
      let predicted = Double(max(0,row.first-window.first))*Double(matched.count)/Double(length)
      if abs(Double(i)-predicted) > 2 { return result("Changing cadence, stall or disagreement across the window") }
    }
    let note = window.operand != window.reported
      ? String(format:"Requested 0x%02X, reported 0x%02X. Possible alias. ",window.operand,window.reported) : ""
    return result(note + "Reference progression per elapsed second. Endpoint resolution excludes unknown host batching and mechanical error.",
      last-first+1,ratio,2/span)
  }

  static func evaluate(_ i:Int, _ j:Int, _ base:Input, _ slow:Input, _ runs:[Run]) throws -> Candidate {
    let r = runs[j], a = try base.frame(i), b = try slow.frame(r.first)
    let sound = try audioMatch(base:base,donor:slow,i:i-2,j:j-2,runs:runs,count:5)
    func candidate(_ reason:String, _ choices:[Choice] = []) -> Candidate {
      .init(frame:i,donor:r.first,donorEnd:r.end,originalSHA256:hex(a),donorSHA256:hex(b),
        choices:choices,reason:reason,wordComparison:sound,anchors:[i-2,i-1,i+1,i+2])
    }
    let x = try DVFrameForensics.inspect(frame:a,ordinal:0,offset:0)
    let y = try DVFrameForensics.inspect(frame:b,ordinal:0,offset:0)
    func qualified(_ f:DVFrameForensics) -> Bool {
      f.semantics.format == "IEC 61834 consumer DV" && f.videoLayout != nil &&
        f.summary.invalidMetadataValues == 0 && f.summary.conflictingMetadataValues == 0 &&
        f.position.classification != .conflicting &&
        f.semantics.packs.filter { $0.id.hasPrefix("subcode-frame:0x13:") }.allSatisfy { $0.id.hasSuffix(":associated") }
    }
    guard qualified(x), qualified(y), x.videoLayout == y.videoLayout, a.count == b.count else {
      return candidate("Unassessed, incompatible or conflicting DV metadata or picture layout")
    }
    let ax = AudioFrame(a), ay = AudioFrame(b)
    guard ax.valid else { return candidate("Base sound layout is unassessed") }
    var previous: DVFrameTimelineEvidence.Point?, atn = DVPositionContinuity()
    var neighbors = [Data]()
    var audioAnchors = true
    for k in -2...2 {
      let f = try base.frame(i+k), g = try slow.frame(runs[j+k].first)
      let inventory = try DVMetadataInventory.inspect(frame:f,ordinal:UInt64(i+k),byteOffset:0)
      let original = DVFrameForensics.inspectValidated(frame:f,inventory:inventory)
      let alternate = try DVFrameForensics.inspect(frame:g,ordinal:UInt64(j+k),offset:0)
      let tc = DVFrameTimelineEvidence.inspect(inventory,report:original.semantics)
      let position = atn.observe(original.position)
      guard qualified(original), qualified(alternate),
        tc.timecodeFrame != nil, DVFrameTimelineEvidence.changes(from:previous,to:tc).isEmpty,
        position.deltaTracks == nil || position.event == "expected_forward_increment",
        AudioFrame(f).format == ax.format, !runs[j+k].divergent else {
        return candidate("Missing, inconsistent or discontinuous timecode, format, track or repeat evidence")
      }
      previous = tc
      for block in original.blocks {
        let at = block.id*80, bytes = block.section == 4 ? 3 : block.section == 3 ? 8 : 80
        if f[at..<at+bytes] != g[at..<at+bytes] { return candidate("Metadata, DIF IDs or audio framing differ") }
      }
      if k != 0 {
        guard original.summary.videoStatusBySequence.allSatisfy({ $0 == 0 }),
          alternate.summary.videoStatusBySequence.allSatisfy({ $0 == 0 }),
          original.audioErrors.isEmpty else { return candidate("Unclean anchor neighborhood") }
        neighbors.append(f)
        if f != g { audioAnchors = false }
      }
    }
    let flagged = Set(x.blocks.filter { ($0.videoSTA ?? 0) != 0 }.map { $0.sequence*27+$0.number/5 })
    guard y.summary.videoStatusBySequence.allSatisfy({ $0 == 0 }) else { return candidate("Donor retains flagged video") }
    var groups = [Int:[Int]]()
    for block in x.blocks where block.section == 4 {
      let key = block.sequence*27+block.number/5, offset = block.id*80
      if flagged.contains(key) { groups[key,default:[]].append(offset) }
      if (block.videoSTA ?? 0) == 0 {
        if a[offset..<offset+80] != b[offset..<offset+80] { return candidate("Healthy compressed video changed") }
      } else {
        func samePayload(_ other:Data) -> Bool {
          b[offset+3] & 15 == other[offset+3] & 15 && b[offset+4..<offset+80] == other[offset+4..<offset+80]
        }
        if samePayload(a) || neighbors.contains(where:samePayload) {
          return candidate("Flag-only change or possible copied neighboring DIF")
        }
      }
    }
    guard groups.count <= (a.count / 12000) * 3 else {
      return candidate("Too little independent healthy picture evidence")
    }
    for indices in groups.values {
      func matches(_ other:Data) -> Bool {
        indices.allSatisfy { t in
          b[t+3] & 15 == other[t+3] & 15 && b[t+4..<t+80] == other[t+4..<t+80]
        }
      }
      guard indices.count == 5, !matches(a), !neighbors.contains(where:matches) else {
        return candidate("Flag-only improvement or plausible neighboring segment concealment")
      }
    }
    if !flagged.isEmpty, ax.invalid == 0, x.audioErrors.isEmpty {
      var choices: [Choice] = [.video]
      if sound?.exact == true, audioAnchors, ax.canSubstitute, ay.canSubstitute,
        try compose(a,b,.video) == b { choices.append(.whole) }
      return candidate("Bracketed video candidate. Retain base audio and metadata. Concealment cannot be excluded.",choices)
    }
    if flagged.isEmpty, audioAnchors, ax.canSubstitute, ay.canSubstitute, ay.valid, ay.invalid == 0,
      ax.invalid > 0, x.audioErrors.count == ax.invalid, y.audioErrors.isEmpty,
      let sound, sound.phase == 0, sound.heldOutMismatches == 0, sound.mismatchesByChannel.reduce(0,+) == ax.invalid {
      // Require independently distinctive words immediately around each
      // isolated sentinel, crossing frame boundaries where necessary.
      let center = AudioFrame(a,extract:true), replacement = AudioFrame(b,extract:true)
      let before = AudioFrame(neighbors[1],extract:true), after = AudioFrame(neighbors[2],extract:true)
      guard center.words.count == replacement.words.count, center.words.count == before.words.count,
        center.words.count == after.words.count else { return candidate("Missing channel anchors") }
      for ch in center.words.indices {
        let current = center.words[ch], other = replacement.words[ch]
        let changed = current.indices.filter { current[$0] != other[$0] }
        if changed.isEmpty { continue }
        guard changed.count == 1, let k = changed.first, other[k] != 0,
          before.words[ch].count >= 32, after.words[ch].count >= 32 else {
          return candidate("Sound damage is not isolated or donor may be muted")
        }
        let segment = Array(before.words[ch].suffix(32)) + current + Array(after.words[ch].prefix(32))
        guard !interpolated(segment[k+31],other[k],segment[k+33],nonlinear:center.words.count == 4),
          Set(segment[k..<k+32]).count >= 8, Set(segment[k+33..<k+65]).count >= 8,
          other[k] != segment[k+31], other[k] != segment[k+33] else {
          return candidate("Ambiguous sound around the damaged word")
        }
      }
      var masks = [Int:UInt8]()
      for point in x.audioErrors {
        for (at,mask) in zip(point.byteOffsets,point.bitMasks) { masks[Int(at),default:0] |= mask }
      }
      for at in a.indices where (a[at]^b[at]) & ~(masks[at] ?? 0) != 0 {
        return candidate("Donor changes sound outside exact encoded error words")
      }
      return candidate("Audio-only candidate. Encoded changes confined to original sentinel positions. No resampling.",[.audio,.whole])
    }
    return candidate("No isolated reversible improvement with sufficiently aligned sound and picture")
  }

  static func compose(_ a:Data, _ b:Data, _ choice:Choice) throws -> Data {
    guard a.count == b.count else { throw error("incompatible DV systems") }
    if choice == .whole { return b }
    if choice == .original { return a }
    var out = a
    for at in stride(from:0,to:a.count,by:80) {
      if choice == .video && a[at] >> 5 == 4 || choice == .audio && a[at] >> 5 == 3 {
        out.replaceSubrange(at..<at+80,with:b[at..<at+80])
      }
    }
    return out
  }

  struct Provenance: Codable {
    let frame: Int
    let referenceOffset: UInt64
    let choice: Choice
    let donorOffset: UInt64?
    let outputSHA256: String
    let changedByteCount: Int
  }
  public struct Receipt: Codable, Sendable {
    public let schema: String
    public let reportSHA256: String
    public let provenanceSHA256: String?
    public let derivativeSHA256: String?
    public let selectedFrames: Int
    public let validation: String
  }

  /// A new directory with a commit marker written last. Re-derive all
  /// choices from pinned files. A caller's restored report is never authority.
  public static func publish(_ report:Report, reference:URL, received:URL, destination:URL,
    decisions:[Int:Choice]?) throws -> Receipt {
    let fresh = try compare(reference:reference,received:received,context:report.context,observation:report.measurement?.sample,
      target:report.target,mapAcquisition:report.mapAcquisition)
    guard report == fresh else { throw error("fresh evidence differs from review") }
    let candidates = Dictionary(uniqueKeysWithValues:fresh.reviewable.map { ($0.frame,$0) })
    if let decisions {
      guard fresh.refusal == nil, !candidates.isEmpty, Set(decisions.keys) == Set(candidates.keys),
        decisions.allSatisfy({ $0.value == .original || candidates[$0.key]?.choices.contains($0.value) == true }),
        decisions.values.contains(where:{ $0 != .original }) else { throw error("complete explicit review with an eligible selection required") }
    }
    let a = try Input(reference,verified:fresh.reference.snapshot), b = try Input(received,verified:fresh.received.snapshot)
    try a.verify(); try b.verify()
    let dir = try DVTapeEvidenceMapExporter.EvidenceDirectory.create(destination)
    defer { dir.close() }
    try dir.writeExclusive(named:"intent.json",data:try json(["state":"incomplete_until_speed-review.json"]),synchronize:true)
    let comparison = try json(fresh)
    try dir.writeExclusive(named:"comparison.json",data:comparison,synchronize:true)
    let reportDigest = hex(comparison)
    var outputHash: String?, provenanceHash: String?, changed = 0
    if let decisions {
      let name = "speed-derivative.dv", log = "selection.ndjson"
      let output = try dir.makeExclusiveWriter(named:name+".partial")
      let ledger = try dir.makeExclusiveWriter(named:log+".partial")
      defer { try? output.close(); try? ledger.close() }
      var video = SHA256(), logHash = SHA256(), ledgerBytes: UInt64 = 0
      for i in 0..<Int(a.snapshot.frameCount) {
        try Task.checkCancellation()
        let raw = try a.frame(i), choice = decisions[i] ?? .original
        var bytes = raw, donorOffset: UInt64?
        if choice != .original {
          guard let c = candidates[i], let j = c.donor, hex(raw) == c.originalSHA256 else { throw error("unproven selection") }
          let donor = try b.frame(j)
          guard hex(donor) == c.donorSHA256 else { throw error("donor changed") }
          bytes = try compose(raw,donor,choice)
          donorOffset = try b.snapshot.frame(UInt64(j)).byteOffset
          changed += 1
        }
        let row = Provenance(frame:i,referenceOffset:try a.snapshot.frame(UInt64(i)).byteOffset,choice:choice,
          donorOffset:donorOffset,outputSHA256:hex(bytes),changedByteCount:choice == .original ? 0 : zip(raw,bytes).filter(!=).count)
        let line = try json(row) + Data([10])
        video.update(data:bytes); logHash.update(data:line); ledgerBytes += UInt64(line.count)
        try output.write(contentsOf:bytes); try ledger.write(contentsOf:line)
      }
      // Best effort on filesystems without xattrs. The portable sidecar
      // and distinctive filename do not depend on filesystem metadata.
      var tag:UInt8 = 1
      _ = fsetxattr(output.fileDescriptor,derivativeAttribute,&tag,1,0,0)
      try output.synchronize(); try ledger.synchronize(); try output.close(); try ledger.close()
      try dir.requireCurrentDestinationPath()
      let check = try DVReviewedRangeExporter.RegularSource(destination.appendingPathComponent(name+".partial"))
      defer { check.close() }
      let lines = try DVReviewedRangeExporter.RegularSource(destination.appendingPathComponent(log+".partial"))
      defer { lines.close() }
      for i in 0..<Int(a.snapshot.frameCount) {
        try Task.checkCancellation()
        let raw = try a.frame(i), actual = try check.readExactly(raw.count)
        try DVRecordingEpoch.validateFrame(actual,offset:try a.snapshot.frame(UInt64(i)).byteOffset)
        let choice = decisions[i] ?? .original
        let sourceOffset = try a.snapshot.frame(UInt64(i)).byteOffset
        let donorOffset = try candidates[i]?.donor.flatMap { n in
          choice == .original ? nil : try b.snapshot.frame(UInt64(n)).byteOffset
        }
        var differences = 0
        if choice != .original { for t in raw.indices where raw[t] != actual[t] { differences += 1 } }
        let expectedLine = try json(Provenance(frame:i,referenceOffset:sourceOffset,choice:choice,
          donorOffset:donorOffset,outputSHA256:hex(actual),changedByteCount:differences)) + Data([10])
        guard try lines.readExactly(expectedLine.count) == expectedLine else { throw error("selection reread failed") }
        if choice == .original { guard actual == raw else { throw error("unselected frame changed") }; continue }
        guard let j = candidates[i]?.donor else { throw error("missing selection") }
        let other = try b.frame(j)
        for at in stride(from:0,to:actual.count,by:80) {
          let section = raw[at] >> 5
          let selected = choice == .whole || (choice == .video && section == 4) || (choice == .audio && section == 3)
          let expected = selected ? other : raw
          guard actual[at..<at+80] == expected[at..<at+80] else { throw error("independent DIF reread failed") }
        }
        let sound = AudioFrame(actual)
        guard sound.valid, sound.invalid == 0 else { throw error("output audio validation failed") }
      }
      guard try check.isAtEOF(), try lines.isAtEOF() else { throw error("unexpected output tail") }
      try a.verify(); try b.verify()
      outputHash = video.finalize().map { String(format:"%02x",$0) }.joined()
      provenanceHash = logHash.finalize().map { String(format:"%02x",$0) }.joined()
      try DVPortablePublication.promoteExclusive(directoryFD:dir.fd,from:name+".partial",to:name,expectedBytes:a.snapshot.sourceByteCount,expectedSHA256:outputHash!,cancellable:true)
      try dir.promoteExclusive(from:log+".partial",to:log,expectedBytes:ledgerBytes,expectedSHA256:provenanceHash!)
    }
    try a.verify(); try b.verify()
    guard try dir.hashRegularFile(named:"comparison.json").sha256 == reportDigest else { throw error("comparison reread failed") }
    let receipt = Receipt(schema:fresh.schema,reportSHA256:reportDigest,provenanceSHA256:provenanceHash,
      derivativeSHA256:outputHash,selectedFrames:changed,
      validation:decisions == nil ? "Comparison only" : "Ordered DV and per-section reread against original bytes. Base frame count, labels, audio counts and duration retained. Reviewed derivative only. Authenticity unknown.")
    let bytes = try json(receipt)
    try dir.writeExclusive(named:"speed-review.json.partial",data:bytes,synchronize:true)
    try Task.checkCancellation(); try dir.requireCurrentDestinationPath(); try dir.synchronize()
    try dir.promoteExclusive(from:"speed-review.json.partial",to:"speed-review.json",expectedBytes:UInt64(bytes.count),expectedSHA256:hex(bytes))
    do { try dir.synchronize() } catch {
      dir.withdrawCompletionMarkerBestEffort(from:"speed-review.json",to:"speed-review.json.partial"); throw error
    }
    return receipt
  }
}
