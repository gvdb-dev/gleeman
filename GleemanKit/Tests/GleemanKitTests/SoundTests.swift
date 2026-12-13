import Foundation
import Testing
@testable import GleemanKit

private func book(narrator: String = "Gordon Griffin", sound: Sound? = nil) -> Book {
    Book(title: "Walden", author: "Henry David Thoreau", narrator: narrator, files: [], chapters: [], hasCover: false, sound: sound)
}

@Suite struct SoundTests {
    @Test func everyBookStartsAsRecorded() {
        let choices = SoundChoices()
        #expect(choices.sound(for: book()) == Sound(.asRecorded))
        #expect(choices.scope(for: book()) == .all)
        #expect(Sound(.asRecorded).isAsRecorded)
        #expect(!Sound(.clearerVoice).isAsRecorded)
    }

    @Test func thePresetsAreTheSixDrawnAndCustom() {
        #expect(SoundPreset.allCases.map(\.name) == ["As recorded", "Clearer voice", "Less boom", "Warmer", "Softer", "Car or noisy room", "Custom"])
        #expect(soundBands.map(\.name) == ["Rumble", "Boom", "Body", "Words", "S sounds", "Air"])
        #expect(SoundPreset.clearerVoice.bands == [-6, -3, 0, 5, 2, 0])
        #expect(SoundPreset.allCases.filter(\.lifts) == [.car])
    }

    @Test func theBooksOwnSoundWinsOverTheNarratorsAndThatOverAllBooks() {
        var choices = SoundChoices()
        var walden = book()
        choices.choose(Sound(.warmer), for: .all, book: &walden)
        #expect(choices.sound(for: walden) == Sound(.warmer))
        choices.choose(Sound(.lessBoom), for: .narrator, book: &walden)
        #expect(choices.sound(for: walden) == Sound(.lessBoom))
        #expect(choices.scope(for: walden) == .narrator)
        #expect(choices.sound(for: book(narrator: "Someone Else")) == Sound(.warmer))
        choices.choose(Sound(.softer), for: .book, book: &walden)
        #expect(choices.sound(for: walden) == Sound(.softer))
        #expect(choices.scope(for: walden) == .book)
        #expect(choices.sound(for: book()) == Sound(.lessBoom), "another book by the same narrator")
    }

    @Test func choosingForAWiderGroupClearsTheNarrowerOnesSoItIsHeard() {
        var choices = SoundChoices()
        var walden = book()
        choices.choose(Sound(.softer), for: .book, book: &walden)
        choices.choose(Sound(.lessBoom), for: .narrator, book: &walden)
        #expect(walden.sound == nil)
        #expect(choices.sound(for: walden) == Sound(.lessBoom))
        choices.choose(Sound(.warmer), for: .all, book: &walden)
        #expect(choices.sound(for: walden) == Sound(.warmer))
        #expect(choices.scope(for: walden) == .all)
    }

    @Test func aNarratorIsTheSameHoweverTheNameIsTyped() {
        var choices = SoundChoices()
        var walden = book(narrator: "Gordon Griffin")
        choices.choose(Sound(.softer), for: .narrator, book: &walden)
        #expect(choices.sound(for: book(narrator: " gordon griffin ")) == Sound(.softer))
    }

    @Test func aBookWithNoNarratorHasNoNarratorChoice() {
        var choices = SoundChoices()
        var nameless = book(narrator: "")
        #expect(!choices.hasNarrator(nameless))
        choices.choose(Sound(.softer), for: .narrator, book: &nameless)
        #expect(nameless.sound == Sound(.softer), "it is kept for the book instead")
        #expect(choices.sound(for: book(narrator: "")) == Sound(.asRecorded))
    }

    @Test func customStartsFromThePresetInUseAndResetGoesBackToIt() {
        var sound = Sound(.clearerVoice).customised()
        #expect(sound.preset == .custom)
        #expect(sound.gains == [-6, -3, 0, 5, 2, 0])
        sound.set(band: 3, to: 9)
        #expect(sound.gains == [-6, -3, 0, 9, 2, 0])
        sound.set(band: 0, to: -40)
        #expect(sound.gains[0] == -12, "twelve each way at most")
        sound.reset()
        #expect(sound.gains == [-6, -3, 0, 5, 2, 0])
        #expect(sound.preset == .custom)
        #expect(sound.customised() == sound, "already custom: nothing changes")
    }

