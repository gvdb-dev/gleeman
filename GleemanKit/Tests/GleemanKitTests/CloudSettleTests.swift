import Foundation
import Testing
@testable import GleemanKit

struct CloudSettleTests {
    private let id = UUID()
    private func at(_ minutes: Double) -> Date { midday.addingTimeInterval(minutes * 60) }
    private func mark(_ change: (inout CloudMark) -> Void = { _ in }) -> CloudMark { var mark = cloudMark(id: id); change(&mark); return mark }
    private func settle(_ base: CloudMark?, _ mine: CloudMark, _ theirs: CloudMark, tried: CloudMark? = nil, clock: CloudSettle.Clock = .same) -> CloudMark {
        CloudSettle.settle(base: base.map(CloudBase.init), tried: tried.map(CloudBase.init), mine: mine, theirs: theirs, clock: clock)
    }
    /// The same whichever of the two is this device's.
    private func bothWays(_ base: CloudMark?, _ one: CloudMark, _ two: CloudMark, _ check: (CloudMark) -> Bool, line: SourceLocation = #_sourceLocation) {
        #expect(check(settle(base, one, two)), sourceLocation: line)
        #expect(check(settle(base, two, one)), sourceLocation: line)
    }

    @Test func whatOnlyOneSideChangedIsTaken() {
        let base = mark(), noted = mark { $0.note = "New"; $0.changed = at(1) }
        bothWays(base, base, noted) { $0 == noted }
    }

    @Test func differentPartsAreBothTaken() {
        let noted = mark { $0.note = "New"; $0.changed = at(1) }, trimmed = mark { $0.start = 80; $0.trimmed = true; $0.changed = at(2) }
        bothWays(mark(), noted, trimmed) { $0.note == "New" && $0.start == 80 && $0.trimmed && $0.changed == at(2) }
    }

    @Test func trimmedHereAndWordsFoundThere() {
        let trimmed = mark { $0.start = 80; $0.end = 90; $0.trimmed = true; $0.changed = at(1) }, heard = mark { $0.start = 62; $0.text = "Words of the longer stretch"; $0.textFrom = .phone }
        bothWays(mark(), trimmed, heard) { $0.start == 80 && $0.end == 90 && $0.text == "" && $0.textFrom == .none }
    }

    @Test func theBooksOwnWordsComeBeforeThoseHeard() {
        let heard = mark { $0.text = "Herd"; $0.textFrom = .phone }, own = mark { $0.text = "Heard"; $0.textFrom = .book }
        bothWays(mark(), heard, own) { $0.text == "Heard" && $0.textFrom == .book }
    }

    @Test func twoEditedTextsAreBothKept() {
        let one = mark { $0.text = "First"; $0.textFrom = .edited; $0.note = "N"; $0.changed = at(1) }, two = mark { $0.text = "Second"; $0.textFrom = .edited; $0.changed = at(2) }
        bothWays(mark(), one, two) { $0.text == "Second" && $0.note.contains("First") && $0.note.contains("N") }
    }

    @Test func ofTwoNotesTheOneThatHoldsTheOtherIsKept() {
        bothWays(mark { $0.note = "x" }, mark { $0.note = "x and more"; $0.changed = at(1) }, mark { $0.note = "x and more still"; $0.changed = at(2) }) { $0.note == "x and more still" }
    }

    @Test func twoNotesAreBothKept() {
        bothWays(mark(), mark { $0.note = "one"; $0.changed = at(1) }, mark { $0.note = "two"; $0.changed = at(60) }) { $0.note == "one\n\ntwo" }
        bothWays(mark(), mark { $0.note = "b"; $0.changed = at(1) }, mark { $0.note = "a"; $0.changed = at(1) }) { $0.note == "a\n\nb" }
    }

    @Test func aNoteThatWasClearedStaysClear() {
        bothWays(mark { $0.note = "x" }, mark { $0.note = "x" }, mark { $0.changed = at(1) }) { $0.note == "" }
    }

    @Test func withNothingRememberedANoteIsNotDoubled() {
        bothWays(nil, mark { $0.note = "x" }, mark { $0.note = "x and more" }) { $0.note == "x and more" }
    }

    @Test func aLostAnswerDoesNotDoubleTheNote() {
        let sent = mark { $0.note = "x1" }
        #expect(settle(mark { $0.note = "x" }, mark { $0.note = "x2" }, sent, tried: sent).note == "x2")
    }

    @Test func binnedOnOneSideOrChangedLaterOnTheOther() {
        let binned = mark { $0.binned = at(10) }
        bothWays(mark(), binned, mark()) { $0.binned == at(10) }
        bothWays(mark(), binned, mark { $0.note = "Before"; $0.changed = at(5) }) { $0.binned == at(10) && $0.note == "Before" }
        bothWays(mark(), binned, mark { $0.note = "After"; $0.changed = at(15) }) { $0.binned == nil && $0.note == "After" }
        bothWays(mark(), binned, mark { $0.binned = at(12) }) { $0.binned == at(12) }
    }

