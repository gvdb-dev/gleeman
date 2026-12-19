import Foundation
import Testing
@testable import GleemanKit

/// Synthetic books only: made-up words and made-up names. The one real line is the brief's own test sentence.
private let noon = Date(timeIntervalSinceReferenceDate: 800_000_000)

/// The words of some sentences, each word 0.3 s long and 0.1 s apart, from `start`.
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

/// One word a second from 0 to `end`, each named for its start ("t123"), a sentence every six words.
private func clock(to end: Int) -> [TimedWord] {
    (0..<end).map { (s: Int) -> TimedWord in
        let stop: String = s % 6 == 5 ? "." : ""
        return TimedWord(text: "t\(s)\(stop)", start: Double(s), end: Double(s) + 0.5)
    }
}

private func listened(_ stretches: [ClosedRange<Double>]) -> Listened {
    var l = Listened()
    for s in stretches { l.add(from: s.lowerBound, to: s.upperBound) }
    return l
}

/// A log whose last played stretch ran from `from` to `to`.
private func played(_ from: Double, _ to: Double) -> PlayLog {
    var log = PlayLog()
    log.started(at: from, now: noon, car: false)
    log.reached(to, now: noon + (to - from))
    log.stopped(at: to, now: noon + (to - from))
    return log
}

private func person(_ id: Int, _ name: String, _ mentions: [Double]) -> Person {
    Person(id: id, name: name, spellings: [name: mentions.count], mentions: mentions, narrator: false, narrated: [])
}

private func scene(_ start: Double, _ people: [Int], line: String? = nil) -> Scene {
    Scene(start: start, end: start + 40, people: people, lastLine: line ?? "Line of \(Int(start)).", lastLineStart: start + 35)
}

private func story(_ people: [Person], _ scenes: [Scene], _ links: [Link] = []) -> Story {
    Story(people: people, scenes: scenes, links: links, kind: .on, madeFrom: 0, music: false)
}

/// The numbers in "t123"-style words, and any other numbers, in these texts.
private func numbers(_ texts: [String]) -> [Int] {
    texts.flatMap { $0.split { !$0.isNumber }.compactMap { Int($0) } }
}

/// Every text a catch-up shows.
private func shown(_ c: CatchUp) -> [String] {
    var out: [String] = c.lastLines + c.lastPeople
    for cue in c.cues { out += [cue.line, cue.scene.lastLine] + cue.names }
    for change in c.changed {
        switch change {
        case .new(let n): out.append(n)
        case .back(let n, _): out.append(n)
        case .together(let a, let b): out += [a, b]
        }
    }
    return out
}

/// A book of 0 to 1,000 s: a scene every 50 s, Ana named throughout, Bo only from 450 to 700, Cy only after 600.
/// The clock's words with each person's name put before the word said at their mention ("BoGapAnat451"), as a transcript
/// has the names a story was made from.
private func clockWords(_ story: Story) -> [TimedWord] {
    var out = clock(to: 1000)
    for p in story.people {
        for t in p.mentions { out[Int(t)].text = p.name + out[Int(t)].text }
    }
    return out
}

private func clockStory() -> Story {
    let scenes = stride(from: 0.0, to: 1000, by: 50).map { s in
        Scene(start: s, end: s + 49.5, people: (450..<700).contains(s) ? [1, 2] : s >= 600 ? [1, 3] : [1],
              lastLine: "t\(Int(s) + 42) t\(Int(s) + 43) t\(Int(s) + 44) t\(Int(s) + 45) t\(Int(s) + 46) t\(Int(s) + 47).", lastLineStart: s + 42)
    }
    let ana = person(1, "Ana", stride(from: 1.0, to: 1000, by: 10).map { $0 })
    let bo = person(2, "BoGap", stride(from: 451.0, to: 700, by: 10).map { $0 })
    let cy = person(3, "CyLate", stride(from: 601.0, to: 1000, by: 10).map { $0 })
    return story([ana, bo, cy], scenes, [Link(a: 1, b: 2, scenes: [450, 500, 550]), Link(a: 1, b: 3, scenes: [600, 650, 700])])
}

