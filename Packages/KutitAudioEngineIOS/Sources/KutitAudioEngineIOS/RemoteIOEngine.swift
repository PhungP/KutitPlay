#if os(iOS)
import AudioToolbox
import CKutitRing
import Foundation
import KutitAudio

public enum EngineError: Error {
    case audioUnit(String, OSStatus)
    case nothingLoaded
}

/// File → TrackStream (decoder and ring buffer) → RemoteIO. No gain, EQ or resampling in the app.
/// All state is confined to `queue`; the render callback only touches the ring.
public final class RemoteIOEngine: PlaybackEngine, @unchecked Sendable {
    private let queue = DispatchQueue(label: "kutit.engine", qos: .userInitiated)
    private var handler: (@Sendable (PlaybackEvent) -> Void)?
    private var session: AudioSessionCoordinator!
    private var stream: TrackStream?
    private var unit: AudioUnit?
    private var feeder: DispatchSourceTimer?

    public init() {
        session = AudioSessionCoordinator { [weak self] reason in
            guard let self else { return }
            queue.async {
                guard self.unit != nil else { return }
                self.haltOutput()
                self.reportAdvance()
                self.handler?(.paused(reason))
            }
        }
    }

    // The unit must be gone before the ring it reads from is released.
    deinit { haltOutput() }

    public func setEventHandler(_ handler: @escaping @Sendable (PlaybackEvent) -> Void) {
        queue.sync { self.handler = handler }
    }

    public func prepare(_ url: URL) throws -> SourceFormat {
        try queue.sync {
            unload()
            let stream = try TrackStream(url: url)
            self.stream = stream
            return stream.format
        }
    }

    public func setNext(_ url: URL?) {
        queue.sync {
            guard let stream, stream.setNext(url) else { return }
            // The wrong track is already buffered: build the buffer again from here.
            do {
                try restart(at: stream.position)
            } catch {
                haltOutput()
                handler?(.failed("\(error)"))
            }
        }
    }

    public func play() throws {
        try queue.sync {
            guard let stream else { throw EngineError.nothingLoaded }
            guard unit == nil else { return }
            try session.activate(preferredSampleRate: stream.format.sampleRate)
            try stream.fill()
            try startOutput(rate: stream.format.sampleRate, ring: stream.ring)
            startFeeder()
        }
    }

    public func pause() {
        queue.sync {
            haltOutput()
            reportAdvance()
        }
    }

    public func stop() {
        queue.sync { unload() }
    }

    public func seek(to seconds: Double) throws {
        try queue.sync {
            guard stream != nil else { throw EngineError.nothingLoaded }
            try restart(at: seconds)
        }
    }

    public var position: Double {
        queue.sync { stream?.position ?? 0 }
    }

    public var outputInfo: OutputInfo? {
        queue.sync {
            guard unit != nil, let stream, let output = session.output else { return nil }
            return OutputInfo(sampleRate: session.sampleRate, routeName: output.name,
                              portType: output.port, underruns: stream.ring.underruns)
        }
    }

    // MARK: - On `queue`

    /// Refills the ring from `seconds`, keeping the playing state.
    private func restart(at seconds: Double) throws {
        guard let stream else { return }
        let wasPlaying = unit != nil
        haltOutput()
        try stream.seek(to: seconds)
        try stream.fill()
        if wasPlaying {
            try startOutput(rate: stream.format.sampleRate, ring: stream.ring)
            startFeeder()
        }
    }

    private func reportAdvance() {
        if let advance = stream?.advance() { handler?(.advanced(advance)) }
    }

    private func startFeeder() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // The ring holds 1.5 s, so a relaxed timer is enough and wakes the processor less.
        timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.feed() }
        feeder = timer
        timer.resume()
    }

    private func feed() {
        guard unit != nil, let stream else { return }
        do {
            try stream.fill()
        } catch {
            haltOutput()
            handler?(.failed("\(error)"))
            return
        }
        reportAdvance()
        if stream.isFinished {
            haltOutput()
            handler?(.finished(stream.url))
        }
    }

    private func startOutput(rate: Double, ring: RingBuffer) throws {
        func check(_ status: OSStatus, _ what: String) throws {
            if status != noErr { throw EngineError.audioUnit(what, status) }
        }
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_RemoteIO,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw EngineError.audioUnit("find", -1)
        }
        var created: AudioUnit?
        try check(AudioComponentInstanceNew(component, &created), "new")
        let au = created!
        var started = false
        defer { if !started { AudioComponentInstanceDispose(au) } }

        var format = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0,
                                       &format, UInt32(MemoryLayout.size(ofValue: format))), "format")
        // The system asks for larger slices while the screen is locked.
        var maximumFrames: UInt32 = 4096
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0,
                                       &maximumFrames, UInt32(MemoryLayout.size(ofValue: maximumFrames))), "slice")
        // `ring` outlives the unit: the unit is always disposed before the ring is released.
        var callback = AURenderCallbackStruct(
            inputProc: { context, _, _, _, frames, list in
                guard let data = list?.pointee.mBuffers.mData else { return noErr }
                _ = kp_ring_read(OpaquePointer(context), data.assumingMemoryBound(to: Int32.self), frames)
                return noErr
            },
            inputProcRefCon: UnsafeMutableRawPointer(ring.raw))
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                       &callback, UInt32(MemoryLayout.size(ofValue: callback))), "callback")
        try check(AudioUnitInitialize(au), "initialize")
        try check(AudioOutputUnitStart(au), "start")
        unit = au
        started = true
    }

    /// Stops and disposes the unit. The ring keeps its content, so playback can continue.
    private func haltOutput() {
        feeder?.cancel()
        feeder = nil
        if let au = unit {
            AudioOutputUnitStop(au)
            AudioComponentInstanceDispose(au)
            unit = nil
        }
    }

    private func unload() {
        haltOutput()
        stream = nil
    }
}
#endif
