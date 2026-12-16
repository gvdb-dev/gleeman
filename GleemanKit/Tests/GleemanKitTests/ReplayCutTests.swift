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

    @Test func aPauseStartingLateIsNotUsed() {
        // Nothing after the place plays: a pause starting more than 0.3 s past the place is not the end.
        let cut = replayCut(100...160, pauses: [161.0...161.4], files: [file(600)], music: false)
        #expect(cut.end <= 160.3)
        let music = replayCut(100...160, pauses: [161.0...161.4], files: [file(600)], music: true)
        #expect(music.end <= 160.3)
    }

    @Test func aPauseStartingByThePlaceMayRunOn() {
        // A pause that starts by 0.3 s past the place is cut in its middle, even when that is later.
        let cut = replayCut(100...160, pauses: [160.2...161.0], files: [file(600)], music: false)
        #expect(abs(cut.end - 160.6) < 1e-9)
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
        // Wide pauses: the fade in runs over up to 0.3 s of pause before the start cut, the fade out from 0.3 s before the
        // end cut over up to 1.5 s of pause after it, so no word before the place fades and no unheard word plays.
        let cut = replayCut(100...160, pauses: [98.0...100.2, 160.0...163.0], files: [file(600)], music: true)
        #expect(abs(cut.fadeIn - 0.3) < 1e-9)
        #expect(abs(cut.start - (99.7 - 0.3)) < 1e-9)
        // The end cut is the middle of 160.0...162.0 (the window ends 2 s past the place): 161; the tail is 1 s of pause.
        #expect(abs(cut.end - 162) < 1e-9)
        #expect(abs(cut.fadeOut - 1.3) < 1e-9)
        #expect(cut.end - cut.fadeOut >= 160 - 0.3)
        #expect(cut.end <= 162)
    }

    @Test func musicWithoutRoomHasNoLeadIn() {
        // The quietest 20 ms stands in for a pause: no room, so no lead-in, and the fade out ends at the cut.
        let cut = replayCut(100...160, pauses: [99.99...100.01, 160.09...160.11], files: [file(600)], music: true)
        #expect(abs(cut.start - 100) < 0.02)
        #expect(cut.fadeIn < 0.011)
        #expect(cut.end <= 160.11 + 1e-9)
        #expect(cut.end - cut.fadeOut >= 160 - 0.3)
    }

    @Test func musicFadeNeverReachesBeforeThePlace() {
        // An end cut just before the place still fades no earlier than 0.3 s before the place.
        let cut = replayCut(100...160, pauses: [159.8...159.81], files: [file(600)], music: true)
        #expect(cut.end - cut.fadeOut >= 160 - 0.3 - 1e-9)
    }

    @Test func musicWithNoRoomBeforeStillFadesIn() {
        // No pause at all, or a stretch's start that cannot be reached back past: a short fade forward from the start.
        let bare = replayCut(100...160, pauses: [], files: [file(600)], music: true)
        #expect(bare.fadeIn >= 0.005)
        #expect(bare.start == 100)
        let kept = replayCut(100...160, pauses: [99.0...100.4], files: [file(600)], music: true, startsAStretch: true)
        #expect(kept.fadeIn >= 0.005)
        #expect(kept.start >= 100)
    }

    @Test func startOfAStretchIsKept() {
        // What came before the stretch was not listened to, so the cut never starts before it.
        let cut = replayCut(100...160, pauses: [99.6...99.9], files: [file(600)], music: false, startsAStretch: true)
        #expect(cut.start == 100)
        let music = replayCut(100...160, pauses: [99.0...100.4], files: [file(600)], music: true, startsAStretch: true)
        #expect(music.start >= 100)
    }

    @Test func quietestFindsTheDipInATone() throws {
        let url = try makeTone(seconds: 2, in: try emptyFolder())
        // Away from the file's ends, where the encoder may soften the tone.
        var (samples, rate) = try readSamples(url, from: 0.2, to: 1.8)
        for i in Int(0.385 * rate)..<Int(0.415 * rate) { samples[i] = 0 }
        #expect(abs(quietest(samples, rate: rate) - 0.4) < 0.015)
    }

    @Test func aLatePauseInTheAudioFallsBackToThePlace() throws {
        // A real pause from 1.0 to 1.4 s past the place and none before: the end is the quietest moment by place + 0.3.
        let url = try makeTone(seconds: 3, in: try emptyFolder())
        var (samples, rate) = try readSamples(url, from: 0.3, to: 2.5)
        let place = 100.2, offset = place - 0.2
        for i in Int(1.2 * rate)..<Int(1.6 * rate) { samples[i] = 0 }
        let found = replayPauses(in: samples, rate: rate, offset: offset, speech: nil, latest: place + 0.3)
        #expect(!found.isEmpty)
        let cut = replayCut((place - 60)...place, pauses: found, files: [file(600)], music: false)
        #expect(cut.end <= place + 0.3 + 1e-9)
    }

    @Test func fallbackEndIsNotPastThePlace() throws {
        // A tone with no pause and its quietest moment 1 s past the place: the end is looked for no later than 0.3 s past it.
        let url = try makeTone(seconds: 3, in: try emptyFolder())
        var (samples, rate) = try readSamples(url, from: 0.3, to: 2.5)
        for i in Int(1.185 * rate)..<Int(1.215 * rate) { samples[i] = 0 }
        let place = 100.2, offset = place - 0.2
        let found = replayPauses(in: samples, rate: rate, offset: offset, speech: nil, latest: place + 0.3)
        #expect(found.count == 1)
        #expect(found.allSatisfy { $0.upperBound <= place + 0.3 + 1e-9 && $0.lowerBound >= offset })
        // At the start there is no limit: the dip is found.
        let start = replayPauses(in: samples, rate: rate, offset: offset, speech: nil, latest: nil)
        #expect(start.count == 1 && abs((start[0].lowerBound + start[0].upperBound) / 2 - (offset + 1.2)) < 0.015)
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
