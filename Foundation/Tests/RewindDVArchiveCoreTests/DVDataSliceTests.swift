// Copyright 2026 Rewind Digital, LLC. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import RewindDVArchiveCore

private func nonzeroSlice(_ bytes: Data) -> Data {
  (Data(repeating: 0xa5, count: 128) + bytes).dropFirst(128)
}

@Test(arguments: [false, true]) func slicedDVFrameRetainsExactMetadataAndCoordinates(pal: Bool) throws {
  let frame = ingestFrame(pal: pal), slice = nonzeroSlice(frame)
  #expect(slice.startIndex == 128)
  #expect(try DVMetadataInventory.inspect(frame: slice, ordinal: 7, byteOffset: 900_000)
    == DVMetadataInventory.inspect(frame: frame, ordinal: 7, byteOffset: 900_000))
  #expect(DVCaptureMetadataEpochAnalyzer.analyze(data: slice)
    == DVCaptureMetadataEpochAnalyzer.analyze(data: frame))
  let expected = try DVFrameForensics.inspect(frame: frame, ordinal: 7, offset: 900_000)
  let observed = try DVFrameForensics.inspect(frame: slice, ordinal: 7, offset: 900_000)
  #expect(observed.summary == expected.summary)
  #expect(observed.blocks == expected.blocks)
  #expect(observed.audioErrors == expected.audioErrors)
  #expect(DVFrameForensics.hexDump(nonzeroSlice(frame.prefix(41)), sourceOffset: 900_000)
    == DVFrameForensics.hexDump(frame.prefix(41), sourceOffset: 900_000))
}

@Test(arguments: [false, true]) func slicedPacketsReconstructIdenticalBytes(pal: Bool) {
  let frame = ingestFrame(pal: pal)
  var assembler = DVDIFPacketAssembler(), output: [Data] = []
  for packet in ingestPackets(frame) {
    output += assembler.consumePreservedPacket(nonzeroSlice(packet), transferStatus: 0x11, expectedSourceNode: 7)
  }
  assembler.finish()
  #expect(output == [frame])
  #expect(assembler.rejectedPackets == 0)
  #expect(assembler.incompleteFrames == 0)
  #expect(assembler.discontinuities == 0)
  _ = assembler.consumePreservedPacket(nonzeroSlice(Data([0])), transferStatus: 0x11, expectedSourceNode: 7)
  #expect(assembler.rejectedPackets == 1)
}

@Test func assemblerTracksUncompletedDVPayloadEvenWhenLossCountersStayFlat() {
  let frame = ingestFrame(pal: false)
  let packets = ingestPackets(frame)
  var assembler = DVDIFPacketAssembler()

  // Complete frame 1 cleanly.
  var completed: [Data] = []
  for packet in packets {
    completed += assembler.consumePreservedPacket(packet, transferStatus: 0x11, expectedSourceNode: 7)
  }
  #expect(completed.count == 1)
  #expect(!assembler.hasPartialFrame)
  #expect(!assembler.hasUncompletedPayloadSinceLastFrame)
  #expect(assembler.incompleteFrames == 0 && assembler.discontinuities == 0 && assembler.rejectedPackets == 0)

  // Empty 16-byte CIP heartbeat packet after a completed frame does not mark partial DV payload.
  var emptyCIP = packets[0].prefix(16)
  emptyCIP[11] = UInt8(truncatingIfNeeded: packets.count)
  _ = assembler.consumePreservedPacket(Data(emptyCIP), transferStatus: 0x11, expectedSourceNode: 7)
  #expect(!assembler.hasPartialFrame)
  #expect(!assembler.hasUncompletedPayloadSinceLastFrame)

  // Orphaned mid-frame DV payload packet (no 0,0,0 header) leaves seen empty and
  // all loss counters flat, yet marks hasUncompletedPayloadSinceLastFrame.
  var orphan = packets[1]
  orphan[11] = UInt8(truncatingIfNeeded: packets.count)
  _ = assembler.consumePreservedPacket(orphan, transferStatus: 0x11, expectedSourceNode: 7)
  #expect(!assembler.hasPartialFrame)
  #expect(assembler.hasUncompletedPayloadSinceLastFrame)
  #expect(assembler.incompleteFrames == 0 && assembler.discontinuities == 0 && assembler.rejectedPackets == 0)

  // Starting a partial frame (0,0,0 header without completing) marks both flags with flat loss counters.
  var firstOfNext = packets[0]
  firstOfNext[11] = UInt8(truncatingIfNeeded: packets.count + 1)
  _ = assembler.consumePreservedPacket(firstOfNext, transferStatus: 0x11, expectedSourceNode: 7)
  #expect(assembler.hasPartialFrame)
  #expect(assembler.hasUncompletedPayloadSinceLastFrame)
  #expect(assembler.incompleteFrames == 0 && assembler.discontinuities == 0 && assembler.rejectedPackets == 0)

  // Completing the remaining packets of that frame cleanly clears both flags.
  for (offset, var packet) in packets.dropFirst().enumerated() {
    packet[11] = UInt8(truncatingIfNeeded: packets.count + 2 + offset)
    completed += assembler.consumePreservedPacket(packet, transferStatus: 0x11, expectedSourceNode: 7)
  }
  #expect(completed.count == 2)
  #expect(!assembler.hasPartialFrame)
  #expect(!assembler.hasUncompletedPayloadSinceLastFrame)
}
