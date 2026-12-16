import Foundation
import Testing
@testable import GleemanKit

/// Synthetic books only: made-up words with made-up names, never a real book's words.
struct StoryTests {
    /// The words of some lines, each word 0.3 s long and 0.1 s apart; `gaps[i]` is the silence before line i + 1.
    private func words(_ lines: [String], gaps: [Double], from start: Double = 0) -> [TimedWord] {
        var out: [TimedWord] = [], t = start
        for (i, line) in lines.enumerated() {
            for (j, w) in line.split(separator: " ").enumerated() {
                if j > 0 { t += 0.1 }
                out.append(TimedWord(text: String(w), start: t, end: t + 0.3))
                t += 0.3
            }
            if i < gaps.count { t += gaps[i] }
        }
        return out
    }

    /// The person hits of these words: every word that is one of `names`, at the start of its line.
    private func hits(_ words: [TimedWord], names: Set<String>) -> [NameHit] {
        StoryNames.lines(words).flatMap { line in
            line.text.split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }
                .filter(names.contains).map { NameHit(name: $0, at: line.start, kind: .person) }
        }
    }

    @Test func scenesBreakAtLongGaps() {
        let w = words(["The rain came down hard.", "Nobody spoke at all.", "Then the door opened slowly.", "A man came in."], gaps: [0.5, 3.0, 0.8])
        let story = Story.build(words: w, hits: [], chapters: [Chapter(title: "Chapter 1", start: 0)], music: false)
        #expect(story.scenes.count == 2)
        let second = w.first { $0.text == "Then" }!
        #expect(story.scenes[1].start == second.start)
        #expect(story.scenes[0].end == w.first { $0.text == "all." }!.end)
        #expect(story.scenes[0].lastLine == "Nobody spoke at all.")
        #expect(story.scenes[0].lastLineStart == w.first { $0.text == "Nobody" }!.start)
        #expect(story.scenes[1].lastLine == "A man came in.")
        #expect(story.madeFrom == w.count)
    }

    @Test func musicBookScenesAreChapters() {
        // Long gaps inside chapters do not break a music book's scenes.
        let one = words(["It began.", "It went on."], gaps: [4.0])
        let two = words(["Then more.", "And the end."], gaps: [5.0], from: 100)
        let chapters = [Chapter(title: "One", start: 0), Chapter(title: "Two", start: 100)]
        let story = Story.build(words: one + two, hits: [], chapters: chapters, music: true)
        #expect(story.music)
        #expect(story.scenes.map(\.start) == [0, 100])
        #expect(story.scenes.map(\.lastLine) == ["It went on.", "And the end."])
    }

    @Test func linksNeedTwoScenes() {
        // Gerasimov and Katrine are together in the first scene only; Gerasimov and Filitov in the second and third.
        let scene1 = Array(repeating: "Gerasimov said no and Katrine said yes.", count: 4)
        let scene2 = Array(repeating: "Gerasimov said yes and Filitov said no.", count: 4)
        let scene3 = Array(repeating: "Filitov said so and Gerasimov said no.", count: 4)
        let lines = scene1 + scene2 + scene3
        let gaps = (0..<(lines.count - 1)).map { ($0 + 1) % 4 == 0 ? 3.0 : 1.0 }
        let w = words(lines, gaps: gaps)
        let story = Story.build(words: w, hits: hits(w, names: ["Gerasimov", "Katrine", "Filitov"]), chapters: [Chapter(title: "Chapter 1", start: 0)], music: false)
        #expect(story.scenes.count == 3)
        let id = { (name: String) in story.people.first { $0.name == name }?.id ?? -1 }
        let g = id("Gerasimov"), k = id("Katrine"), f = id("Filitov")
        #expect(story.scenes[0].people == [g, k].sorted())
        #expect(story.links.count == 1)
        #expect(story.links.first == Link(a: min(g, f), b: max(g, f), scenes: [story.scenes[1].start, story.scenes[2].start]))
    }

    @Test func bookRule() {
        #expect(bookKind(namesPerThousand: 6.7, recurringAtTwoHours: nil) == .on)
        #expect(bookKind(namesPerThousand: 1.2, recurringAtTwoHours: nil) == .off)
        #expect(bookKind(namesPerThousand: 4, recurringAtTwoHours: nil) == .undecided)
        #expect(bookKind(namesPerThousand: 4, recurringAtTwoHours: 2) == .on)
        #expect(bookKind(namesPerThousand: 4, recurringAtTwoHours: 1) == .off)
        #expect(bookKind(namesPerThousand: nil, recurringAtTwoHours: nil) == .undecided)
    }

    @Test func underAnHourIsUndecided() {
        // A name in every line of 3,000 s of words would be "on" after an hour.
        let lines = (0..<1000).map { _ in "Gerasimov said no." }
        let w = words(lines, gaps: Array(repeating: 1.9, count: 999))
        #expect(w.last!.end < 3600 && w.last!.end > 2900)
        let story = Story.build(words: w, hits: hits(w, names: ["Gerasimov"]), chapters: [Chapter(title: "Chapter 1", start: 0)], music: false)
        #expect(story.kind == .undecided)
    }

    /// The book rule's inputs, as book_kind.py counts them: person hits matched to people by spelling, the words of the lines
    /// that start in the first hour, and people said 10 or more times in 3 or more half-hour windows of the first two hours.
    @Test func bookRuleInputs() {
        // A 10-word line every 10 s for 7,300 s: 730 lines. Anna in every line; Boris in the first 40 lines (one window);
        // "Clara's" 5 times in each half hour; Anna 3 times more, tagged as a place.
        var lines: [StoryNames.Line] = [], hits: [NameHit] = []
        for i in 0..<730 {
            let t = Double(i) * 10
            lines.append(("one two three four five six seven eight nine ten", t, t + 5))
            hits.append(NameHit(name: "Anna", at: t, kind: .person))
            if i < 40 { hits.append(NameHit(name: "Boris", at: t, kind: .person)) }
            if i % 180 < 5 { hits.append(NameHit(name: "Clara's", at: t, kind: .person)) }
            if i < 3 { hits.append(NameHit(name: "Anna", at: t, kind: .place)) }
        }
        let people = [
            Person(id: 1, name: "Anna", spellings: ["Anna": 730], mentions: [], narrator: false, narrated: []),
            Person(id: 2, name: "Boris", spellings: ["Boris": 40], mentions: [], narrator: false, narrated: []),
            Person(id: 3, name: "Clara", spellings: ["Clara": 20], mentions: [], narrator: false, narrated: []),
        ]
        let inputs = Story.ruleInputs(lines: lines, hits: hits, people: people)
        // First hour: lines starting at 0 to 3,600 s are 361 lines of 10 words; Anna 361, Boris 40, Clara (as "clara s") none.
        let expected = Double(361 + 40) / 3.61
        #expect(abs((inputs.namesPerThousand ?? 0) - expected) < 1e-9)
        // Anna is in all 5 windows; Boris in one; "Clara's" does not match "Clara" once normalised, as in book_kind.py.
        #expect(inputs.recurring == 1)
        // Under the hour: nothing yet.
        let short = Story.ruleInputs(lines: Array(lines.prefix(300)), hits: hits, people: people)
        #expect(short.namesPerThousand == nil && short.recurring == nil)
    }

    @Test func roundTrip() throws {
        let folder = try emptyFolder()
        let story = Story(people: [Person(id: 1, name: "Gerasimov", spellings: ["Gerasimov": 3], mentions: [1, 2, 3], narrator: false, narrated: [])],
                          scenes: [Scene(start: 0, end: 10, people: [1], lastLine: "He left.", lastLineStart: 9)],
                          links: [Link(a: 1, b: 2, scenes: [0, 20])], kind: .on, madeFrom: 1234, music: true)
        let url = folder.appending(path: Story.fileName)
        try story.write(to: url)
        #expect(Story.read(url) == story)
    }

    @Test func epubSpellingWins() {
        let text = BookText(text: "They met Gerasimov at dawn in Moscow.")
        let at = text.words.firstIndex(of: "gerasimov")!, moscow = text.words.firstIndex(of: "moscow")!
        let map = TextMap(anchors: [TextMap.Anchor(time: 10.0, word: at)], seconds: 1)
        let fixed = correctSpellings([NameHit(name: "Gerasimof", at: 10.0, kind: .person)], text: text, map: map)
        #expect(fixed.map(\.name) == ["Gerasimov"])
        let other = TextMap(anchors: [TextMap.Anchor(time: 10.0, word: moscow)], seconds: 1)
        let kept = correctSpellings([NameHit(name: "Ryan", at: 10.0, kind: .person)], text: text, map: other)
        #expect(kept.map(\.name) == ["Ryan"])
        // Where nothing of the text is known to be spoken, the hit keeps its own spelling.
        let away = correctSpellings([NameHit(name: "Gerasimof", at: 500.0, kind: .person)], text: text, map: map)
        #expect(away.map(\.name) == ["Gerasimof"])
    }

    /// A library written before Cast still reads, with the rule left to decide.
    @Test func oldBookDecodesWithoutShowCast() throws {
        var book = sampleBook()
        book.showCast = true
        let data = try JSONEncoder().encode(book)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["showCast"] = nil
        let old = try JSONDecoder().decode(Book.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.showCast == nil)
        #expect(try JSONDecoder().decode(Book.self, from: data).showCast == true)
    }
}

struct SentencesTests {
    private func timed(_ text: String) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: Double($0), end: Double($0) + 0.5) }
    }

    @Test func splitsAtEndsButNotAfterTitlesOrInitials() {
        let s = Sentences.split(timed("Mr. Ryan went to St. Paul. He met J. Smith and Gen. Lee there! Then Dr. Who left\u{2026} Was it Prof. X? Yes."))
        #expect(s.map(\.text) == ["Mr. Ryan went to St. Paul.", "He met J. Smith and Gen. Lee there!", "Then Dr. Who left\u{2026}", "Was it Prof. X?", "Yes."])
        #expect(s[1].start == 6 && s[1].end == 13.5)
    }

    @Test func closingQuoteEndsTheSentence() {
        let s = Sentences.split(timed("\u{201C}Go now.\u{201D} She went."))
        #expect(s.map(\.text) == ["\u{201C}Go now.\u{201D}", "She went."])
    }

    @Test func noEndIsOneSentence() {
        #expect(Sentences.split(timed("and so on")).map(\.text) == ["and so on"])
        #expect(Sentences.split([]).isEmpty)
    }
}
