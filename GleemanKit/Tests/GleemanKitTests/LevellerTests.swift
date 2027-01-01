import Foundation
import Testing
@testable import GleemanKit

/// A steady tone at a loudness in dB, for a number of seconds.
private func tone(_ db: Double, _ seconds: Double, rate: Double = 8000) -> [Float] {
    let peak = pow(10, db / 20) * 2.0.squareRoot()
    return (0..<Int(seconds * rate)).map { Float(peak * sin(2 * .pi * 220 * Double($0) / rate)) }
}

/// The loudness in dB of the last seconds of a signal.
private func loudness(_ samples: [Float], last seconds: Double = 1, rate: Double = 8000) -> Double {
    let tail = samples.suffix(Int(seconds * rate))
    let power = tail.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(tail.count)
    return 10 * log10(max(power, 1e-12))
}

/// Runs a signal through in blocks, as the player does, and gives back what comes out.
private func run(_ leveller: inout Leveller, _ input: [Float], block: Int = 1024) -> [Float] {
    var out: [Float] = []
    out.reserveCapacity(input.count)
    var start = 0
    while start < input.count {
        var channels = [Array(input[start..<min(start + block, input.count)])]
        leveller.process(&channels)
        out += channels[0]
        start += block
    }
    return out
}

private func switchedOn() -> Leveller {
    var leveller = Leveller(sampleRate: 8000)
    leveller.on = true
    return leveller
}

@Suite struct LevellerTests {
    /// An MP3 with shortened pauses plays from two tracks in turn, each with a leveller of its own.
    @Test func twoThatTakeTurnsAreAsOne() {
        let input = (0..<12).flatMap { tone($0 < 6 ? -30 : -14, 4) }
        var one = Leveller(sampleRate: 8000), pair = [one, one]
        one.on = true; pair[0].on = true; pair[1].on = true
        let alone = run(&one, input)
        var turns: [Float] = []
        for part in 0..<12 {
            if part > 0 { pair[part % 2].learned = pair[1 - part % 2].learned }
            turns += run(&pair[part % 2], Array(input[part * 32000..<(part + 1) * 32000]))
        }
        for part in 0..<12 {
            #expect(abs(loudness(Array(turns.prefix((part + 1) * 32000)), last: 2) - loudness(Array(alone.prefix((part + 1) * 32000)), last: 2)) < 0.5)
        }
    }

    @Test func louderTurnsTheBookUpBySixDecibelsWithTheVolumeSwitchOff() {
        var leveller = Leveller(sampleRate: 8000)
        leveller.louder = true
        let out = run(&leveller, tone(-24, 6))
        #expect(abs(loudness(out) - -18) < 0.5)
    }

    @Test func louderAddsToEveningOut() {
        var leveller = switchedOn()
        leveller.louder = true
        let out = run(&leveller, tone(-26, 30))
        #expect(abs(loudness(out) - (Leveller.target + Leveller.louderBy)) < 1)
    }

    @Test func louderNeverGoesOverTheCeiling() {
        var leveller = Leveller(sampleRate: 8000)
        leveller.louder = true
        let out = run(&leveller, tone(-6, 6))
        let top = Float(pow(10, Leveller.ceiling / 20)) + 0.0001
        #expect(out.allSatisfy { abs($0) <= top })
    }

    @Test func louderSwitchedOffAgainLeavesTheFileAsItIs() {
        var leveller = Leveller(sampleRate: 8000)
        leveller.louder = true
        _ = run(&leveller, tone(-24, 4))
        leveller.louder = false
        let input = tone(-24, 6)
        let out = run(&leveller, input)
        #expect(Array(out.suffix(8000)) == Array(input.suffix(8000)))
    }

    @Test func switchedOffChangesNothing() {
        var leveller = Leveller(sampleRate: 8000)
        let input = tone(-32, 5)
        let same = run(&leveller, input) == input
        #expect(same)
    }

    @Test func aQuietBookIsTurnedUp() {
        var leveller = switchedOn()
        let out = run(&leveller, tone(-27, 60))
        #expect(abs(loudness(out) - Leveller.target) < 1)
    }

    @Test func aLoudBookIsTurnedDown() {
        var leveller = switchedOn()
        let out = run(&leveller, tone(-13, 60))
        #expect(abs(loudness(out) - Leveller.target) < 1)
    }