/// Ten chapters of 100 s. The last session is 900 to 1,000. Ana was last named in chapter 5, Bo first in the session,
/// Cy in chapter 7 (only one whole chapter ago), and Bo and Di first share a scene in the session.
private func changesStory() -> (Story, [Chapter]) {
    let chapters = (0..<10).map { Chapter(title: "Chapter \($0 + 1)", start: Double($0) * 100) }
    let people = [person(1, "Ana", [550, 950]), person(2, "Bo", [920, 965]), person(3, "Cy", [200, 700, 950]), person(4, "Di", [100, 200, 850, 910, 960])]
    let scenes = [scene(100, [4]), scene(200, [3, 4]), scene(550, [1]), scene(700, [3]), scene(910, [2, 4]), scene(950, [1, 3, 4]), scene(960, [2, 4])]
    let links = [Link(a: 2, b: 4, scenes: [910, 960]), Link(a: 3, b: 4, scenes: [200, 950])]
    return (story(people, scenes, links), chapters)
}

@Suite struct CatchUpTests {
    @Test func lastLinesAreTheBooksOwn() {
        let line = "and he couldn't get both feet on it, despite help from Gerasimov."
        let w = words(["The cart stood in the lane by the gate.", line])
        let c = catchUp(story: nil, words: w, listened: listened([0...100]), place: 100, log: PlayLog(), chapters: [], away: 86_400, castOn: true)
        #expect(c.lastLines == [line])
    }

    @Test func shortLastLineTakesTwo() {
        let w = words(["Alpha bravo charlie delta echo foxtrot golf.", "Hotel india juliet kilo."])
        let c = catchUp(story: nil, words: w, listened: listened([0...100]), place: 100, log: PlayLog(), chapters: [], away: 86_400, castOn: true)
        #expect(c.lastLines == ["Alpha bravo charlie delta echo foxtrot golf.", "Hotel india juliet kilo."])
    }

    @Test func aLineCutByThePlaceIsNotTheLastLine() {
        let w = words(["Alpha bravo charlie delta echo foxtrot golf.", "Hotel india juliet kilo lima mike november oscar."])
        let place = w.first { $0.text == "kilo" }!.end
        let c = catchUp(story: nil, words: w, listened: listened([0...100]), place: place, log: PlayLog(), chapters: [], away: 86_400, castOn: true)
        #expect(c.lastLines == ["Alpha bravo charlie delta echo foxtrot golf."])
    }

    @Test func catchUpLeavesOutUnlistenedWords() {
        let c = catchUp(story: clockStory(), words: clockWords(clockStory()), listened: listened([0...400, 800...900]), place: 900,
                        log: played(800, 900), chapters: [], away: 86_400, castOn: true)
        #expect(!c.lastLines.isEmpty && !c.cues.isEmpty && !c.lastPeople.isEmpty)
        let text = shown(c)
        #expect(!text.contains("BoGap"))
        #expect(numbers(text).allSatisfy { $0 <= 400 || $0 >= 800 })
        #expect(numbers(text).allSatisfy { $0 < 900 })
        #expect(c.cues.allSatisfy { $0.scene.start <= 400 || $0.scene.start >= 800 })
        #expect(c.cues.allSatisfy { !$0.scene.people.contains(2) })
        #expect(c.replay == 840...900)
    }

    @Test func nothingAfterThePlace() {
        let c = catchUp(story: clockStory(), words: clockWords(clockStory()), listened: listened([0...1000]), place: 500,
                        log: played(400, 500), chapters: [], away: 86_400, castOn: true)
        #expect(!c.lastLines.isEmpty && !c.cues.isEmpty)
        let text = shown(c)
        #expect(!text.contains("CyLate"))
        #expect(numbers(text).allSatisfy { $0 < 500 })
        #expect(c.cues.allSatisfy { $0.scene.end <= 500 })
        #expect(c.lastLines == ["t492 t493 t494 t495 t496 t497."])
    }

