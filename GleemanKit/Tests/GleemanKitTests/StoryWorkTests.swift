import Foundation
import Synchronization
import Testing
@testable import GleemanKit

struct StoryWorkTests {
    /// A clock of work done, which goes on by `step` each time it is read, and the rests taken.
    private final class Made: Sendable {
        let worked = Mutex(0.0), rests = Mutex<[Double]>([]), step: Double
        init(step: Double) { self.step = step }
        func work(mayRest: Bool = true) -> StoryWork {
            StoryWork(mayRest: { mayRest }, worked: { self.worked.withLock { $0 += self.step; return $0 } }, sleep: { s in self.rests.withLock { $0.append(s) } })
        }
    }

    @Test func spellingsCompareTheSameWhenRemembered() {
        let names = ["Golovko", "Galavko", "Cameron", "Lamaron", "Katrine", "Katrin", "Natasha", "Natásha", "Bolkonsky", "Bolkonski", "Denisov", "Denisoff", "Kutuzov", "Kutúzov",
                     "Rostov", "Rostova", "Pierre", "Peter", "Eve", "Ann", "", "Philip", "Filip", "Smythe", "Smith", "Vatutin", "Watutin"]
        let without = names.flatMap { a in names.map { Spelling.sameSpelling(a, $0) } }
        let work = Made(step: 0).work()
        StoryWork.$current.withValue(work) {
            for _ in 0..<2 { #expect(names.flatMap { a in names.map { Spelling.sameSpelling(a, $0) } } == without) }
            for n in names {
                let end = Spelling.keyEnd(n), bones = Spelling.skeleton(n)
                #expect(StoryWork.$current.withValue(nil) { Spelling.keyEnd(n) } == end && StoryWork.$current.withValue(nil) { Spelling.skeleton(n) } == bones)
            }
        }
        #expect(without.contains(true) && without.contains(false))
    }

    /// iOS ends an app that works more than 80% of a minute behind a locked screen, and there is sound to play too.
    @Test func restsLongerThanItWorks() {
        let made = Made(step: 0.1), work = made.work()
        for _ in 0..<600 { work.breathe() }
        let rested = made.rests.withLock { $0.reduce(0, +) }, worked = made.worked.withLock { $0 }
        #expect(worked / (worked + rested) < 0.45)
        #expect(made.rests.withLock { $0.allSatisfy { $0 < 1.5 } })
        #expect(abs(work.rested - rested) < 0.001)
    }

    @Test func worksOnWhereTheListenerIsLooking() {
        let made = Made(step: 0.1), work = made.work(mayRest: false)
        for _ in 0..<600 { work.breathe() }
        #expect(made.rests.withLock { $0.isEmpty })
    }

    /// Work done with the app in front is not rested for once it is left.
    @Test func whatWasDoneInFrontIsNotRestedFor() {
        let made = Made(step: 0.1), away = Mutex(false)
        let work = StoryWork(mayRest: { away.withLock { $0 } }, worked: { made.worked.withLock { $0 += 0.1; return $0 } }, sleep: { s in made.rests.withLock { $0.append(s) } })
        for _ in 0..<600 { work.breathe() }
        away.withLock { $0 = true }
        for _ in 0..<20 { work.breathe() }
        #expect(made.rests.withLock { !$0.isEmpty && $0.allSatisfy { $0 < 1.5 } })
    }

    /// The story comes out the same, and every long part of the making stops to rest.
    @Test func aStoryMadeWithRestsIsTheSame() async throws {
        var words: [TimedWord] = [], hits: [NameHit] = [], t = 0.0
        let people = ["Natasha", "Denisov", "Kutuzov", "Golovko", "Galavko", "Pierre", "Cameron"]
        for i in 0..<400 {
            let a = people[i % people.count], b = people[(i * 3 + 1) % people.count], from = t
            for w in "\(a) said that \(b) had looked at the river and \(a) nodded to him twice".split(separator: " ") { words.append(TimedWord(text: String(w), start: t, end: t + 0.3)); t += 0.35 }
            hits += [NameHit(name: a, at: from, kind: .person), NameHit(name: b, at: from, kind: .person)]
            t += i % 9 == 0 ? 5 : 1.2
        }
        let all = words, said = hits, chapters = (0..<4).map { Chapter(title: "\($0)", start: Double($0) * t / 4) }
        let plain = Story.build(words: all, hits: said, chapters: chapters, music: false)
        let made = Made(step: 0.01)
        let rested = StoryWork.$current.withValue(made.work()) { Story.build(words: all, hits: said, chapters: chapters, music: false) }
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        #expect(try e.encode(plain) == e.encode(rested))
        #expect(!plain.people.isEmpty)
        #expect(made.rests.withLock { $0.count } > 5)
    }

    @Test func runGivesWhatWasMadeAndHowLongItWorked() async {
        let (made, worked, rested) = await StoryWork.run(mayRest: { false }) { () -> Int in
            #expect(StoryWork.current != nil)
            return (0..<3_000_000).reduce(0) { $0 ^ $1 }
        }
        #expect(made == (0..<3_000_000).reduce(0) { $0 ^ $1 })
        #expect(worked > 0 && rested == 0)
        #expect(StoryWork.current == nil)
    }
}
