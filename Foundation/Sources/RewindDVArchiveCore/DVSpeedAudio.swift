// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation

extension DVSpeedAnalysis {
  /// Encoded channel words only. No expansion of nonlinear 12-bit codes.
  /// Keep physical halves independent. Conflicting AAUX is unassessed.
  struct AudioFrame {
    var words = [[UInt16]]()
    var invalid = 0
    var format = [UInt8]()
    var valid = false
    var canSubstitute = true
    init(_ data: Data, extract: Bool = false) {
      let half = data.count / 24000, pal = half == 6
      data.withUnsafeBytes { (p:UnsafeRawBufferPointer) in
        for part in 0...1 {
          var config: [UInt8]?, control: [UInt8]?
          for s in (part*half)..<(part*half+half) {
            let header = s*12000
            guard p[header+4] & 7 == 0, p[header+5] & 0x87 == 0 else { return }
            for block in 0..<9 {
              let start = header + (6+block*16)*80
              guard p[start+1] & 12 == 4 else { return }
              let k = start+3
              if p[k] == 0x50 {
                let bits = Array(p[k+1...k+4])
                guard config == nil || config == bits else { return }
                config = bits
              }
              if p[k] == 0x51 {
                let bits = Array(p[k+1...k+4])
                if control != nil && control != bits { canSubstitute = false }
                control = bits
              }
            }
          }
          guard let c = config else { return }
          let rate = Int(c[3] >> 3 & 7), q = c[3] & 7, code = Int(c[0] & 63)
          guard rate < 3, q == 0 || (q == 1 && rate == 2), c[0] & 64 != 0,
            c[1] >> 5 == q, (q == 1 ? [0,2,3,4,6] : [0,1,2]).contains(c[1] & 15), c[2] & 0xbf == (pal ? 0xa0 : 0x80),
            code <= (pal ? [48,44,32] : [40,37,27])[rate] else { return }
          if control.map({ ($0[1] >> 3) & 7 }) != 1 || c[1] & 16 != 0 { canSubstitute = false }
          let active = (pal ? [1896,1742,1264] : [1580,1452,1053])[rate] + code
          let channels = q == 1 ? 2 : 1
          let channel = words.count
          if extract { words += Array(repeating:Array(repeating:0,count:active),count:channels) }
          format += [c[0] & 128,c[1],c[2],c[3]]
          for s in 0..<half {
            for block in 0..<9 {
              let offset = (part*half+s)*12000 + (6+block*16)*80+8
              let origin = (s*6 + (block/3)*(half*6-10)) % (half*6) + (block%3)*half*6
              for w in 0..<(q == 1 ? 24 : 36) {
                let sample = origin/2 + w*half*9
                if sample >= active { continue }
                let at = offset+w*(q == 1 ? 3 : 2)
                for side in 0..<channels {
                  let word = q == 1
                    ? UInt16(p[at+side]) << 4 | UInt16(side == 0 ? p[at+2] >> 4 : p[at+2] & 15)
                    : UInt16(p[at]) << 8 | UInt16(p[at+1])
                  if word == (q == 1 ? 0x800 : 0x8000) { invalid += 1 }
                  if extract { words[channel+side][sample] = word }
                }
              }
            }
          }
        }
        valid = format.count == 8 && format[3] == format[7]
      }
    }
  }

  // Negative check only. Mirror LiveDVMedia.expand12 for the amplitude
  // interval of a nonlinear code. PCM is never used to establish equality.
  static func interpolated(_ left:UInt16,_ middle:UInt16,_ right:UInt16,nonlinear:Bool) -> Bool {
    func value(_ code:UInt16) -> (level:Int,step:Int) {
      if !nonlinear { return (Int(Int16(bitPattern:code)),1) }
      let negative = code & 0x800 != 0
      let magnitude = negative ? 4095-Int(code) : Int(code)
      let shift = max(0,(magnitude >> 8)-1)
      let amplitude = (magnitude - shift*256) << shift
      return (negative ? -amplitude-1 : amplitude,1 << shift)
    }
    let center = value(middle)
    return abs(2*center.level-value(left).level-value(right).level) <= center.step
  }

