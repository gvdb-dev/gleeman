import Foundation
import Testing
@testable import GleemanKit

/// Synthetic books only: made-up words.
private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func words(_ sentences: [String], from start: Double = 0) -> [TimedWord] {
    var out: [TimedWord] = [], t = start
    for sentence in sentences {
        for w in sentence.split(separator: " ") {
            out.append(TimedWord(text: String(w), start: t, end: t + 0.3))
            t += 0.4
        }
    }
    return out
}

private func listened(_ stretches: [ClosedRange<Double>]) -> Listened {
    var l = Listened()
    for s in stretches { l.add(from: s.lowerBound, to: s.upperBound) }
    return l
}

@Suite struct ComebackTests {
    @Test func aCardPutAwayStaysAwayForTheBreak() {
        let book = UUID()
        var d = CardDismissals()
        let paused = noon - 2 * 86_400
        #expect(!d.dismissed(book, pausedAt: paused))
        d.dismiss(book, now: noon)
        #expect(d.dismissed(book, pausedAt: paused))
        // Listening again and pausing starts a new break: the card may come back after it.
        #expect(!d.dismissed(book, pausedAt: noon + 3_600))
        #expect(!d.dismissed(UUID(), pausedAt: paused))
    }

    @Test func aDismissalAtThePauseCoversOnlyThatBreak() {
        // Played while the catch-up was being made, then paused again: the dismissal is recorded at the first pause.
        let book = UUID(), first = noon - 2 * 86_400
        var d = CardDismissals()
        d.dismiss(book, now: first)
        #expect(d.dismissed(book, pausedAt: first))
        // The pause after that play starts the next break, which is not put away.
        #expect(!d.dismissed(book, pausedAt: first + 30))
    }

    @Test func dismissalsSurviveSaving() throws {
        let book = UUID()
        var d = CardDismissals()
        d.dismiss(book, now: noon)
        let back = try JSONDecoder().decode(CardDismissals.self, from: JSONEncoder().encode(d))
        #expect(back == d)
        d.keep(only: [])
        #expect(d.at.isEmpty)
    }

    @Test func aPauseNotKnownIsNoBreak() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        #expect(comebackAway(pausedAt: .distantPast, now: now, playing: false) == nil)
        #expect(awayWords(comebackAway(pausedAt: .distantPast, now: now, playing: false)) == nil)
        #expect(abs((comebackAway(pausedAt: now - 3 * 86_400, now: now, playing: false) ?? 0) - 3 * 86_400) < 0.001)
        #expect(comebackAway(pausedAt: .distantPast, now: now, playing: true) == 0)
        // A clock moved back is no break, not a negative one.
        #expect(comebackAway(pausedAt: now + 60, now: now, playing: false) == 0)
    }

    @Test func daysAway() {
        #expect(awayWords(3_600) == nil)
        #expect(awayWords(86_400) == "1 day away")
        #expect(awayWords(3.5 * 86_400) == "3 days away")
        #expect(awayWords(12 * 86_400) == "12 days away")
    }

    @Test func aLongLineIsCutFromTheFront() {
        let line = "alpha bravo charlie delta echo foxtrot."
        #expect(cutFromFront(line) { _ in true } == line)
        #expect(cutFromFront(line) { $0.count <= 20 } == "\u{2026}delta echo foxtrot.")
        #expect(cutFromFront(line) { _ in false } == "\u{2026}foxtrot.")
    }

    @Test func hereShowsTheLastTwoSentences() {
        let w = words(["Alpha bravo charlie delta echo foxtrot golf.", "Hotel india juliet kilo lima mike.", "November oscar papa quebec romeo sierra."])
        let c = catchUp(story: nil, words: w, listened: listened([0...100]), place: 100, log: PlayLog(), chapters: [], away: 86_400, castOn: true)
        #expect(c.hereLines == ["Hotel india juliet kilo lima mike.", "November oscar papa quebec romeo sierra."])
        #expect(c.lastLines == ["November oscar papa quebec romeo sierra."])
        // Without a story, the scene replay starts with the first of them.
        let start = w.first { $0.text == "Hotel" }!.start
        #expect(c.sceneReplay == start...100)
    }

    @Test func sceneReplayStartsAtTheSceneWithinTheStretch() {
        let w = words(["Alpha bravo charlie delta echo foxtrot golf."], from: 100)
        let scenes = [Scene(start: 0, end: 60, people: [], lastLine: "", lastLineStart: 50), Scene(start: 90, end: 200, people: [], lastLine: "", lastLineStart: 150)]
        let story = Story(people: [], scenes: scenes, links: [], kind: .off, madeFrom: 0, music: false)
        let whole = catchUp(story: story, words: w, listened: listened([0...200]), place: 120, log: PlayLog(), chapters: [], away: 86_400, castOn: false)
        #expect(whole.sceneReplay == 90...120)
        // Listening began after the scene did: only what was heard is played.
        let late = catchUp(story: story, words: w, listened: listened([95...200]), place: 120, log: PlayLog(), chapters: [], away: 86_400, castOn: false)
        #expect(late.sceneReplay == 95...120)
        // Nothing heard at the place, nothing to replay.
        let none = catchUp(story: story, words: w, listened: listened([0...50]), place: 120, log: PlayLog(), chapters: [], away: 86_400, castOn: false)
        #expect(none.sceneReplay == nil)
    }
}
