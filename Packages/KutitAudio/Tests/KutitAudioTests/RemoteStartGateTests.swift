import KutitAudio
import Testing

@Test func remoteStartIsBlockedRightAfterADeviceIsAdded() {
    var gate = RemoteStartGate(quietPeriod: 2)
    #expect(gate.allowsStart(at: 10))
    gate.deviceAdded(at: 10)
    #expect(!gate.allowsStart(at: 11.9))
    #expect(gate.allowsStart(at: 12))
}
