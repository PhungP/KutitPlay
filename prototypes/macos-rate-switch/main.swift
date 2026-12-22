// Core Audio spike: can an app take exclusive (hog) access to a USB output and change its sample rate?
// Plays no audio. Restores the original rate and releases hog mode before exiting.
// Run:  swiftc main.swift -o /tmp-dir/rate-switch && /tmp-dir/rate-switch "SMSL" [seconds-per-rate]

import CoreAudio
import Foundation

func address(_ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func get<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
    var a = addr, value = initial, size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutableBytes(of: &value) {
        AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0.baseAddress!)
    }
    return status == noErr ? value : nil
}

func set<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ value: T) -> OSStatus {
    var a = addr, v = value
    return withUnsafeBytes(of: &v) {
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32($0.count), $0.baseAddress!)
    }
}

func devices() -> [AudioObjectID] {
    var a = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}

func name(_ id: AudioObjectID) -> String {
    (get(id, address(kAudioObjectPropertyName), Unmanaged<CFString>?.none) ?? nil)?.takeRetainedValue() as String? ?? "?"
}

guard CommandLine.arguments.count >= 2 else { print("usage: rate-switch <name-substring> [seconds]"); exit(2) }
let wanted = CommandLine.arguments[1]
let hold = CommandLine.arguments.count > 2 ? Double(CommandLine.arguments[2]) ?? 2 : 2

// USB only, so the built-in speakers can never be taken over by a typo.
guard let device = devices().first(where: {
    name($0).localizedCaseInsensitiveContains(wanted)
        && get($0, address(kAudioDevicePropertyTransportType), UInt32(0)) == kAudioDeviceTransportTypeUSB
}) else { print("no USB device matching \(wanted)"); exit(1) }

let rateAddress = address(kAudioDevicePropertyNominalSampleRate)
let hogAddress = address(kAudioDevicePropertyHogMode)
guard let original = get(device, rateAddress, Float64(0)) else { print("cannot read rate"); exit(1) }
print("device: \(name(device)), original rate \(Int(original))")

let me = getpid()
let hogStatus = set(device, hogAddress, me)
let owner = get(device, hogAddress, pid_t(-1)) ?? -1
print("hog mode: status \(hogStatus), owner is this process: \(owner == me)")

for rate: Float64 in [44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000] {
    let status = set(device, rateAddress, rate)
    Thread.sleep(forTimeInterval: hold)
    let actual = get(device, rateAddress, Float64(0)) ?? 0
    print("requested \(Int(rate))  status \(status)  read back \(Int(actual))  \(actual == rate ? "matched" : "MISMATCH")")
}

_ = set(device, rateAddress, original)
Thread.sleep(forTimeInterval: 1)
if owner == me { _ = set(device, hogAddress, pid_t(-1)) }
print("restored rate \(Int(get(device, rateAddress, Float64(0)) ?? 0)), hog owner \(get(device, hogAddress, pid_t(0)) ?? 0)")
