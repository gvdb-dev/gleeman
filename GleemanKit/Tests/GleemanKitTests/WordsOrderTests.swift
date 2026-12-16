import Foundation
import Testing
@testable import GleemanKit

struct WordsOrderTests {
    static let hour = 3600.0
    /// A 10-hour book with a chapter every hour.
    let duration = 10 * hour
    let chapters = (0..<10).map { Chapter(title: "Chapter \($0 + 1)", start: Double($0) * hour) }

    func next(made: [ClosedRange<Double>] = [], marks: [ClosedRange<Double>] = [], listened: Listened = Listened(), place: Double = 0,
              charging: Bool = true, asked: Bool = false) -> ClosedRange<Double>? {
        WordsOrder.next(duration: duration, chapters: chapters, made: made, marks: marks, listened: listened, place: place, charging: charging, asked: asked)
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
