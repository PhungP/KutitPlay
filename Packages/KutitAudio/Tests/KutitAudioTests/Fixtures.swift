import AudioToolbox
import Foundation

struct FixtureError: Error { let what: String; let status: OSStatus }

enum Container: CaseIterable, Sendable {
    case wav, aiff, alac, flac

    var fileType: AudioFileTypeID {
        switch self {
        case .wav: kAudioFileWAVEType
        case .aiff: kAudioFileAIFFType
        case .alac: kAudioFileM4AType
        case .flac: kAudioFileFLACType
        }
    }

    var ext: String {
        switch self {
        case .wav: "wav"
        case .aiff: "aiff"
        case .alac: "m4a"
        case .flac: "flac"
        }
    }

    func description(rate: Double, bits: Int, channels: Int) -> AudioStreamBasicDescription {
        var d = AudioStreamBasicDescription()
        d.mSampleRate = rate
        d.mChannelsPerFrame = UInt32(channels)
        switch self {
        case .wav, .aiff:
            d.mFormatID = kAudioFormatLinearPCM
            d.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
            if self == .aiff { d.mFormatFlags |= kAudioFormatFlagIsBigEndian }
            d.mBitsPerChannel = UInt32(bits)
            d.mBytesPerFrame = UInt32(channels * bits / 8)
            d.mBytesPerPacket = d.mBytesPerFrame
            d.mFramesPerPacket = 1
        case .alac, .flac:
            d.mFormatID = self == .alac ? kAudioFormatAppleLossless : kAudioFormatFLAC
            d.mFormatFlags = bits == 16 ? 1 : 3
            d.mFramesPerPacket = 4096
        }
        return d
    }
}

/// Deterministic noise including the extreme codes, left-justified in Int32.
func noise(frames: Int, channels: Int, bits: Int) -> [Int32] {
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    let mask = Int32(-1) << (32 - bits)
    var out = (0..<frames * channels).map { _ -> Int32 in
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Int32(truncatingIfNeeded: state >> 32) & mask
    }
    out[0] = Int32.min; out[1] = Int32.max & mask; out[2] = 0; out[3] = mask
    return out
}

func writeFixture(_ samples: [Int32], as container: Container, rate: Double, bits: Int, channels: Int) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(UUID().uuidString).\(container.ext)")
    var fileFormat = container.description(rate: rate, bits: bits, channels: channels)
    var ref: ExtAudioFileRef?
    var status = ExtAudioFileCreateWithURL(url as CFURL, container.fileType, &fileFormat, nil,
                                           AudioFileFlags.eraseFile.rawValue, &ref)
    guard status == noErr, let file = ref else { throw FixtureError(what: "create", status: status) }
    defer { ExtAudioFileDispose(file) }

    var client = AudioStreamBasicDescription(
        mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
        mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
    status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                     UInt32(MemoryLayout.size(ofValue: client)), &client)
    guard status == noErr else { throw FixtureError(what: "client format", status: status) }

    var data = samples
    status = data.withUnsafeMutableBytes { raw in
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
            mNumberChannels: UInt32(channels), mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
        return ExtAudioFileWrite(file, UInt32(samples.count / channels), &list)
    }
    guard status == noErr else { throw FixtureError(what: "write", status: status) }
    return url
}
