// Read-only Core Audio probe (Phase 0): lists output devices, their sample rates,
// physical formats and hog-mode owner. Changes nothing on the system.
// Run:  swiftc main.swift -o /tmp-dir/devprobe && /tmp-dir/devprobe

import CoreAudio
import Foundation

func address(_ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func array<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _: T.Type) -> [T] {
    var a = addr
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    let p = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
    defer { p.deallocate() }
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, p) == noErr else { return [] }
    return Array(UnsafeBufferPointer(start: p.bindMemory(to: T.self, capacity: Int(size) / MemoryLayout<T>.stride),
                                     count: Int(size) / MemoryLayout<T>.stride))
}

func name(_ id: AudioObjectID) -> String {
    var a = address(kAudioObjectPropertyName)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let v = value else { return "?" }
    return v.takeRetainedValue() as String
}

func fourCC(_ v: UInt32) -> String {
    String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) }, encoding: .ascii) ?? "\(v)"
}

let out = kAudioDevicePropertyScopeOutput
for dev in array(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDevices), AudioObjectID.self) {
    let streams = array(dev, address(kAudioDevicePropertyStreams, out), AudioStreamID.self)
    if streams.isEmpty { continue }
    let transport = array(dev, address(kAudioDevicePropertyTransportType), UInt32.self).first ?? 0
    let rate = array(dev, address(kAudioDevicePropertyNominalSampleRate), Float64.self).first ?? 0
    let hog = array(dev, address(kAudioDevicePropertyHogMode), pid_t.self).first ?? -1
    print("\n\(name(dev))  [transport \(fourCC(transport))]  nominal \(rate) Hz  hog-pid \(hog)")
    let rates = array(dev, address(kAudioDevicePropertyAvailableNominalSampleRates), AudioValueRange.self)
    print("  rates: \(rates.map { String(Int($0.mMinimum)) }.joined(separator: ", "))")
    for s in streams {
        let formats = array(s, address(kAudioStreamPropertyAvailablePhysicalFormats), AudioStreamRangedDescription.self)
        let summary = Set(formats.map { r -> String in
            let f = r.mFormat
            let kind = f.mFormatFlags & kAudioFormatFlagIsFloat != 0 ? "float" : "int"
            let mix = f.mFormatFlags & kAudioFormatFlagIsNonMixable != 0 ? " non-mixable" : ""
            return "\(f.mBitsPerChannel)-bit \(kind) \(f.mChannelsPerFrame)ch\(mix)"
        })
        print("  physical formats: \(summary.sorted().joined(separator: "; "))")
    }
}
