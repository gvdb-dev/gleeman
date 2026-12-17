import Foundation
import Testing
@testable import GleemanKit

struct WordsOrderTests {
    static let hour = 3600.0
    /// A 10-hour book with a chapter every hour.
    let duration = 10 * hour
    let chapters = (0..<10).map { Chapter(title: "Chapter \($0 + 1)", start: Double($0) * hour) }

    func next(made: [ClosedRange<Double>] = [], marks: [ClosedRange<Double>] = [], listened: Listened = Listened(), place: Double = 0,
              charging: Bool = true, asked: Bool = false, reading: Bool = false) -> ClosedRange<Double>? {
        WordsOrder.next(duration: duration, chapters: chapters, made: made, marks: marks, listened: listened, place: place, charging: charging,
                        asked: asked, reading: reading)
    }

    @Test func withTheWordsOpenThePieceAtThePlaceComesFirst() throws {
        // Off the charger, nothing heard yet at the place: with the words open its whole piece is made, ahead of the place too.
        let place = 2 * Self.hour + 400
        #expect(next(place: place, charging: false) == nil)
        #expect(next(place: place, charging: false, reading: true) == (2 * Self.hour + 300)...(2 * Self.hour + 600))
        // Before what was heard elsewhere, but after the marks.
        let listened = heard(100, 250)
        #expect(next(listened: listened, place: place, charging: false, reading: true)?.lowerBound == 2 * Self.hour + 300)
        #expect(next(marks: [50...60], listened: listened, place: place, charging: false, reading: true)?.lowerBound == 0)
        // With that piece made, the next one on is made, so the words stay ahead while they are read.
        #expect(next(made: [(2 * Self.hour + 300)...(2 * Self.hour + 600)], place: place, charging: false, reading: true) == (2 * Self.hour + 600)...(2 * Self.hour + 900))
        // With both made, nothing more off the charger: the rest waits.
        #expect(next(made: [(2 * Self.hour + 300)...(2 * Self.hour + 900)], place: place, charging: false, reading: true) == nil)
    }

    @Test func offTheChargerOnlyMarksAndWhatWasListenedAreMade() throws {
        let one = Self.hour, five = 5 * Self.hour, listened = heard(one, one + 2400)
        // The marks and the listened stretch still come, on battery.
        #expect(try #require(next(marks: [five...(five + 30)], listened: listened, place: 7 * Self.hour, charging: false)).contains(five))
        let markMade = [(five - 300)...(five + 300)]
        #expect(try #require(next(made: markMade, marks: [five...(five + 30)], listened: listened, place: 7 * Self.hour, charging: false)).lowerBound == one)
        // With both made, the rest waits for the charger.
        let both = markMade + [one...(one + 2400)]
        #expect(next(made: both, marks: [five...(five + 30)], listened: listened, place: 7 * Self.hour, charging: false) == nil)
        // On the charger, or when the listener asked for the whole book, the rest is made from the place.
        #expect(next(made: both, marks: [five...(five + 30)], listened: listened, place: 7 * Self.hour, charging: true)?.lowerBound == 7 * Self.hour)
        #expect(next(made: both, marks: [five...(five + 30)], listened: listened, place: 7 * Self.hour, charging: false, asked: true)?.lowerBound == 7 * Self.hour)
        // A book never listened to, off the charger and not asked for, has nothing to make.
        #expect(next(place: 0, charging: false) == nil)
    }

    @Test func offTheChargerAPieceIsCutBackToWhatWasHeard() throws {
        // Heard 100 to 250 s, not on the 300 s grid; the place is elsewhere, after a jump.
        let listened = heard(100, 250), place = 5 * Self.hour
        #expect(next(listened: listened, place: place, charging: false) == 100...250)
        // On the charger the whole piece is made.
        #expect(next(listened: listened, place: place, charging: true) == 0...300)
        // With the cut piece made, nothing heard is left; the rest of the grid piece is made later, from where the cut ended.
        #expect(next(made: [100...250], listened: listened, place: place, charging: false) == nil)
        #expect(next(made: [100...250], listened: listened, place: 250, charging: true) == 250...300)
        // HeardWords keeps the part-made piece, and the later piece fills the rest without the same word twice.
        let book = [Chapter(title: "1", start: 0)]
        var kept = HeardWords()
        kept.add([TimedWord(text: "a", start: 120, end: 121), TimedWord(text: "b", start: 249, end: 249.6)], from: 100, to: 250)
        #expect(kept.made(chapters: book, duration: 600) == [100...250])
        kept.add([TimedWord(text: "c", start: 250, end: 251), TimedWord(text: "d", start: 299, end: 299.5)], from: 250, to: 300)
        kept.add([TimedWord(text: "e", start: 10, end: 11)], from: 0, to: 100)
        #expect(kept.made(chapters: book, duration: 600) == [0...300])
        #expect(kept.words.map(\.text) == ["e", "a", "b", "c", "d"])
    }

