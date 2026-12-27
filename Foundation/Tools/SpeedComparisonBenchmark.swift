// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
// Synthetic clips only. Run the resulting executable under /usr/bin/time -l.
import Foundation

@main enum SpeedComparisonBenchmark {
  static func main() async throws {
    guard CommandLine.arguments.count == 2, let count = Int(CommandLine.arguments[1]),
      (100...54_000).contains(count) else { exit(2) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
    defer { try? FileManager.default.removeItem(at:root) }
    let x = root.appendingPathComponent("synthetic-reference.dv"), y = root.appendingPathComponent("synthetic-donor.dv")
    var frame = Data(repeating:255,count:120_000)
    for i in 0..<1500 {
      let n = i%150, p = i*80
      let section = n == 0 ? 0 : n < 3 ? 1 : n < 6 ? 2 : (n-6)%16 == 0 ? 3 : 4
      let number = [0,n-1,n-3,(n-6)/16,n-7-(n-6)/16][section]
      frame[p] = UInt8(section*32); frame[p+1] = UInt8((i/150)*16+4); frame[p+2] = UInt8(number)
      if section == 0 { for j in 3...7 { frame[p+j] = 0 } }
      if section == 4 { frame[p+3] = 0 }
      if section == 3 && number == 0 { frame.replaceSubrange(p+3..<p+8,with:[0x50,0x54,0,0x80,0xc0]) }
    }
    try Data().write(to:x,options:.withoutOverwriting); try Data().write(to:y,options:.withoutOverwriting)
    let a = try FileHandle(forWritingTo:x), b = try FileHandle(forWritingTo:y)
    for n in 0..<count {
      frame[580] = UInt8(n & 255); frame[581] = UInt8(n >> 8)
      try a.write(contentsOf:frame); try b.write(contentsOf:frame); try b.write(contentsOf:frame)
    }
    try a.close(); try b.close()
    let task = Task.detached { try DVSpeedAnalysis.compare(reference:x,received:y) }
    try await Task.sleep(for:.milliseconds(20))
    let cancelled = ContinuousClock.now
    task.cancel()
    do { _ = try await task.value; throw DVSpeedAnalysis.error("cancel failed") }
    catch is CancellationError { print("cancellation",cancelled.duration(to:.now)) }
    let start = ContinuousClock.now
    let report = try DVSpeedAnalysis.compare(reference:x,received:y)
    guard report.timeline.count == count, report.received.repeatedWholeFrames == count,
      report.equal.whole == count*2 else { throw DVSpeedAnalysis.error("incorrect comparison") }
    print("input bytes",360000*count,"mapped outputs",report.equal.whole,"elapsed",start.duration(to:.now))
  }
}
