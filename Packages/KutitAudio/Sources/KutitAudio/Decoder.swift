import AudioToolbox
import Foundation

public struct SourceFormat: Sendable, Equatable {
    public let sampleRate: Double
    public let channels: Int
    /// Integer bit depth; nil for floating-point PCM and lossy codecs.
    public let integerBits: Int?
    public let isLossless: Bool
    public let totalFrames: Int64

    public init(sampleRate: Double, channels: Int, integerBits: Int?, isLossless: Bool, totalFrames: Int64) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.integerBits = integerBits
        self.isLossless = isLossless
        self.totalFrames = totalFrames
    }

    public var duration: Double { sampleRate > 0 ? Double(totalFrames) / sampleRate : 0 }
}

public enum DecoderError: LocalizedError, Equatable {
    case cannotOpen(OSStatus)
    case unsupportedChannels(Int)
    case readFailed(OSStatus)

    /// Shown to the user. The system's error number is kept, to report a problem by.
    public var errorDescription: String? {
        switch self {
        case .cannotOpen(let status):
            String(localized: "Không mở được file. File có thể bị hỏng, không còn ở chỗ cũ hoặc thuộc định dạng chưa hỗ trợ (mã \(String(status))).")
        case .unsupportedChannels(let count):
            String(localized: "File có \(count) kênh. App mới phát được file 1 hoặc 2 kênh.")
        case .readFailed(let status):
            String(localized: "Đọc file bị lỗi giữa chừng (mã \(String(status))).")
        }
    }
}

/// Decodes a file to interleaved stereo Int32, left-justified, at the file's own sample rate.
/// The app never resamples or applies gain here. Not thread-safe.
public final class PCMDecoder {
    public let format: SourceFormat
    private let file: ExtAudioFileRef
    private var mono: [Int32] = []
    private let source: (any ByteSource)?
    /// Set for a streamed file, which is opened through callbacks.
    private let audioFile: AudioFileID?
    private let box: Unmanaged<SourceBox>?

    private final class SourceBox {
        let source: any ByteSource
        init(_ source: any ByteSource) { self.source = source }
    }

    /// False while a streamed file has nothing buffered ahead.
    public var isReady: Bool { source?.isReady ?? true }

    public convenience init(url: URL) throws {
        var ref: ExtAudioFileRef?
        let status = ExtAudioFileOpenURL(url as CFURL, &ref)
        guard status == noErr, let file = ref else { throw DecoderError.cannotOpen(status) }
        try self.init(file: file, source: nil, audioFile: nil, box: nil)
    }

    /// Reads through `source` instead of the file system; the decoding is the same.
    public convenience init(source: any ByteSource, fileExtension: String) throws {
        let types: [String: AudioFileTypeID] = [
            "wav": kAudioFileWAVEType, "aif": kAudioFileAIFFType, "aiff": kAudioFileAIFFType,
            "m4a": kAudioFileM4AType, "flac": kAudioFileFLACType, "mp3": kAudioFileMP3Type,
            "aac": kAudioFileAAC_ADTSType,
        ]
        let box = Unmanaged.passRetained(SourceBox(source))
        var audioFile: AudioFileID?
        var status = AudioFileOpenWithCallbacks(box.toOpaque(), { context, position, count, buffer, actual in
            let source = Unmanaged<SourceBox>.fromOpaque(context).takeUnretainedValue().source
            guard let copied = source.read(at: position, into: buffer, count: Int(count)) else {
                actual.pointee = 0
                return kAudioFileUnspecifiedError
            }
            actual.pointee = UInt32(copied)
            return noErr
        }, nil, { context in
            Unmanaged<SourceBox>.fromOpaque(context).takeUnretainedValue().source.size
        }, nil, types[fileExtension.lowercased()] ?? 0, &audioFile)
        var file: ExtAudioFileRef?
        if status == noErr, let audioFile { status = ExtAudioFileWrapAudioFileID(audioFile, false, &file) }
        guard status == noErr, let file else {
            if let audioFile { AudioFileClose(audioFile) }
            box.release()
            throw DecoderError.cannotOpen(status)
        }
        try self.init(file: file, source: source, audioFile: audioFile, box: box)
    }

    private init(file: ExtAudioFileRef, source: (any ByteSource)?, audioFile: AudioFileID?,
                 box: Unmanaged<SourceBox>?) throws {
        var keep = false
        defer {
            if !keep {
                ExtAudioFileDispose(file)
                if let audioFile { AudioFileClose(audioFile) }
                box?.release()
            }
        }
        var status = noErr

        var input = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &input)
        guard status == noErr else { throw DecoderError.cannotOpen(status) }
        let channels = Int(input.mChannelsPerFrame)
        guard channels == 1 || channels == 2 else { throw DecoderError.unsupportedChannels(channels) }

        var client = AudioStreamBasicDescription(
            mSampleRate: input.mSampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * channels), mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32, mReserved: 0)
        status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, size, &client)
        guard status == noErr else { throw DecoderError.cannotOpen(status) }

        var frames: Int64 = 0
        var framesSize = UInt32(MemoryLayout<Int64>.size)
        status = ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &framesSize, &frames)
        guard status == noErr else { throw DecoderError.cannotOpen(status) }

        let (bits, lossless) = Self.depth(of: input)
        format = SourceFormat(sampleRate: input.mSampleRate, channels: channels,
                              integerBits: bits, isLossless: lossless, totalFrames: frames)
        self.file = file
        self.source = source
        self.audioFile = audioFile
        self.box = box
        keep = true
    }

    deinit {
        ExtAudioFileDispose(file)
        if let audioFile { AudioFileClose(audioFile) }
        box?.release()
    }

    private static func depth(of f: AudioStreamBasicDescription) -> (Int?, Bool) {
        switch f.mFormatID {
        case kAudioFormatLinearPCM:
            let isFloat = f.mFormatFlags & kAudioFormatFlagIsFloat != 0
            return (isFloat ? nil : Int(f.mBitsPerChannel), true)
        case kAudioFormatAppleLossless, kAudioFormatFLAC:
            // Both report the source depth in the format flags.
            let table: [AudioFormatFlags: Int] = [1: 16, 2: 20, 3: 24, 4: 32]
            return (table[f.mFormatFlags], true)
        default:
            return (nil, false)
        }
    }

    /// Reads up to `frames` stereo frames into `buffer` (room for `frames * 2`). Returns 0 at the end.
    public func read(into buffer: UnsafeMutablePointer<Int32>, frames: Int) throws -> Int {
        if format.channels == 2 { return try readNative(buffer, frames) }
        if mono.count < frames { mono = [Int32](repeating: 0, count: frames) }
        let n = try mono.withUnsafeMutableBufferPointer { try readNative($0.baseAddress!, frames) }
        for i in 0..<n {
            buffer[2 * i] = mono[i]
            buffer[2 * i + 1] = mono[i]
        }
        return n
    }

    private func readNative(_ buffer: UnsafeMutablePointer<Int32>, _ frames: Int) throws -> Int {
        var count = UInt32(frames)
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
            mNumberChannels: UInt32(format.channels),
            mDataByteSize: UInt32(frames * format.channels * 4),
            mData: UnsafeMutableRawPointer(buffer)))
        let status = ExtAudioFileRead(file, &count, &list)
        guard status == noErr else { throw DecoderError.readFailed(status) }
        return Int(count)
    }

    public func seek(toFrame frame: Int64) throws {
        let status = ExtAudioFileSeek(file, max(0, min(frame, format.totalFrames)))
        guard status == noErr else { throw DecoderError.readFailed(status) }
    }
}