    /// Up to now binning moved `changed` too, to a moment after the time it was binned.
    @Test func aMarkBinnedByTheAppOfTodayStaysBinned() {
        bothWays(mark(), mark { $0.binned = at(10); $0.changed = at(10).addingTimeInterval(0.004) }, mark()) { $0.binned == at(10) }
    }

    private func gone(_ minutes: Double, at when: Double) -> CloudMark { CloudMark(gone: id, was: CloudBase(mark { $0.binned = at(minutes) }), at: at(when)) }

    @Test func anUnchangedMarkGoesWhenEmptied() {
        let empty = gone(0, at: 43_200)
        bothWays(mark { $0.binned = at(0) }, mark { $0.binned = at(0) }, empty) { $0 == empty }
        bothWays(nil, mark(), empty) { $0 == empty }
    }

    @Test func aChangeMadeBeforeSeeingTheBinBringsItBack() {
        let kept = mark { $0.note = "Ten days later"; $0.changed = at(14_400) }
        bothWays(mark(), kept, gone(0, at: 43_200)) { $0 == kept }
    }

    @Test func goneOnBothSidesIsGone() {
        bothWays(nil, gone(0, at: 100), gone(0, at: 200)) { $0.emptied == at(100) }
    }

    @Test func joinedPartsKeepMyTimesAndTheirNote() {
        let base = mark(), mine = mark { $0.start = 5_070; $0.end = 5_100; $0.pressed = 5_100; $0.home = "book-new"; $0.homeLength = 72_000 }
        let theirs = mark { $0.note = "Theirs"; $0.changed = at(1) }, out = settle(base, mine, theirs, clock: .mine)
        #expect(out.start == 5_070 && out.home == "book-new" && out.homeLength == 72_000 && out.note == "Theirs" && out.changed == at(1))
        // Words edited there while the parts were joined here are not lost.
        let edited = settle(base, mine, mark { $0.text = "Better"; $0.textFrom = .edited; $0.changed = at(1) }, clock: .mine)
        #expect(edited.start == 5_070 && edited.text == "Better" && edited.textFrom == .edited)
        // A stretch set there is in another clock, so it is left.
        #expect(settle(base, mine, mark { $0.start = 90; $0.trimmed = true }, clock: .mine).start == 5_070)
    }

    /// Whatever two marks are settled into, settling that again changes nothing, and nothing that was written is lost.
    @Test func settlingTwiceChangesNothing() {
        var dice = Dice(seed: 7)
        func made() -> CloudMark {
            mark {
                $0.start = Double(dice.roll(60)); $0.trimmed = dice.roll(3) == 0
                $0.textFrom = [.none, .phone, .book, .edited][dice.roll(4)]
                $0.text = $0.textFrom == .none ? "" : "words \(dice.roll(3))"
                $0.note = ["", "a", "ab", "c"][dice.roll(4)]
                $0.changed = at(Double(dice.roll(50)))
                $0.binned = dice.roll(4) == 0 ? at(Double(dice.roll(50))) : nil
                $0.reviewed = dice.roll(2) == 0
            }
        }
        for _ in 0..<2_000 {
            let base = dice.roll(3) == 0 ? nil : made(), mine = made(), theirs = made(), out = settle(base, mine, theirs)
            #expect(settle(out, out, out) == out && settle(nil, out, out) == out)
            #expect(settle(base, theirs, mine) == out, "the same on both devices")
            // The other device, still with its own, comes to the same once it reads this.
            #expect(settle(theirs, theirs, out) == out)
            for one in [mine, theirs] where one.textFrom == .edited && (base.map { CloudBase($0).passage } != CloudBase(one).passage) && out.textFrom == .edited && mine.textFrom == theirs.textFrom {
                let other = one == mine ? theirs : mine
                if base.map({ CloudBase($0).passage }) != CloudBase(other).passage { #expect(out.text == one.text || out.note.contains(one.text)) }
            }
        }
    }
}

/// The same throws each time, so what fails can be tried again.
struct Dice {
    private var state: UInt64
    init(seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func roll(_ sides: Int) -> Int {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Int(state % UInt64(sides))
    }
}

struct NoteKeptTests {
    @Test func whatIsTypedStandsWhenNothingCame() {
        #expect(noteKept(typed: "One two", over: "One", shown: "One") == "One two")
        #expect(noteKept(typed: "", over: "One", shown: "One") == "")
    }
    @Test func oneThatCameMeanwhileIsNotLost() {
        #expect(noteKept(typed: "One two", over: "From the other", shown: "One") == "From the other\n\nOne two")
        #expect(noteKept(typed: "", over: "From the other", shown: "One") == "From the other")
        #expect(noteKept(typed: "From the other and more", over: "From the other", shown: "One") == "From the other and more")
    }
}
