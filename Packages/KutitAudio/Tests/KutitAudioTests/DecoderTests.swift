import Foundation
import Testing
@testable import KutitAudio

private func decodeAll(_ decoder: PCMDecoder) throws -> [Int32] {
    var out: [Int32] = []
    var chunk = [Int32](repeating: 0, count: 2 * 1000)
    while true {
        let n = try chunk.withUnsafeMutableBufferPointer { try decoder.read(into: $0.baseAddress!, frames: 1000) }
        if n == 0 { return out }
        out += chunk[0..<2 * n]
    }
}

private let formats: [(Double, Int)] = [(44_100, 16), (48_000, 24), (96_000, 24), (192_000, 24)]

@Test(arguments: Container.allCases, formats)
func decodesEverySampleUnchanged(container: Container, format: (Double, Int)) throws {
    let (rate, bits) = format
    let source = noise(frames: 20_000, channels: 2, bits: bits)
    let url = try writeFixture(source, as: container, rate: rate, bits: bits, channels: 2)
    defer { try? FileManager.default.removeItem(at: url) }

    let decoder = try PCMDecoder(url: url)
    #expect(decoder.format.sampleRate == rate)
    #expect(decoder.format.integerBits == bits)
    #expect(decoder.format.isLossless)
    #expect(try decodeAll(decoder) == source)
}

@Test func monoIsCopiedToBothChannels() throws {
    let source = noise(frames: 5_000, channels: 1, bits: 24)
    let url = try writeFixture(source, as: .wav, rate: 48_000, bits: 24, channels: 1)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(try decodeAll(PCMDecoder(url: url)) == source.flatMap { [$0, $0] })
}

@Test func seekIsSampleAccurate() throws {
    let source = noise(frames: 20_000, channels: 2, bits: 24)
    for container in Container.allCases {
        let url = try writeFixture(source, as: container, rate: 96_000, bits: 24, channels: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let decoder = try PCMDecoder(url: url)
        try decoder.seek(toFrame: 12_345)
        #expect(try decodeAll(decoder) == Array(source[(12_345 * 2)...]), "\(container)")
    }
}

@Test func brokenFileThrows() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).flac")
    try Data("not audio".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(throws: DecoderError.self) { try PCMDecoder(url: url) }
}