    @Test func noWordsNoCard() {
        let all = listened([0...100])
        #expect(showsCard(away: 200_000, words: [], place: 100, listened: all) == false)
        let w = [TimedWord(text: "Hello.", start: 10, end: 10.5)]
        #expect(showsCard(away: 200_000, words: w, place: 100, listened: all) == true)
        #expect(showsCard(away: 3_600, words: w, place: 100, listened: all) == false)
        #expect(showsCard(away: 200_000, words: w, place: 5, listened: all) == false)
        #expect(showsCard(away: 200_000, words: w, place: 100, listened: listened([50...100])) == false)
        #expect(showsCard(away: 200_000, words: w, place: 100, listened: Listened()) == false)
    }

    @Test func replayLengths() {
        #expect(replayLength(away: 86_400) == 60)
        #expect(replayLength(away: 7 * 86_400) == 120)
        #expect(replayLength(away: 30 * 86_400) == 180)
        #expect(replayLength(away: 3_600) == 60)
        // Between the points it grows on a log scale.
        #expect(abs(replayLength(away: 3 * 86_400) - 94) < 1)
        #expect(abs(replayLength(away: 12 * 86_400) - 142) < 1)
        #expect(replayLength(away: 60 * 86_400) == 180)
    }

    @Test func replayIsClippedToListened() {
        func replay(_ l: Listened, place: Double, away: Double = 30 * 86_400) -> ClosedRange<Double>? {
            catchUp(story: nil, words: [], listened: l, place: place, log: PlayLog(), chapters: [], away: away, castOn: true).replay
        }
        #expect(replay(listened([0...1000]), place: 500) == 320...500)
        #expect(replay(listened([0...1000]), place: 100) == 0...100)
        #expect(replay(listened([0...200, 400...500]), place: 450) == 400...450)
        #expect(replay(listened([0...200]), place: 300) == nil)
        #expect(replay(listened([0...200, 300...400]), place: 300) == nil)
    }

    @Test func castOffShowsNoPeople() {
        let (s, chapters) = changesStory()
        let c = catchUp(story: s, words: [], listened: listened([0...1000]), place: 1000, log: played(900, 1000), chapters: chapters, away: 86_400, castOn: false)
        #expect(c.lastPeople.isEmpty)
        #expect(c.changed.isEmpty)
        #expect(!c.cues.isEmpty)
        #expect(c.cues.allSatisfy { $0.names.isEmpty })
        #expect(c.cues.allSatisfy { $0.scene.people.isEmpty })
    }

    @Test func changesAreFound() {
        let (s, chapters) = changesStory()
        let c = catchUp(story: s, words: [], listened: listened([0...1000]), place: 1000, log: played(900, 1000), chapters: chapters, away: 86_400, castOn: true)
        #expect(c.changed == [.new("Bo"), .back("Ana", chapters: 3), .together("Bo", "Di")])
        #expect(c.lastPeople == ["Bo", "Di", "Ana"])
    }

    @Test func twoChaptersAwayIsNotBack() {
        let chapters = (0..<10).map { Chapter(title: "Chapter \($0 + 1)", start: Double($0) * 100) }
        // Last named at 650: only chapters 8 and 9 (700 to 900) are whole before the session.
        let s = story([person(1, "Ana", [10, 650, 950])], [scene(10, [1]), scene(650, [1]), scene(950, [1])])
        let c = catchUp(story: s, words: [], listened: listened([0...1000]), place: 1000, log: played(900, 1000), chapters: chapters, away: 86_400, castOn: true)
        #expect(c.changed.isEmpty)
    }

    @Test func togetherNeedsBothHeardInTheScene() {
        // The scene at 890 starts before the place, but Bo is only named after it.
        let later = story([person(1, "Ana", [10, 891]), person(2, "Bo", [950])],
                          [scene(10, [1]), scene(890, [1, 2]), scene(950, [2])], [Link(a: 1, b: 2, scenes: [890, 950])])
        let c1 = catchUp(story: later, words: [], listened: listened([0...1000]), place: 900, log: played(800, 900), chapters: [], away: 86_400, castOn: true)
        #expect(!c1.changed.contains { if case .together = $0 { true } else { false } })
        #expect(!shown(c1).contains("Bo"))
        // The scene at 896 starts heard, but Bo is only named in the gap after it.
        let gap = story([person(1, "Ana", [10, 897]), person(2, "Bo", [920])],
                        [scene(10, [1]), scene(896, [1, 2]), scene(960, [1])], [Link(a: 1, b: 2, scenes: [896])])
        let c2 = catchUp(story: gap, words: [], listened: listened([0...900, 950...1000]), place: 1000, log: played(800, 1000), chapters: [], away: 86_400, castOn: true)
        #expect(!c2.changed.contains { if case .together = $0 { true } else { false } })
        #expect(!shown(c2).contains("Bo"))
    }

