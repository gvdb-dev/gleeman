import Foundation
import Testing
@testable import GleemanKit

@Suite struct ListenedTests {
    @Test func stretchesMerge() {
        var listened = Listened()
        listened.add(from: 0, to: 100)
        listened.add(from: 90, to: 200)
        #expect(listened.stretches == [0...200])
    }

    @Test func skippedStretchIsNotListened() {
        var listened = Listened()
        listened.add(from: 0, to: 100)
        listened.add(from: 500, to: 600)
        #expect(listened.contains(300) == false)
        #expect(listened.contains(50))
        #expect(listened.contains(550))
    }

    @Test func upToCuts() {
        var listened = Listened()
        listened.add(from: 0, to: 200)
        listened.add(from: 500, to: 600)
        #expect(listened.upTo(550) == [0...200, 500...550])
        #expect(listened.upTo(300) == [0...200])
    }

    @Test func firstOpenCountsWhatCameBefore() {
        var listened = Listened()
        listened.firstOpen(at: 3600)
        #expect(listened.stretches == [0...3600])
        listened.firstOpen(at: 7200)
        #expect(listened.stretches == [0...3600])
    }

    @Test func roundTrip() throws {
        var listened = Listened()
        listened.add(from: 10, to: 20)
        listened.add(from: 40, to: 60)
        let url = try emptyFolder().appending(path: Listened.fileName)
        try listened.write(to: url)
        #expect(Listened.read(url) == listened)
    }
}

@Suite struct ListeningStretchTests {
    @Test func aRunOfTicksAddsThePlayedSpan() {
        var run = ListeningStretch()
        var listened = Listened()
        run.begin(at: 100)
        for time in [100.5, 101.0, 101.5, 102.0] {
            if let span = run.reached(time, speed: 1) { listened.add(from: span.lowerBound, to: span.upperBound) }
        }
        #expect(listened.stretches == [100...102])
    }

    @Test func aStaleTimeAfterABackwardJumpAddsNothing() {
        var run = ListeningStretch()
        run.begin(at: 1000)
        #expect(run.reached(1000.5, speed: 1) == 1000...1000.5)
        run.begin(at: 50)
        #expect(run.reached(1001, speed: 1) == nil)
        #expect(run.reached(50.5, speed: 1) == nil)
        #expect(run.reached(51, speed: 1) == 50.5...51)
    }

    @Test func aForwardGapRestartsWithoutAdding() {
        var run = ListeningStretch()
        run.begin(at: 10)
        #expect(run.reached(10.5, speed: 1) == 10...10.5)
        #expect(run.reached(300, speed: 1) == nil)
        #expect(run.reached(300.5, speed: 1) == 300...300.5)
    }

    @Test func theStepScalesWithSpeed() {
        var slow = ListeningStretch(), fast = ListeningStretch()
        slow.begin(at: 0)
        fast.begin(at: 0)
        #expect(slow.reached(2.5, speed: 1) == nil)
        #expect(fast.reached(2.5, speed: 2) == 0...2.5)
    }

    @Test func endingCountsTheLastStepOnly() {
        var run = ListeningStretch()
        run.begin(at: 5)
        #expect(run.end(at: 5, speed: 1) == nil)
        #expect(run.last == nil)
        #expect(run.reached(6, speed: 1) == nil)
    }
}