  public struct AudioMatch: Codable, Equatable, Sendable {
    public let channels: Int
    public let comparedTuples: Int
    public let phase: Int?
    public let mismatchesByChannel: [Int]
    public let excludedEdges: Int
    public let missingTuples: Int
    public let heldOutCompared: Int
    public let heldOutMismatches: Int
    public let exact: Bool
    public let assessment: String
    public var referenceStart: Int?
    public var receivedRepresentatives: [Int]?
  }

  /// Search every integer sample phase with one frame of offset in a five-frame window.
  /// Infer offsets on the first part only. An exact held-out suffix across
  /// the next boundary is required, and never authorizes sample shifting.
  static func phases(_ a: [[UInt16]], _ b: [[UInt16]]) -> AudioMatch {
    let count = a.first?.count ?? 0, other = b.first?.count ?? 0, n = min(count,other)
    func unknown(_ reason:String) -> AudioMatch {
      .init(channels:a.count,comparedTuples:0,phase:nil,mismatchesByChannel:[],excludedEdges:0,
        missingTuples:abs(count-other),heldOutCompared:0,heldOutMismatches:0,exact:false,assessment:reason)
    }
    guard [2,4].contains(a.count), a.count == b.count, n >= 48,
      a.allSatisfy({ $0.count == count }), b.allSatisfy({ $0.count == other }) else { return unknown("Incomplete channel coverage") }
    let edge = n/5, training = edge..<(n/3)
    guard a.indices.allSatisfy({ Set(a[$0][training]).count >= 8 }) else { return unknown("Silence, mute or insufficiently distinctive channels") }
    var winner: Int?
    for shift in -edge...edge {
      var ok = true
      outer: for k in training {
        for ch in a.indices where a[ch][k] != b[ch][k+shift] { ok = false; break outer }
      }
      if ok {
        guard winner == nil else { return unknown("Ambiguous repeated sample pattern") }
        winner = shift
      }
    }
    guard let shift = winner else { return unknown("No exact training phase") }
    let start = max(0,-shift), stop = min(count,other-shift)
    var differences = Array(repeating:0,count:a.count), held = 0
    for k in start..<stop {
      var mismatch = false
      for ch in a.indices where a[ch][k] != b[ch][k+shift] { differences[ch] += 1; mismatch = true }
      if k >= n*3/5 && mismatch { held += 1 }
    }
    let exact = shift == 0 && count == other && differences.allSatisfy({ $0 == 0 })
    return .init(channels:a.count,comparedTuples:stop-start,phase:shift,mismatchesByChannel:differences,
      excludedEdges:count+other-2*(stop-start),missingTuples:abs(count-other),
      heldOutCompared:stop-n*3/5,heldOutMismatches:held,exact:exact,
      assessment:exact ? "Exact encoded tuples in representative frames only" : "Shift, drift or differing encoded words. No rephasing.")
  }

  static func audioMatch(base:Input, donor:Input, i:Int, j:Int, runs:[Run], count:Int = 3) throws -> AudioMatch? {
    var a = [[UInt16]](), b = [[UInt16]](), format = [UInt8]()
    for k in 0..<count {
      let x = AudioFrame(try base.frame(i+k),extract:true), y = AudioFrame(try donor.frame(runs[j+k].first),extract:true)
      guard x.valid, y.valid, x.canSubstitute, y.canSubstitute,
        Set(x.words.map(\.count)).count == 1, Set(y.words.map(\.count)).count == 1, x.format == y.format, k == 0 || format == x.format,
        !runs[j+k].divergent, x.words.map(\.count) == y.words.map(\.count) else { return nil }
      if k == 0 { format = x.format; a = x.words; b = y.words }
      else { for channel in a.indices { a[channel] += x.words[channel]; b[channel] += y.words[channel] } }
    }
    var match = phases(a,b)
    match.referenceStart = i
    match.receivedRepresentatives = (0..<count).map { runs[j+$0].first }
    return match
  }
}
