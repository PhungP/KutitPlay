import Foundation
import Testing
@testable import KutitCore

private func makeQueue(_ count: Int, start: Int = 0) -> PlaybackQueue {
    var queue = PlaybackQueue()
    queue.replace(with: (0..<count).map { Track(url: URL(fileURLWithPath: "/t/\($0).wav")) }, startingAt: start)
    return queue
}

@Test func stopsAtEndWhenRepeatIsOff() {
    var queue = makeQueue(2)
    #expect(queue.advance(automatic: true)?.title == "1")
    #expect(queue.advance(automatic: true) == nil)
    #expect(queue.current?.title == "1")
}

@Test func repeatOneOnlyReplaysOnAutomaticAdvance() {
    var queue = makeQueue(3)
    queue.repeatMode = .one
    #expect(queue.advance(automatic: true)?.title == "0")
    #expect(queue.advance(automatic: false)?.title == "1")
}

@Test func repeatAllWrapsBothWays() {
    var queue = makeQueue(2)
    queue.repeatMode = .all
    #expect(queue.goBack()?.title == "1")
    #expect(queue.advance(automatic: true)?.title == "0")
}

@Test func shuffleKeepsCurrentTrackAndVisitsEachOnce() {
    var queue = makeQueue(8, start: 5)
    queue.setShuffled(true)
    #expect(queue.current?.title == "5")
    var seen: Set<String> = ["5"]
    while let next = queue.advance(automatic: true) { seen.insert(next.title) }
    #expect(seen.count == 8)
    let last = queue.current
    queue.setShuffled(false)
    #expect(queue.current == last)
}

@Test func emptyQueueIsSafe() {
    var queue = PlaybackQueue()
    queue.setShuffled(true)
    #expect(queue.advance(automatic: true) == nil)
    #expect(queue.goBack() == nil)
}

@Test func jumpSelectsFromPlayOrder() {
    var queue = makeQueue(5, start: 2)
    queue.setShuffled(true)
    let third = queue.ordered[3]
    #expect(queue.jump(to: 3) == third)
    #expect(queue.current == third)
    #expect(queue.jump(to: 9) == nil)
    #expect(queue.current == third)
}
