// iOS output probe (Phase 0). NOT YET COMPILED OR RUN: needs Xcode, a real iPhone/iPad and a USB DAC.
// Put this single file in a new SwiftUI "App" target (delete the template's App and ContentView),
// add Background Modes > Audio, then run on the device with the DAC attached.
//
// For each rate x backend it requests the rate, plays a quiet 1 kHz tone (-40 dBFS) and logs what
// the system REPORTS. Ground truth is the rate shown on the DAC itself: type it into your notes.
// A matching rate is not evidence of bit-perfect.

import AVFoundation
import AudioToolbox
import SwiftUI

@main
struct OutputProbeApp: App {
    var body: some Scene { WindowGroup { ProbeView() } }
}

struct ProbeView: View {
    @StateObject private var probe = Probe()
    private let rates: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]

    var body: some View {
        NavigationStack {
            VStack {
                Text("Turn the DAC / amplifier volume DOWN before testing.").font(.footnote).foregroundStyle(.orange)
                ForEach(["RemoteIO", "AVAudioEngine"], id: \.self) { backend in
                    Text(backend).font(.headline)
                    LazyVGrid(columns: Array(repeating: GridItem(), count: 3)) {
                        ForEach(rates, id: \.self) { rate in
                            Button("\(rate / 1000, specifier: "%g") kHz") { probe.run(backend: backend, rate: rate) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                Button("Stop") { probe.stop() }.buttonStyle(.borderedProminent)
                ScrollView { Text(probe.log).font(.system(.caption2, design: .monospaced)).textSelection(.enabled) }
                ShareLink("Export log", item: probe.log)
            }
            .padding()
        }
    }
}

/// Sine oscillator state owned by the render thread.
private final class Tone {
    var phase = 0.0
    var step = 0.0
    func next() -> Float {
        let v = Float(sin(phase)) * 0.01  // -40 dBFS
        phase += step
        if phase > 2 * .pi { phase -= 2 * .pi }
        return v
    }
}

final class Probe: ObservableObject {
    @Published var log = ""
    private var engine: AVAudioEngine?
    private var unit: AudioUnit?
    private let tone = Tone()
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        for name in [AVAudioSession.routeChangeNotification, AVAudioSession.interruptionNotification,
                     AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                self?.stop()  // never keep playing into a route that just changed
                self?.write("EVENT \(note.name.rawValue) \(note.userInfo ?? [:])")
                self?.snapshot()
            })
        }
        write("iOS \(UIDevice.current.systemVersion), \(UIDevice.current.model)")
    }

    private func write(_ line: String) {
        log += "\(Date().formatted(date: .omitted, time: .standard)) \(line)\n"
    }

    private func snapshot() {
        let s = AVAudioSession.sharedInstance()
        let outputs = s.currentRoute.outputs
            .map { "\($0.portType.rawValue):\($0.portName) ch=\($0.channels?.count ?? 0)" }
            .joined(separator: ", ")
        write("  route [\(outputs)] session.rate=\(s.sampleRate) preferred=\(s.preferredSampleRate) "
              + "io=\(s.ioBufferDuration) outCh=\(s.outputNumberOfChannels) vol=\(s.outputVolume)")
    }

    func run(backend: String, rate: Double) {
        stop()
        write("TEST \(backend) requested=\(rate)")
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            try session.setPreferredSampleRate(rate)
            try session.setActive(true)
            tone.step = 2 * .pi * 1000 / session.sampleRate
            if backend == "RemoteIO" { try startRemoteIO(rate: session.sampleRate) }
            else { try startEngine(rate: session.sampleRate) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.snapshot() }
        } catch {
            write("  ERROR \(error)")
        }
    }

    private func startEngine(rate: Double) throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let tone = self.tone
        let source = AVAudioSourceNode(format: format) { _, _, frames, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            for f in 0..<Int(frames) {
                let v = tone.next()
                for b in buffers { b.mData!.assumingMemoryBound(to: Float.self)[f] = v }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        try engine.start()
        self.engine = engine
        write("  engine.output=\(engine.outputNode.outputFormat(forBus: 0))")
    }

    private func startRemoteIO(rate: Double) throws {
        func check(_ status: OSStatus, _ what: String) throws {
            if status != noErr { throw NSError(domain: what, code: Int(status)) }
        }
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                             componentSubType: kAudioUnitSubType_RemoteIO,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        var created: AudioUnit?
        try check(AudioComponentInstanceNew(AudioComponentFindNext(nil, &desc)!, &created), "new")
        let au = created!
        unit = au
        var fmt = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, size), "format")
        var callback = AURenderCallbackStruct(
            inputProc: { ref, _, _, _, frames, list in
                let tone = Unmanaged<Tone>.fromOpaque(ref).takeUnretainedValue()
                let out = UnsafeMutableAudioBufferListPointer(list!)[0].mData!.assumingMemoryBound(to: Int32.self)
                for f in 0..<Int(frames) {
                    let v = Int32(Double(tone.next()) * 2_147_483_647)
                    out[2 * f] = v
                    out[2 * f + 1] = v
                }
                return noErr
            },
            inputProcRefCon: Unmanaged.passUnretained(tone).toOpaque())
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                       &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "callback")
        try check(AudioUnitInitialize(au), "initialize")
        try check(AudioOutputUnitStart(au), "start")
        var hardware = AudioStreamBasicDescription()
        var hwSize = size
        try check(AudioUnitGetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &hardware, &hwSize), "read hw")
        write("  remoteio.hw rate=\(hardware.mSampleRate) bits=\(hardware.mBitsPerChannel) flags=\(hardware.mFormatFlags)")
    }

    func stop() {
        engine?.stop()
        engine = nil
        if let au = unit {
            AudioOutputUnitStop(au)
            AudioComponentInstanceDispose(au)
            unit = nil
        }
    }
}