    @Test func aSoundSurvivesBeingPackedForTheSoundThread() {
        var sound = Sound(.car).customised()
        sound.set(band: 1, to: -7.5)
        let state = SoundState(packed: SoundState(sound: sound, evens: true).packed)
        #expect(state.gains == sound.gains)
        #expect(state.evens)
        #expect(!state.lifts, "custom does not change loudness")
        #expect(SoundState(packed: SoundState(sound: Sound(.car), evens: false).packed).lifts)
        #expect(SoundState(sound: Sound(.asRecorded), evens: false).isIdle)
        #expect(!SoundState(sound: Sound(.asRecorded), evens: false, louder: true).isIdle)
        #expect(SoundState(packed: SoundState(sound: Sound(.car), evens: false, louder: true).packed).louder)
        #expect(!SoundState(packed: SoundState(sound: Sound(.car), evens: true).packed).louder)
        #expect(!SoundState(sound: Sound(.asRecorded), evens: true).isIdle)
    }

    @Test func anOldLibraryWithoutSoundStillReads() throws {
        let saved = try JSONEncoder().encode(book())
        var fields = try JSONSerialization.jsonObject(with: saved) as! [String: Any]
        fields["sound"] = nil
        let old = try JSONSerialization.data(withJSONObject: fields)
        #expect(try JSONDecoder().decode(Book.self, from: old).sound == nil)
    }
}

/// A steady tone at a pitch, at -20 dB.
private func pitch(_ hertz: Double, _ seconds: Double, rate: Double) -> [Float] {
    (0..<Int(seconds * rate)).map { Float(0.1414 * sin(2 * .pi * hertz * Double($0) / rate)) }
}

private func level(_ samples: ArraySlice<Float>) -> Double {
    10 * log10(max(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count), 1e-12))
}

/// How many dB a pitch is changed by, once the equaliser has settled.
private func change(at hertz: Double, gains: [Double], rate: Double = 44100) -> Double {
    var equaliser = Equaliser(sampleRate: rate, channels: 1)
    equaliser.aim(gains)
    var samples = pitch(hertz, 3, rate: rate)
    let before = level(samples.suffix(Int(rate)))
    var start = 0
    while start < samples.count {
        let count = min(4096, samples.count - start)
        equaliser.begin(count)
        samples.withUnsafeMutableBufferPointer { equaliser.run($0.baseAddress! + start, channel: 0) }
        start += count
    }
    return level(samples.suffix(Int(rate))) - before
}

@Suite struct EqualiserTests {
    @Test func flatChangesNothingAtAll() {
        var equaliser = Equaliser(sampleRate: 44100, channels: 1)
        let input = pitch(440, 1, rate: 44100)
        var samples = input
        equaliser.begin(samples.count)
        samples.withUnsafeMutableBufferPointer { equaliser.run($0.baseAddress!, channel: 0) }
        let same = samples == input
        #expect(same)
    }

    @Test func aSliderChangesItsOwnPartOfTheSound() {
        #expect(abs(change(at: 2500, gains: [0, 0, 0, 6, 0, 0]) - 6) < 0.5)
        #expect(abs(change(at: 200, gains: [0, 0, 0, 6, 0, 0])) < 0.5)
        #expect(abs(change(at: 200, gains: [0, -6, 0, 0, 0, 0]) + 6) < 0.5)
        #expect(abs(change(at: 500, gains: [0, 0, 9, 0, 0, 0]) - 9) < 0.5)
        #expect(abs(change(at: 6000, gains: [0, 0, 0, 0, -8, 0]) + 8) < 0.5)
    }

    @Test func rumbleAndAirReachToTheEnds() {
        #expect(abs(change(at: 30, gains: [-9, 0, 0, 0, 0, 0]) + 9) < 1)
        #expect(abs(change(at: 16000, gains: [0, 0, 0, 0, 0, 6]) - 6) < 1)
        #expect(abs(change(at: 1000, gains: [-9, 0, 0, 0, 0, 6])) < 0.7)
    }

