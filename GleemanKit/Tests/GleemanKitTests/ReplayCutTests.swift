import Foundation
import Testing
@testable import GleemanKit

@Suite struct ReplayCutTests {
    private func file(_ seconds: Double) -> BookFile { BookFile(name: "\(seconds).m4a", duration: seconds, fingerprint: "\(seconds)") }

    @Test func startsInAPause() {
        let cut = replayCut(100...160, pauses: [99.6...99.9, 160.0...160.4], files: [file(600)], music: false)
        #expect(cut.pieces.count == 1)
        #expect((99.6...99.9).contains(cut.pieces[0].from))
        #expect((160.0...160.4).contains(cut.pieces[0].to))
        #expect((99.6...99.9).contains(cut.start))
        #expect((160.0...160.4).contains(cut.end))
        // The fades stay inside the pause: 40 ms in, 120 ms out at most.
        #expect(cut.fadeIn <= 0.04 && cut.fadeIn > 0)
        #expect(cut.fadeOut <= 0.12 && cut.fadeOut > 0)
        #expect(abs(cut.length - (cut.end - cut.start)) < 1e-9)
    }

    @Test func endsNoLaterThanTwoSecondsPastThePlace() {
        // A pause long after the place is not used, and one well before the place is not either.
        let cut = replayCut(100...160, pauses: [150...151, 163...164], files: [file(600)], music: false)
        #expect(cut.end >= 159.8 && cut.end <= 162)
        #expect(cut.start <= 100.5)
    }

    @Test func noPauseCutsAtTheRange() {
        let cut = replayCut(100...160, pauses: [], files: [file(600)], music: false)
        #expect(cut.pieces == [ReplayCut.Piece(file: 0, from: 100, to: 160)])
    }

    @Test func replayAcrossTwoFiles() {
        let cut = replayCut(100...160, pauses: [], files: [file(120), file(300)], music: false)
        #expect(cut.pieces.count == 2)
        #expect(cut.pieces[0].file == 0 && abs(cut.pieces[0].from - 100) < 0.5 && cut.pieces[0].to == 120)
        #expect(cut.pieces[1].file == 1 && cut.pieces[1].from == 0 && abs(cut.pieces[1].to - 40) < 0.5)
    }

    @Test func musicFades() {
        let cut = replayCut(100...160, pauses: [99.6...99.9, 160.0...160.4], files: [file(600)], music: true)
        #expect(cut.fadeIn == 0.3)
        #expect(cut.fadeOut == 1.5)
    }

    @Test func replayLeavesThePlace() {
        var state = ReplayState(place: 160)
        state.start()
        #expect(state.playing)
        #expect(state.finish() == 160)
        #expect(!state.playing)
        state.start()
        #expect(state.stop() == 160)
        #expect(state.place == 160)
    }
}
