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
