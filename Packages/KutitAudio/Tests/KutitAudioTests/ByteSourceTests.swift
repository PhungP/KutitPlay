import AudioToolbox
import Foundation
import KutitAudio
import Testing

private func source(_ data: Data, failingFrom: Int64 = .max) throws -> ChunkedSource {
    try ChunkedSource(chunkSize: 4096, readAhead: 4, timeout: 5, retryDelay: 0.01) { offset, length, done in
        if offset >= failingFrom { return done(.failure(URLError(.networkConnectionLost))) }
        done(.success((data.subdata(in: Int(offset)..<min(data.count, Int(offset) + length)), Int64(data.count))))
    }
}

private func decode(_ decoder: PCMDecoder) throws -> [Int32] {
    var out: [Int32] = []
    var buffer = [Int32](repeating: 0, count: 2048)
    while true {
        let n = try buffer.withUnsafeMutableBufferPointer { try decoder.read(into: $0.baseAddress!, frames: 1024) }
        if n == 0 { return out }
        out += buffer.prefix(n * 2)
    }
}

@Test(arguments: Container.allCases)
func streamedDecodeIsIdenticalToTheFile(_ container: Container) throws {
    let samples = noise(frames: 30_000, channels: 2, bits: 16)
    let url = try writeFixture(samples, as: container, rate: 44_100, bits: 16, channels: 2)
    let remote = try source(try Data(contentsOf: url))
    let streamed = try PCMDecoder(source: remote, fileExtension: container.ext)
    #expect(try decode(streamed) == samples)
    try streamed.seek(toFrame: 20_000)
    #expect(try decode(streamed) == Array(samples.dropFirst(40_000)))
}

@Test func brokenConnectionIsReportedNotTreatedAsTheEnd() throws {
    let samples = noise(frames: 30_000, channels: 2, bits: 16)
    let url = try writeFixture(samples, as: .wav, rate: 44_100, bits: 16, channels: 2)
    let decoder = try PCMDecoder(source: try source(try Data(contentsOf: url), failingFrom: 40_000),
                                 fileExtension: "wav")
    #expect(throws: (any Error).self) { try decode(decoder) }
}
