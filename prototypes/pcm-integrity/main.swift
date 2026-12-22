// PCM integrity probe (Phase 0).
// Question: do Apple decoders and an idle AVAudioEngine graph return the source samples unchanged?
// Scope: in-process buffers only. Says nothing about the OS mixer, the USB path or the DAC.
//
// Run:  swiftc -O main.swift -o /tmp-dir/pcm-integrity && /tmp-dir/pcm-integrity <work-dir>

import AVFoundation
import AudioToolbox
import Foundation

let frames = 1 << 17
let channels = 2

/// Deterministic noise plus the extreme codes, left-justified in Int32.
func makeSource(bits: Int) -> [Int32] {
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    var out = [Int32](repeating: 0, count: frames * channels)
    for i in out.indices {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        out[i] = Int32(truncatingIfNeeded: state >> 32) & (Int32(-1) << (32 - bits))
    }
    let mask = Int32(-1) << (32 - bits)
    out[0] = Int32.min; out[1] = Int32.max & mask; out[2] = 0; out[3] = mask; out[4] = 1 << (32 - bits)
    return out
}

func writeWAV(_ samples: [Int32], bits: Int, rate: Int, to url: URL) throws {
    let bytes = bits / 8
    var d = Data()
    func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + samples.count * bytes))
    d.append(contentsOf: Array("WAVEfmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(channels))
    le(UInt32(rate)); le(UInt32(rate * channels * bytes)); le(UInt16(channels * bytes)); le(UInt16(bits))
    d.append(contentsOf: Array("data".utf8)); le(UInt32(samples.count * bytes))
    for s in samples {
        let u = UInt32(bitPattern: s) >> (32 - bits)
        for b in 0..<bytes { d.append(UInt8(truncatingIfNeeded: u >> (8 * b))) }
    }
    try d.write(to: url)
}

func check(_ status: OSStatus, _ what: String) throws {
    if status != noErr { throw NSError(domain: what, code: Int(status)) }
}

/// Decode with ExtAudioFile into interleaved Int32 (the integer path).
func decodeInt32(_ url: URL, rate: Double) throws -> [Int32] {
    var ref: ExtAudioFileRef?
    try check(ExtAudioFileOpenURL(url as CFURL, &ref), "open")
    defer { ExtAudioFileDispose(ref!) }
    var fmt = AudioStreamBasicDescription(
        mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1,
        mBytesPerFrame: UInt32(4 * channels), mChannelsPerFrame: UInt32(channels),
        mBitsPerChannel: 32, mReserved: 0)
    try check(ExtAudioFileSetProperty(ref!, kExtAudioFileProperty_ClientDataFormat,
                                      UInt32(MemoryLayout.size(ofValue: fmt)), &fmt), "client format")
    var result: [Int32] = []
    var chunk = [Int32](repeating: 0, count: 4096 * channels)
    while true {
        var n: UInt32 = 4096
        try chunk.withUnsafeMutableBytes { raw in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: UInt32(channels), mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
            try check(ExtAudioFileRead(ref!, &n, &list), "read")
        }
        if n == 0 { break }
        result += chunk[0..<Int(n) * channels]
    }
    return result
}

/// Decode with AVAudioFile into Float32 (the default AVFoundation path), then scale back to Int32.
func decodeFloat(_ url: URL) throws -> AVAudioPCMBuffer {
    let file = try AVAudioFile(forReading: url)
    let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buf)
    return buf
}

func toInt32(_ buf: AVAudioPCMBuffer) -> [Int32] {
    var out = [Int32]()
    out.reserveCapacity(Int(buf.frameLength) * channels)
    for f in 0..<Int(buf.frameLength) {
        for c in 0..<channels {
            let v = Double(buf.floatChannelData![c][f]) * 2_147_483_648.0
            out.append(Int32(max(-2_147_483_648.0, min(2_147_483_647.0, v.rounded()))))
        }
    }
    return out
}

/// Render the buffer through AVAudioEngine offline: player -> mainMixer -> output.
func renderThroughEngine(_ input: AVAudioPCMBuffer, volume: Float, outputRate: Double) throws -> AVAudioPCMBuffer {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    engine.attach(player)
    let outFormat = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: AVAudioChannelCount(channels))!
    try engine.enableManualRenderingMode(.offline, format: outFormat, maximumFrameCount: 4096)
    engine.connect(player, to: engine.mainMixerNode, format: input.format)
    engine.mainMixerNode.outputVolume = volume
    try engine.start()
    player.scheduleBuffer(input, completionHandler: nil)
    player.play()
    let total = AVAudioFrameCount(input.frameLength)
    let result = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: total)!
    let block = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: 4096)!
    while result.frameLength < total {
        let n = min(4096, total - result.frameLength)
        guard try engine.renderOffline(n, to: block) == .success else { throw NSError(domain: "render", code: 1) }
        for c in 0..<channels {
            memcpy(result.floatChannelData![c] + Int(result.frameLength), block.floatChannelData![c], Int(n) * 4)
        }
        result.frameLength += n
    }
    engine.stop()
    return result
}

func verdict(_ a: [Int32], _ b: [Int32]) -> String {
    if a.count != b.count { return "DIFFERENT length \(a.count) vs \(b.count)" }
    let bad = zip(a, b).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
    return bad == 0 ? "identical" : "DIFFERENT in \(bad) samples"
}

guard CommandLine.arguments.count == 2 else { print("usage: pcm-integrity <work-dir>"); exit(2) }
let work = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
print("OS: \(ProcessInfo.processInfo.operatingSystemVersionString), frames per case: \(frames)")

for (bits, rate) in [(16, 44100), (24, 48000), (24, 96000), (24, 192000), (32, 96000)] {
    let source = makeSource(bits: bits)
    let wav = work.appendingPathComponent("s\(bits)_\(rate).wav")
    try writeWAV(source, bits: bits, rate: rate, to: wav)
    var files = [("WAV", wav)]
    let sb = "BEI"  // big-endian integer, for AIFF
    for (label, ext, args) in [("AIFF", "aiff", ["-f", "AIFF", "-d", "\(sb)\(bits)"]),
                               ("FLAC", "flac", ["-f", "flac", "-d", "flac"]),
                               ("ALAC", "m4a", ["-f", "m4af", "-d", "alac"])] {
        let out = work.appendingPathComponent("s\(bits)_\(rate).\(ext)")
        try? FileManager.default.removeItem(at: out)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        p.arguments = args + [wav.path, out.path]
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus == 0 { files.append((label, out)) }
        else { print("\(bits)-bit/\(rate) \(label): encoder refused, not tested") }
    }
    for (label, url) in files {
        let tag = "\(bits)-bit/\(rate) \(label)"
        do {
            print("\(tag) ExtAudioFile Int32: \(verdict(source, try decodeInt32(url, rate: Double(rate))))")
            let f = try decodeFloat(url)
            print("\(tag) AVAudioFile Float32: \(verdict(source, toInt32(f)))")
            guard label == "WAV" else { continue }
            let unity = try renderThroughEngine(f, volume: 1.0, outputRate: Double(rate))
            print("\(tag) AVAudioEngine volume=1.0 (vs decoded float): \(verdict(toInt32(f), toInt32(unity)))")
            let quiet = try renderThroughEngine(f, volume: 0.99, outputRate: Double(rate))
            print("\(tag) AVAudioEngine volume=0.99 (negative control): \(verdict(toInt32(f), toInt32(quiet)))")
        } catch {
            print("\(tag): ERROR \(error)")
        }
    }
}