    @Test func theOpenStretchIsTheLastSession() {
        let (s, chapters) = changesStory()
        var log = played(500, 600)
        log.started(at: 900, now: noon + 3_600, car: false)
        log.reached(1000, now: noon + 3_700)
        let c = catchUp(story: s, words: [], listened: listened([0...1000]), place: 1000, log: log, chapters: chapters, away: 86_400, castOn: true)
        #expect(c.changed.contains(.new("Bo")))
    }

    @Test func noSessionNoPeopleOrChanges() {
        let (s, chapters) = changesStory()
        var log = PlayLog()
        log.jumped(from: 0, to: 900, now: noon, playing: false, car: false)
        let c = catchUp(story: s, words: [], listened: listened([0...1000]), place: 1000, log: log, chapters: chapters, away: 86_400, castOn: true)
        #expect(c.lastPeople.isEmpty && c.changed.isEmpty)
        #expect(!c.cues.isEmpty && c.replay != nil)
    }

    @Test func fewScenesNoCues() {
        let s = story([person(1, "Ana", [1, 2, 3, 4, 101])], [scene(0, [1]), scene(100, [1])])
        let c = catchUp(story: s, words: [], listened: listened([0...200]), place: 200, log: played(0, 200), chapters: [], away: 86_400, castOn: true)
        #expect(c.cues.isEmpty)
    }

    @Test func threeScenesGiveCues() {
        let s = story([person(1, "Ana", [1]), person(2, "Bo", [101]), person(3, "Cy", [201])], [scene(0, [1]), scene(100, [2]), scene(200, [3])])
        let c = catchUp(story: s, words: [], listened: listened([0...300]), place: 300, log: played(0, 300), chapters: [], away: 86_400, castOn: true)
        #expect(c.cues.map(\.scene.start) == [0, 100, 200])
    }

    @Test func aLastLineAcrossAGapIsNotShown() {
        // The scene at 0 has its last line from 35 to 40, but 36 to 38 was skipped. The last whole sentence heard in it stands in.
        let s = story([person(1, "Ana", [1]), person(2, "Bo", [101]), person(3, "Cy", [201])], [scene(0, [1]), scene(100, [2]), scene(200, [3])])
        let w = words(["Alpha bravo charlie."], from: 5)
        let c = catchUp(story: s, words: w, listened: listened([0...36, 38...300]), place: 300, log: played(0, 300), chapters: [], away: 86_400, castOn: true)
        #expect(c.cues.map(\.line) == ["Alpha bravo charlie.", "Line of 100.", "Line of 200."])
        #expect(c.cues.first?.scene.lastLine == "Alpha bravo charlie.")
        // What plays is that sentence, inside the stretch it was heard in, never across the gap to the scene's end.
        let range = c.cues.first!.range
        #expect(range.lowerBound == 5 && abs(range.upperBound - 6.1) < 0.001)
        #expect(range.upperBound <= 36)
        // A line heard whole plays from its start to the scene's end.
        #expect(c.cues.dropFirst().map(\.range) == [135...140, 235...240])
    }

    @Test func aReplayStaysInsideOneHeardStretchBeforeThePlace() {
        let stretches: [ClosedRange<Double>] = [0...36, 38...300]
        #expect(heardRange(35...40, stretches: stretches, place: 300) == 35...36)
        #expect(heardRange(37...40, stretches: stretches, place: 300) == 38...40)
        #expect(heardRange(250...320, stretches: stretches, place: 280) == 250...280)
        #expect(heardRange(301...320, stretches: stretches, place: 400) == nil)
        #expect(heardRange(10...20, stretches: stretches, place: 5) == nil)
    }

