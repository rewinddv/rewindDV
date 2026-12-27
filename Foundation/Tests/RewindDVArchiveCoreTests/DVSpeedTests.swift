import Foundation
import Testing
@testable import RewindDVArchiveCore

private typealias Speed = DVSpeedAnalysis

private func original(_ i:Int, pal:Bool=false, nonlinear:Bool=false) -> Data {
  var f = semanticFrame(pal:pal,
    audio:[0x50,0x40 | (nonlinear ? (pal ? 16 : 15) : (pal ? 24 : 20)),nonlinear ? 0x20 : 0,
      pal ? 0xa0 : 0x80,nonlinear ? 0xd1 : 0xc0],audioControl:[0x51,0x00,0xcf,0x80,0xff],
    video:[0x60,0xff,0xff,pal ? 0xe0 : 0xc0,0xff])
  f.replaceSubrange(83..<86,with:[0x80,0,0xff])
  f.replaceSubrange(86..<91,with:[0x13,UInt8(i),0,0,0])
  for k in [7,16,45] { f[k*80+20] = UInt8(i+1) }
  for j in stride(from:0,to:f.count,by:80) where f[j] >> 5 == 3 {
    for k in 8..<80 { f[j+k] = UInt8(1+(i*7+j/80+k)%109) }
  }
  return f
}
private func files(_ a:[Data],_ b:[Data],body:(URL,URL,URL)throws->Void) throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
  defer { try? FileManager.default.removeItem(at:root) }
  let base = root.appendingPathComponent("base.dv"), slow = root.appendingPathComponent("slow.dv")
  let x = a.reduce(into:Data()) { $0.append($1) }, y = b.reduce(into:Data()) { $0.append($1) }
  try x.write(to:base,options:.withoutOverwriting); try y.write(to:slow,options:.withoutOverwriting)
  try body(base,slow,root.appendingPathComponent("export"))
  #expect(try Data(contentsOf:base) == x)
  #expect(try Data(contentsOf:slow) == y)
}

@Test(arguments:[true,false]) func speedVideoOnlyWithIndependentSound(pal:Bool) throws {
  let originalFrames = (0..<9).map { original($0,pal:pal,nonlinear:pal) }
  var a = originalFrames, b = originalFrames
  a[4][563] = 0xa0; a[4][580] = 200
  for i in b.indices { b[i][488] ^= 31 }
  let entered = b.enumerated().flatMap { Array(repeating:$0.element,count:2+$0.offset%3) }
  try files(a,entered) { x,y,d in
    let report = try Speed.compare(reference:x,received:y,context:.dvSP)
    #expect(report.received.repeatedPictures == entered.count-9)
    #expect(report.received.repeatedAudioDIFs == entered.count-9)
    #expect(report.received.repeatedAudioPayloads == entered.count-9)
    #expect(report.reviewable.map(\.frame) == [4],"\(report.candidates.map(\.reason))")
    #expect(report.reviewable.first?.choices == [.video])
    #expect(throws:Error.self) { try Speed.publish(report,reference:x,received:y,destination:d,decisions:[:]) }
    let receipt = try Speed.publish(report,reference:x,received:y,destination:d,decisions:[4:.video])
    #expect(receipt.selectedFrames == 1)
    #expect(try Data(contentsOf:d.appendingPathComponent("speed-derivative.dv")) == originalFrames.reduce(into:Data()){ $0.append($1) })
    #expect(throws:Error.self) { try Speed.publish(report,reference:x,received:y,destination:d,decisions:[4:.video]) }
  }
}

@Test func speedRejectsFalseImprovementsAndMutation() throws {
  let truth = (0..<9).map { original($0) }
  var a = truth
  a[4][563] = 0x10; a[4][580] = 199
  for k in 0...9 {
    var b = truth
    switch k {
    case 0: b[4][580] = 199 // only cleared STA
    case 1: b[4][580] = b[3][580] // concealed group
    case 2: b[4][16*80+20] ^= 44
    case 3: b.insert(b[1],at:5)
    case 4: b.remove(at:4)
    case 5: b[4][87] = 0x12
    case 6: b.insert(b[4],at:5); b[5][488] ^= 1
    case 7: b[4][580] = 199; b[4][660] ^= 1
    case 8: b[4][580] = b[3][580]; b[4][660] ^= 1
    default: b[8].removeLast()
    }
    try files(a,b) { x,y,_ in
      let report = try Speed.compare(reference:x,received:y,context:.dvSP)
      #expect(report.reviewable.isEmpty,"case \(k)")
    }
  }
  try files(a,truth) { x,y,d in
    let r = try Speed.compare(reference:x,received:y)
    #expect(r.reviewable.isEmpty)
    let outside = try Speed.compare(reference:x,received:y,context:.dvLP,target:1..<4)
    #expect(outside.reviewable.isEmpty)
    let lost = try Speed.compare(reference:x,received:y,context:.dvLP,mapAcquisition:.verificationReportObservesKnownDefects)
    #expect(lost.reviewable.isEmpty)
    let good = try Speed.compare(reference:x,received:y,context:.dvLP,target:4..<5)
    try Data([1]).write(to:y)
    #expect(throws:Error.self) { try Speed.publish(good,reference:x,received:y,destination:d,decisions:[4:.video]) }
    try truth.reduce(into:Data()){ $0.append($1) }.write(to:y)
  }
}

