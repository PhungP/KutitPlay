import Foundation
import Testing
@testable import KutitAudio

/// A 16-bit mono WAV: one tone, then another.
private func wav(_ tones: [Double], amplitude: Double, frames: Int, rate: Int = 48_000) throws -> URL {
    var data = Data("RIFF".utf8)
    func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    put(UInt32(36 + frames * 2))
    data.append(contentsOf: "WAVEfmt ".utf8)
    put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
    data.append(contentsOf: "data".utf8)
    put(UInt32(frames * 2))
    for i in 0..<frames {
        let frequency = tones[i * tones.count / frames]
        put(Int16(amplitude * Double(Int16.max) * sin(2 * .pi * frequency * Double(i) / Double(rate))))
    }
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
    try data.write(to: url)
    return url
}

private func loudest(_ spectrogram: Spectrogram, column: Int) -> (hertz: Double, level: Float) {
    let row = (0..<spectrogram.rows).max {
        spectrogram.level(column: column, row: $0) < spectrogram.level(column: column, row: $1)
    }!
    return (Double(row) / Double(spectrogram.rows) * spectrogram.topFrequency,
            spectrogram.level(column: column, row: row))
}

@Test func showsEachToneWhenAndWhereItIs() throws {
    let url = try wav([6000, 15_000], amplitude: 0.5, frames: 480_000)
    let spectrogram = try #require(try Spectrogram.measure(PCMDecoder(url: url), columns: 100))
    #expect(spectrogram.columns == 100)
    #expect(spectrogram.topFrequency == 24_000)
    #expect(spectrogram.duration == 10)
    #expect(abs(loudest(spectrogram, column: 10).hertz - 6000) < 50)
    #expect(abs(loudest(spectrogram, column: 90).hertz - 15_000) < 50)
    // Half scale is -6 dB.
    #expect(abs(loudest(spectrogram, column: 10).level + 6) < 1)
}

@Test func aFileTooShortHasNoPictureAndAMeasurementCanBeGivenUp() throws {
    #expect(try Spectrogram.measure(PCMDecoder(url: wav([100], amplitude: 0.1, frames: 100))) == nil)
    let url = try wav([100], amplitude: 0.1, frames: 10_000)
    #expect(throws: CancellationError.self) { try Spectrogram.measure(PCMDecoder(url: url), cancelled: { true }) }
}
