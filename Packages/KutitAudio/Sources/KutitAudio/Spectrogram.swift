import Accelerate
import Foundation

/// How loud each frequency is at each moment of a whole file.
public struct Spectrogram: Sendable, Equatable {
    /// Moments, along the file.
    public let columns: Int
    /// Frequencies, from 0 Hz up.
    public let rows: Int
    /// `columns * rows` levels in dB relative to a full-scale sine, a column at a time.
    public let levels: [Float]
    public let duration: Double
    /// Half the file's sample rate: nothing above it can be in the file.
    public let topFrequency: Double

    public func level(column: Int, row: Int) -> Float { levels[column * rows + row] }

    static let size = 2048
    public static let floor: Float = -120

    /// Reads the file from start to end. Nil when it is too short. `decoder` is moved about; do not
    /// give it one that is playing. `cancelled` is asked now and then whether to give up.
    public static func measure(_ decoder: PCMDecoder, columns wanted: Int = 600,
                               cancelled: () -> Bool = { false }) throws -> Spectrogram? {
        let windows = decoder.format.totalFrames / Int64(size)
        guard windows > 0, let dft = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD) else { return nil }
        defer { vDSP_DFT_DestroySetup(dft) }
        let columns = Int(min(Int64(wanted), windows))
        let rows = size / 2

        let window = (0..<size).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(size)) }
        let silent = [Float](repeating: 0, count: size)
        var samples = [Int32](repeating: 0, count: size * 2)
        var input = silent, real = silent, imaginary = silent
        var power = [Float](repeating: 0, count: columns * rows)
        var counts = [Int](repeating: 0, count: columns)
        // A full-scale sine under this window peaks at a quarter of the size.
        let full = Float(size) / 4

        try decoder.seek(toFrame: 0)
        for index in 0..<windows {
            if index % 64 == 0 && cancelled() { throw CancellationError() }
            var filled = 0
            while filled < size {
                let read = try samples.withUnsafeMutableBufferPointer {
                    try decoder.read(into: $0.baseAddress! + 2 * filled, frames: size - filled)
                }
                if read == 0 { break }
                filled += read
            }
            // Some compressed files are a little shorter than they say.
            guard filled == size else { break }
            for i in 0..<size {
                let mono = (Float(samples[2 * i]) + Float(samples[2 * i + 1])) / 2
                input[i] = mono / Float(Int32.max) * window[i]
            }
            vDSP_DFT_Execute(dft, input, silent, &real, &imaginary)
            let column = Int(index * Int64(columns) / windows)
            counts[column] += 1
            for row in 0..<rows {
                power[column * rows + row] += (real[row] * real[row] + imaginary[row] * imaginary[row]) / (full * full)
            }
        }
        let measured = counts.lastIndex { $0 > 0 }.map { $0 + 1 } ?? 0
        guard measured > 0 else { return nil }

        var levels = [Float](repeating: floor, count: measured * rows)
        for column in 0..<measured where counts[column] > 0 {
            for row in 0..<rows {
                let mean = power[column * rows + row] / Float(counts[column])
                levels[column * rows + row] = max(10 * log10(mean), floor)
            }
        }
        return Spectrogram(columns: measured, rows: rows, levels: levels, duration: decoder.format.duration,
                           topFrequency: decoder.format.sampleRate / 2)
    }
}