    @Test func aFileWithNoHighSoundIgnoresTheSlidersAboveIt() {
        let moved = change(at: 1000, gains: [0, 0, 0, 0, 12, 12], rate: 8000)
        #expect(abs(moved) < 0.5)
    }

    @Test func aChangeGlidesInWithoutAClickAndIsThereWithinASecond() {
        var equaliser = Equaliser(sampleRate: 44100, channels: 1)
        var samples = [Float](repeating: 0.1, count: 44100)
        equaliser.aim([-12, 0, 0, 0, 0, 0])
        equaliser.begin(samples.count)
        samples.withUnsafeMutableBufferPointer { equaliser.run($0.baseAddress!, channel: 0) }
        let biggestStep = zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        #expect(biggestStep < 0.0005)
        #expect(abs(Double(samples.last!) - 0.1 * pow(10, -12.0 / 20)) < 0.003)
    }

    @Test func bothSidesAreKeptApart() {
        var equaliser = Equaliser(sampleRate: 44100, channels: 2)
        equaliser.aim([0, 0, 0, 6, 0, 0])
        var left = pitch(2500, 1, rate: 44100), right = [Float](repeating: 0, count: 44100)
        equaliser.begin(left.count)
        left.withUnsafeMutableBufferPointer { equaliser.run($0.baseAddress!, channel: 0) }
        right.withUnsafeMutableBufferPointer { equaliser.run($0.baseAddress!, channel: 1) }
        #expect(right.allSatisfy { $0 == 0 })
        #expect(level(left.suffix(4410)) > -15)
    }
}

private func tone(_ db: Double, _ seconds: Double) -> [Float] {
    let peak = pow(10, db / 20) * 2.0.squareRoot()
    return (0..<Int(seconds * 8000)).map { Float(peak * sin(2 * .pi * 220 * Double($0) / 8000)) }
}

private func lifted(_ lift: inout Lift, _ input: [Float]) -> [Float] {
    var out: [Float] = []
    var start = 0
    while start < input.count {
        var block = [Array(input[start..<min(start + 1024, input.count)])]
        lift.process(&block)
        out += block[0]
        start += 1024
    }
    return out
}

@Suite struct LiftTests {
    @Test func aWhisperedLineIsBroughtUpQuickly() {
        var lift = Lift(sampleRate: 8000)
        lift.on = true
        _ = lifted(&lift, tone(-20, 10))
        let out = lifted(&lift, tone(-38, 1))
        #expect(level(out.suffix(4000)) > -31)
        #expect(level(out.suffix(4000)) < -26, "still quieter than a normal line")
    }

    @Test func normalAndLoudReadingAreLeftAlone() {
        var lift = Lift(sampleRate: 8000)
        lift.on = true
        #expect(abs(level(lifted(&lift, tone(-20, 5)).suffix(8000)) - -20) < 0.5)
        #expect(abs(level(lifted(&lift, tone(-10, 5)).suffix(8000)) - -10) < 0.5)
    }

    @Test func aSilenceIsNotBroughtUp() {
        var lift = Lift(sampleRate: 8000)
        lift.on = true
        _ = lifted(&lift, tone(-38, 3))
        #expect(level(lifted(&lift, tone(-70, 3)).suffix(8000)) < -69)
    }

    @Test func switchedOffChangesNothing() {
        var lift = Lift(sampleRate: 8000)
        let input = tone(-38, 2)
        let same = lifted(&lift, input) == input
        #expect(same)
    }
}

@Suite struct CeilingTests {
    @Test func theCeilingHoldsWhenAPresetMakesTheSoundLouderWithTheVolumeSwitchOff() {
        var leveller = Leveller(sampleRate: 8000)
        leveller.guards = true
        var loud = [tone(-3, 1).map { $0 * 1.6 }]
        leveller.process(&loud)
        let top = Float(pow(10, Leveller.ceiling / 20)) + 0.0001
        #expect(loud[0].allSatisfy { abs($0) <= top })
        let quiet = tone(-30, 1)
        var block = [quiet]
        var fresh = Leveller(sampleRate: 8000)
        fresh.guards = true
        fresh.process(&block)
        let same = block[0] == quiet
        #expect(same, "and what is under the ceiling is not touched")
    }
}
