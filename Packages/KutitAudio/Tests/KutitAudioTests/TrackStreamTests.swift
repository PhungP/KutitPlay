import Foundation
import KutitAudio
import Testing

private let rate = 44_100.0

private func file(_ frames: Int, _ container: Container = .wav, rate r: Double = rate, seed: Int = 0) throws -> (URL, [Int32]) {
    let samples = Array(noise(frames: frames + seed, channels: 2, bits: 16).dropFirst(seed * 2))
    return (try writeFixture(samples, as: container, rate: r, bits: 16, channels: 2), samples)
}

/// Stands in for the render callback: takes slices and keeps only real frames.
private func capture(_ stream: TrackStream, limit: Int = .max) throws -> (samples: [Int32], advances: [TrackStream.Advance]) {
    var out: [Int32] = []
    var advances: [TrackStream.Advance] = []
    var slice = [Int32](repeating: 0, count: 1024)
    while !stream.isFinished && out.count / 2 < limit {
        try stream.fill()
        let n = slice.withUnsafeMutableBufferPointer { stream.ring.read(into: $0.baseAddress!, count: 512) }
        out += slice.prefix(n * 2)
        if let advance = stream.advance() { advances.append(advance) }
    }
    return (out, advances)
}

@Test func sameRateTracksAreJoinedSampleForSample() throws {
    let (a, first) = try file(100_001)
    let (b, second) = try file(70_003, .flac, seed: 7)
    let stream = try TrackStream(url: a)
    #expect(!stream.setNext(b))
    let result = try capture(stream)
    #expect(result.samples == first + second)
    #expect(result.advances.map(\.to) == [b])
    #expect(stream.url == b)
    #expect(stream.position == 70_003 / rate)
    #expect(stream.ring.underruns == 0)
}

@Test func differentRateIsNotJoined() throws {
    let (a, first) = try file(5_000)
    let (b, _) = try file(5_000, rate: 48_000)
    let stream = try TrackStream(url: a)
    _ = stream.setNext(b)
    let result = try capture(stream)
    #expect(result.samples == first && result.advances.isEmpty)
}

@Test func nextGivenAfterTheEndWasBufferedIsStillJoined() throws {
    let (a, first) = try file(5_000)
    let (b, second) = try file(6_000, seed: 3)
    let stream = try TrackStream(url: a)
    try stream.fill()
    _ = stream.setNext(b)
    #expect(try capture(stream).samples == first + second)
}

@Test func replacingABufferedNextTrackRebuildsFromThePosition() throws {
    let (a, first) = try file(20_000)
    let (b, _) = try file(5_000, seed: 3)
    let (c, third) = try file(5_000, seed: 9)
    let stream = try TrackStream(url: a)
    _ = stream.setNext(b)
    let heard = try capture(stream, limit: 4_096).samples
    #expect(stream.setNext(c))
    try stream.seek(to: stream.position)
    #expect(heard + (try capture(stream).samples) == first + third)
}