    @Test func offTheChargerTheStretchAtThePlaceWaitsForAMinute() {
        // Listening from 100 s, now at 130 s: 30 s open is too little to make yet.
        #expect(next(listened: heard(100, 130), place: 130, charging: false) == nil)
        // A minute and more is made, cut at the place.
        #expect(next(listened: heard(100, 170), place: 170, charging: false) == 100...170)
        // A sliver that reaches the end of its piece is made: nothing more of that piece is to come.
        #expect(next(made: [100...290], listened: heard(100, 310), place: 310, charging: false) == 290...300)
    }

    @Test func aFileFromBeforeTheAskWasKeptIsNotAsked() throws {
        let old = #"{"words":[],"done":[],"paused":false}"#
        let read = try JSONDecoder().decode(HeardWords.self, from: Data(old.utf8))
        #expect(read.asked == nil)
    }

    func heard(_ from: Double, _ to: Double) -> Listened {
        var listened = Listened()
        listened.add(from: from, to: to)
        return listened
    }

    @Test func marksComeFirst() throws {
        let five = 5 * Self.hour
        let stretch = try #require(next(marks: [five...(five + 30)], listened: heard(Self.hour, Self.hour + 2400), place: 2 * Self.hour))
        #expect(stretch.contains(five))
    }

    @Test func thenWhatWasListened() throws {
        let one = Self.hour
        let stretch = try #require(next(listened: heard(one, one + 2400), place: 7 * Self.hour))
        #expect(stretch.lowerBound == one)
        // With that made, the listened part has nothing left, so the rest is made from the place.
        let rest = try #require(next(made: [one...(one + 2400)], listened: heard(one, one + 2400), place: 7 * Self.hour))
        #expect(rest.lowerBound == 7 * Self.hour)
    }

    @Test func thenTheRestFromThePlace() throws {
        let listened = heard(Self.hour, Self.hour + 2400), made = [Self.hour...(Self.hour + 2400)]
        let place = 2 * Self.hour + 600
        #expect(try #require(next(made: made, listened: listened, place: place)).lowerBound == place)
        // Everything from the place to the end is made: it wraps round to the start.
        let toTheEnd = made + [place...duration]
        #expect(try #require(next(made: toTheEnd, listened: listened, place: place)).lowerBound == 0)
    }

    @Test func nothingLeftIsNil() {
        #expect(next(made: [0...duration], place: 4 * Self.hour) == nil)
        #expect(next(made: [0...(5 * Self.hour), (5 * Self.hour)...duration], marks: [100...130], place: 100) == nil)
    }

    @Test func stretchesAreAtMostFiveMinutes() {
        var made: [ClosedRange<Double>] = [], steps = 0
        while let stretch = next(made: made, marks: [4000...4100], listened: heard(Self.hour, Self.hour + 900), place: 12_345), steps < 200 {
            #expect(stretch.upperBound - stretch.lowerBound <= 300)
            #expect(stretch.upperBound > stretch.lowerBound)
            made.append(stretch)
            steps += 1
        }
        #expect(steps == 120)
    }

    @Test func aStretchNeverOverlapsWhatIsMade() throws {
        let made = [100...200.0, 250...2000.0]
        let stretch = try #require(next(made: made, place: 150))
        #expect(stretch == 200...250)
        // A stretch is cut at a chapter's end: the next one starts the next chapter.
        let end = try #require(next(made: [0...(Self.hour - 100)], place: Self.hour - 100))
        #expect(end == (Self.hour - 100)...Self.hour)
    }

    @Test func whatIsMadeFollowsTheChaptersDoneAndThePiecesHeard() {
        var words = HeardWords()
        words.done = [0]
        #expect(words.made(chapters: chapters, duration: duration) == [0...Self.hour])
        // A piece heard outside a finished chapter counts as made, joined to what touches it.
        words.add([], from: Self.hour, to: Self.hour + 300)
        #expect(words.made(chapters: chapters, duration: duration) == [0...(Self.hour + 300)])
        // Words held from before pieces were kept count as the piece they fall in.
        var old = HeardWords(words: [TimedWord(text: "Hello", start: 5 * Self.hour + 610, end: 5 * Self.hour + 611)])
        #expect(old.made(chapters: chapters, duration: duration) == [(5 * Self.hour + 600)...(5 * Self.hour + 900)])
        // A chapter whose pieces are all made is done.
        for piece in 0..<12 {
            let from: Double = 2 * Self.hour + Double(piece) * 300
            old.add([], from: from, to: from + 300)
        }
        old.close(chapters: chapters, duration: duration)
        #expect(old.done == [2])
    }
}