@Test(arguments:[true,false]) func speedEncodedAudioAcrossChannels(nonlinear:Bool) throws {
  let b = (0..<9).map { original($0,nonlinear:nonlinear) }
  var a = b
  for half in 0...1 {
    let at = half*60000+488
    a[4][at] = 0x80
    a[4][at+1] = nonlinear ? 0x80 : 0
    if nonlinear { a[4][at+2] = 0 }
  }
  let words = Speed.AudioFrame(a[4],extract:true)
  #expect(words.words.count == (nonlinear ? 4 : 2))
  #expect(words.invalid == words.words.count)
  try files(a,b) { x,y,d in
    let r = try Speed.compare(reference:x,received:y,context:.dvSP)
    #expect(r.reviewable.first?.choices.contains(.audio) == true,"\(r.candidates)")
    _ = try Speed.publish(r,reference:x,received:y,destination:d,decisions:[4:.audio])
    #expect(try Data(contentsOf:d.appendingPathComponent("speed-derivative.dv")) == b.reduce(into:Data()){ $0.append($1) })
  }
}

@Test func speedPhaseRequiresDistinctiveHeldOutWindows() {
  let a = (0..<4).map { c in (0..<480).map { UInt16($0+c*1024) } }
  #expect(Speed.phases(a,a).exact)
  let shifted = a.map { [0] + $0.dropLast() }
  let phase = Speed.phases(a,shifted)
  #expect(!phase.exact && phase.phase == 1)
  let silence = [[UInt16]](repeating:Array(repeating:0,count:480),count:2)
  #expect(!Speed.phases(silence,silence).exact)
  var bad = a; bad[3][400] += 1
  #expect(Speed.phases(a,bad).heldOutMismatches == 1)
  let repeated = a.map { $0.flatMap { [$0,$0] } }
  #expect(!Speed.phases(a,repeated).exact)
}

@Test(arguments:[true,false]) func speedTimingMatrixAndDisagreement(pal:Bool) throws {
  let size = pal ? 144000 : 120000, count = pal ? 750 : 900
  let seconds = pal ? UInt64(30_000_000_000) : 30_030_000_000
  func source(_ hash:String) -> Speed.Source {
    .init(snapshot:.init(schemaVersion:1,sourceSHA256:String(repeating:hash,count:64),frameCount:UInt64(count),
      frameByteCount:size,sourceByteCount:UInt64(size*count),videoSystem:pal ? .pal625_50 : .ntsc525_60),
      statusHistogram:Array(repeating:0,count:16),repeatedPictures:0,repeatedWholeFrames:0,
      packetEvidence:nil,acquisitionDefects:nil,knownDerivative:false,audioErrors:0,unassessedAudioFrames:0)
  }
  let a = source("a"), b = source("b")
  for (p,q) in [(1,1),(1,2),(1,3),(3,10),(1,5),(1,10)] {
    var timeline = [Speed.Mapping]()
    for n in 0..<count {
      let frame = n*p/q
      if timeline.last?.source == frame { timeline[timeline.count-1].end += 1 }
      else { timeline.append(.init(first:n,end:n+1,receivedByteOffset:UInt64(n*size),source:frame,
        sourceByteOffset:UInt64(frame*size),basis:"unique compressed picture only")) }
    }
    let w = Speed.Observation(first:0,end:count,elapsedNanoseconds:seconds,operand:53,reported:49,
      captureSHA256:b.snapshot.sourceSHA256)
    func measure(_ reference:Speed.Source,_ rows:[Speed.Mapping]) throws -> Speed.Measurement {
      try Speed.measurement(w,timeline:rows,reference:reference,received:b,ordered:true)
    }
    let m = try measure(a,timeline)
    let ratio = try #require(m.referenceRatio)
    #expect(abs(ratio-Double(p)/Double(q)) < 0.000_001)
    #expect(try measure(b,timeline).referenceRatio == nil)
    var gap = timeline; gap.remove(at:3)
    #expect(try measure(a,gap).referenceRatio == nil)
    let alias = Speed.Observation(first:0,end:count,elapsedNanoseconds:seconds,operand:50,reported:51,
      captureSHA256:b.snapshot.sourceSHA256)
    let other = try Speed.measurement(alias,timeline:timeline,reference:a,received:b,ordered:true)
    #expect(other.referenceRatio == ratio && other.explanation.contains("alias"))
    let bad = Speed.Observation(first:0,end:count,elapsedNanoseconds:seconds,operand:53,reported:117,
      captureSHA256:b.snapshot.sourceSHA256)
    #expect(throws:Error.self) { try Speed.measurement(bad,timeline:timeline,reference:a,received:b,ordered:true) }
    if q == 3 {
      for i in 1..<timeline.count {
        timeline[i].first += i%2; timeline[i-1].end = timeline[i].first
      }
      #expect(try measure(a,timeline).referenceRatio != nil)
    }
  }
}