    @Test func turnsUpByTenAtMost() {
        var leveller = switchedOn()
        let out = run(&leveller, tone(-40, 60))
        #expect(abs(loudness(out) - -30) < 0.5)
    }

    @Test func turnsDownByTenAtMost() {
        var leveller = switchedOn()
        let out = run(&leveller, tone(-6, 60))
        #expect(abs(loudness(out) - -16) < 0.5)
    }

    @Test func aSilenceIsNotTurnedUp() {
        var leveller = switchedOn()
        _ = run(&leveller, tone(-20, 30))
        let before = leveller.gain
        let out = run(&leveller, tone(-70, 60))
        #expect(abs(leveller.gain - before) < 0.5)
        #expect(loudness(out) < -69)
    }

    @Test func aQuietStretchIsTurnedUpSlowly() {
        var leveller = switchedOn()
        _ = run(&leveller, tone(-14, 60))
        let before = leveller.gain
        _ = run(&leveller, tone(-30, 2))
        #expect(leveller.gain - before < 2, "two seconds in, it has barely moved")
        let out = run(&leveller, tone(-30, 150))
        #expect(abs(loudness(out) - Leveller.target) < 1.5)
    }

    @Test func aSuddenLoudPartIsTurnedDownWithinASecond() {
        var leveller = switchedOn()
        _ = run(&leveller, tone(-32, 60))
        #expect(leveller.gain > 9)
        let out = run(&leveller, tone(-10, 1))
        #expect(leveller.gain < 0)
        #expect(loudness(out, last: 0.25) < -10)
    }

    @Test func aLoudSceneIsTurnedDownWithinSeconds() {
        var leveller = switchedOn()
        _ = run(&leveller, tone(-24, 60))
        #expect(abs(leveller.gain - 4) < 1)
        _ = run(&leveller, tone(-14, 6))
        #expect(leveller.gain < -2)
    }

    @Test func oneLoudWordDoesNotHoldTheVolumeDown() {
        var leveller = switchedOn()
        _ = run(&leveller, tone(-20, 60))
        let before = leveller.gain
        _ = run(&leveller, tone(-8, 0.5))
        _ = run(&leveller, tone(-20, 5))
        #expect(abs(leveller.gain - before) < 2)
    }

    @Test func nothingComesOutLouderThanTheCeiling() {
        var leveller = switchedOn()
        let ceiling = Float(pow(10, Leveller.ceiling / 20)) + 0.0001
        let quiet = run(&leveller, tone(-38, 60))
        let loud = run(&leveller, tone(-3, 5))
        #expect((quiet + loud).allSatisfy { abs($0) <= ceiling })
    }

    @Test func switchingOnWhilePlayingMakesNoClick() {
        var leveller = Leveller(sampleRate: 8000)
        let steady = [Float](repeating: 0.02, count: 8000 * 10)
        _ = run(&leveller, steady)
        leveller.on = true
        let out = run(&leveller, steady)
        let biggestStep = zip(out, out.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        #expect(biggestStep < 0.0005)
    }

    @Test func switchingOnTakesEffectWithinASecond() {
        var leveller = Leveller(sampleRate: 8000)
        _ = run(&leveller, tone(-30, 10))
        leveller.on = true
        _ = run(&leveller, tone(-30, 1))
        #expect(leveller.gain > 7)
    }

    @Test func switchingOffGoesBackToTheFileWithinASecond() {
        var leveller = switchedOn()
        _ = run(&leveller, tone(-30, 30))
        leveller.on = false
        _ = run(&leveller, tone(-30, 1.5))
        let input = tone(-30, 1)
        let same = run(&leveller, input) == input
        #expect(same)
    }

    @Test func bothSidesGetTheSameChange() {
        var leveller = switchedOn()
        var channels = [tone(-30, 30), tone(-36, 30)]
        leveller.process(&channels)
        let difference = loudness(channels[0]) - loudness(channels[1])
        #expect(abs(difference - 6) < 0.1)
    }

    @Test func theSizeOfTheBlocksDoesNotMatter() {
        var small = switchedOn(), large = switchedOn()
        let input = tone(-30, 20) + tone(-12, 20)
        let a = run(&small, input, block: 256), b = run(&large, input, block: 4096)
        #expect(abs(loudness(a) - loudness(b)) < 0.3)
        #expect(abs(small.gain - large.gain) < 0.3)
    }
}
