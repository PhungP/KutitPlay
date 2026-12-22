import Foundation
import Testing
@testable import KutitAudio

@Test func keepsOrderAcrossThreadsAndWraps() async {
    let ring = RingBuffer(minimumFrames: 64)
    let total = 200_000
    let producer = Task.detached {
        var next = 0
        while next < total {
            let count = min(37, total - next)
            let block = (next..<next + count).flatMap { [Int32($0), Int32(-$0)] }
            next += block.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: count) }
            await Task.yield()
        }
    }
    var expected = 0
    var out = [Int32](repeating: 0, count: 2 * 50)
    while expected < total {
        let n = out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: 50) }
        for i in 0..<n {
            #expect(out[2 * i] == Int32(expected) && out[2 * i + 1] == Int32(-expected))
            expected += 1
        }
        await Task.yield()
    }
    await producer.value
    #expect(ring.framesRead == Int64(total))
}

@Test func shortReadIsSilencePaddedAndCounted() {
    let ring = RingBuffer(minimumFrames: 16)
    var out = [Int32](repeating: 7, count: 8)
    let one: [Int32] = [1, 2]
    _ = one.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 1) }
    #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: 4) } == 1)
    #expect(out == [1, 2, 0, 0, 0, 0, 0, 0])
    #expect(ring.underruns == 1)
    ring.markEnd()
    _ = out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: 4) }
    #expect(ring.underruns == 1)
}