    @Test func cuesFollowStorylines() {
        // The research's own test: Anna and Boris, Clara, Anna and Boris, Clara.
        let people = [person(1, "Anna", [1, 2, 201, 202]), person(2, "Boris", [3, 203]), person(3, "Clara", [101, 301, 302, 303])]
        let scenes = [scene(0, [1, 2]), scene(100, [3]), scene(200, [1, 2]), scene(300, [3])]
        #expect(storylines([[1: 2, 2: 1], [3: 1], [1: 2, 2: 1], [3: 3]]) == [[0, 2], [1, 3]])
        let c = catchUp(story: story(people, scenes), words: [], listened: listened([0...400]), place: 400, log: played(0, 400), chapters: [], away: 86_400, castOn: true)
        #expect(c.cues.map(\.scene.start) == [200, 300])
        #expect(c.cues.map(\.line) == ["Line of 200.", "Line of 300."])
        // Anna and Clara are named four times in the span; Boris only twice.
        #expect(c.cues.map(\.names) == [["Anna"], ["Clara"]])
    }

    @Test func someoneInEveryScenePullsNothingTogether() {
        // The lead is in every scene; Bo and Cy alternate with Di and Ed. Joined through the lead, it would be one storyline.
        let lead = [1: 2]
        let one: [Int: Int] = lead.merging([2: 2, 3: 1]) { a, _ in a }, other: [Int: Int] = lead.merging([4: 2, 5: 1]) { a, _ in a }
        #expect(storylines([one, other, one, other, one, other]) == [[0, 2, 4], [1, 3, 5]])
        let even: [Double] = [0, 200, 400], odd: [Double] = [100, 300, 500]
        let leadAt: [Double] = (even + odd).sorted().flatMap { [$0 + 1, $0 + 2] }
        let people: [Person] = [person(1, "Lead", leadAt),
                                person(2, "Bo", even.flatMap { [$0 + 3, $0 + 4] }), person(3, "Cy", even.map { $0 + 5 }),
                                person(4, "Di", odd.flatMap { [$0 + 3, $0 + 4] }), person(5, "Ed", odd.map { $0 + 5 })]
        let scenes: [Scene] = (even + odd).sorted().map { scene($0, even.contains($0) ? [1, 2, 3] : [1, 4, 5]) }
        let c = catchUp(story: story(people, scenes), words: [], listened: listened([0...600]), place: 600, log: played(0, 600), chapters: [], away: 86_400, castOn: true)
        #expect(c.cues.map(\.scene.start) == [400, 500])
    }

    @Test func aSceneWithNobodyGivesNoCue() {
        #expect(storylines([[1: 1], [:], [2: 1]]) == [[0], [2]])
    }

    @Test func cuesKeepTheLatestSeven() {
        let people = (1...9).map { person($0, "P\($0)", [Double($0) * 100 + 1]) }
        let scenes = (1...9).map { scene(Double($0) * 100, [$0]) }
        let c = catchUp(story: story(people, scenes), words: [], listened: listened([0...1000]), place: 1000, log: played(0, 1000), chapters: [], away: 86_400, castOn: true)
        #expect(c.cues.map(\.scene.start) == (3...9).map { Double($0) * 100 })
    }

    @Test func cuesLookBackFiveThousandFourHundredListenedSeconds() {
        let people = [person(1, "Ana", [301]), person(2, "Bo", [501]), person(3, "Cy", [7_001]), person(4, "Di", [10_001])]
        // Listened 0 to 1,000 and 6,000 to 10,800: the span reaches back 600 s into the first stretch, to 400.
        let scenes = [scene(300, [1]), scene(500, [2]), scene(7_000, [3]), scene(10_000, [4])]
        let c = catchUp(story: story(people, scenes), words: [], listened: listened([0...1000, 6_000...10_800]), place: 10_800, log: played(6_000, 10_800), chapters: [], away: 86_400, castOn: true)
        #expect(c.cues.map(\.scene.start) == [500, 7_000, 10_000])
    }
}