@Test func speedWordRefusalsAndRate() throws {
  var b = (0..<9).map { original($0) }
  for n in b.indices {
    for s in 0..<10 {
      b[n][s*12000+484] = 0x40 | 18
      b[n][s*12000+487] = 0xc8 // 44.1 kHz
    }
  }
  let clean = Speed.AudioFrame(b[4],extract:true)
  #expect(clean.valid && clean.words.map(\.count) == [1470,1470])
  var a = b
  for word in 0..<32 {
    let t = 488 + word*2
    a[4][t] = 128; a[4][t+1] = 0
    b[4][t] = 0; b[4][t+1] = 0
  }
  try files(a,b) { x,y,_ in
    let report = try Speed.compare(reference:x,received:y,context:.dvSP)
    #expect(report.reviewable.isEmpty)
  }
  var mixed = b; mixed[5] = original(5,pal:true)
  try files(a,mixed) { x,y,_ in
    let mixedReport = try Speed.compare(reference:x,received:y,context:.dvSP)
    #expect(mixedReport.refusal != nil)
  }
}

@Test func speedLabelsAndTimingAreBoundToCapturedBytes() throws {
  let base = (0..<9).map { original($0) }
  var captured = base.flatMap { [$0,$0] }
  for broken in [false,true] {
    if broken { captured[8][87] = 0 }
    try files(base,captured) { x,y,_ in
      let hash = try DVReviewedRangeExporter.inspect(source:y).sourceSHA256
      let w = Speed.Observation(first:0,end:18,elapsedNanoseconds:3_000_000_000,operand:50,reported:50,captureSHA256:hash)
      let r = try Speed.compare(reference:x,received:y,context:.dvSP,observation:w)
      let labels = try #require(r.measurement?.labels)
      #expect(labels.timecodes == 18)
      #expect((labels.disagreements > 0) == broken)
      #expect((r.measurement?.referenceRatio == nil) == broken)
    }
  }
}

@Test func speedRejectsInactiveAudioAndMidpointSubstitution() throws {
  for nonlinear in [false,true] {
    var b = (0..<9).map { original($0,nonlinear:nonlinear) }
    if nonlinear {
      for i in b.indices { for s in 0..<10 { b[i][s*12000+485] = 0x21 } }
    }
    var a = b
    if nonlinear {
      a[4][489] = 0x80; a[4][490] &= 0xf0
      #expect(!Speed.AudioFrame(a[4]).valid)
    } else {
      a[4].replaceSubrange(488..<490,with:[0x80,0])
      b[4].replaceSubrange(488..<490,with:[0x2d,0xae])
      #expect(Speed.interpolated(0x1b1c,0x2dae,0x4041,nonlinear:false))
    }
    try files(a,b) { x,y,_ in
      let report = try Speed.compare(reference:x,received:y,context:.dvSP)
      #expect(report.reviewable.isEmpty)
    }
  }
}

@Test func speedRejectsHDOrUnknownApplicationBehindMatchingPictures() throws {
  let a = (0..<9).map { original($0) }
  for offset in [4,246] {
    var b = a.flatMap { [$0,$0] }
    for n in b.indices { for s in 0..<10 { b[n][s*12000+offset] = offset == 4 ? 1 : 0xc2 } }
    try files(a,b) { x,y,_ in
      let hash = try DVReviewedRangeExporter.inspect(source:y).sourceSHA256
      let w = Speed.Observation(first:0,end:18,elapsedNanoseconds:3_000_000_000,operand:51,reported:51,captureSHA256:hash)
      let r = try Speed.compare(reference:x,received:y,context:.dvSP,observation:w)
      #expect(r.equal.picture == 18 && r.received.unassessedNativeFrames == 18)
      #expect(r.measurement?.referenceRatio == nil && r.refusal != nil)
    }
  }
}

@Test func speedRefusesInsertedFilteredOrIndependentlyShiftedChannels() {
  let tuples = (0..<4).map { channel in (0..<600).map { UInt16(100*channel+$0) } }
  for k in 0..<5 {
    var received = tuples
    switch k {
    case 0: received[1].insert(0,at:301)
    case 1: received[2] = received[2].map { $0/2 }
    case 2: received[3] = [99]+received[3].dropLast()
    case 3: received[0] = Array(repeating:0,count:600)
    default: for ch in received.indices { received[ch].insert(900,at:381); received[ch].removeLast() }
    }
    #expect(!Speed.phases(tuples,received).exact)
  }
  let first = original(0)
  var second = first; second[484] ^= 1
  let match = Speed.audioRepeat(first,second)
  #expect(match.payload && !match.dif)
}
