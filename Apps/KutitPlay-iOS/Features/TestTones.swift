import Foundation

/// Quiet 1 kHz WAV files (24-bit, -40 dBFS) for checking playback without any music on the device.
enum TestTones {
    static func write(to folder: URL) throws {
        for rate in [44_100, 96_000] {
            let url = folder.appending(path: "Test 1 kHz \(rate) Hz.wav")
            try wav(rate: rate, seconds: 5).write(to: url, options: .atomic)
        }
    }

    private static func wav(rate: Int, seconds: Int) -> Data {
        let frames = rate * seconds
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + frames * 6))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(2))
        put(UInt32(rate)); put(UInt32(rate * 6)); put(UInt16(6)); put(UInt16(24))
        data.append(contentsOf: Array("data".utf8)); put(UInt32(frames * 6))
        for frame in 0..<frames {
            let value = Int32(sin(2 * .pi * 1000 * Double(frame) / Double(rate)) * 0.01 * 8_388_607)
            for _ in 0..<2 {
                withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0.prefix(3)) }
            }
        }
        return data
    }
}
