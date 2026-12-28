import Foundation
import NaturalLanguage
import Testing
@testable import GleemanKit

/// Whether the name model is on this machine; the tests that need it show as skipped when it is not.
private let namesAvailable: Bool = {
    let gate = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var ready = false
    NLTagger.requestAssets(for: .english, tagScheme: .nameType) { result, _ in ready = result == .available; gate.signal() }
    return gate.wait(timeout: .now() + 60) == .success && ready
}()

struct StoryNamesTests {
    private func words(_ text: String, from start: Double) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($0.element), start: start + Double($0.offset) * 0.4, end: start + Double($0.offset) * 0.4 + 0.3) }
    }

    @Test(.enabled(if: namesAvailable, "The name model is not on this machine")) func findsPeople() async {
        #expect(await prepareNames())
        let lines = StoryNames.lines(words("Mary Pat Foley met Vatutin in Moscow.", from: 0))
        let hits = StoryNames.hits(in: lines)
        #expect(hits.contains { $0.name == "Mary Pat Foley" && $0.kind == .person })
        #expect(hits.contains { $0.name == "Vatutin" && $0.kind == .person })
        #expect(hits.contains { $0.name == "Moscow" && $0.kind == .place })
    }

    @Test(.enabled(if: namesAvailable, "The name model is not on this machine")) func hitsKeepTheirTime() async {
        #expect(await prepareNames())
        let lines = StoryNames.lines(words("Mary Pat Foley met Vatutin in Moscow.", from: 120.5))
        let hits = StoryNames.hits(in: lines)
        #expect(!hits.isEmpty)
        #expect(hits.allSatisfy { $0.at == 120.5 })
    }

    @Test func linesBreakAtPauses() {
        let first = words("It was cold", from: 0), second = words("and then it snowed", from: first.last!.end + 1.2)
        let lines = StoryNames.lines(first + second)
        #expect(lines.count == 2)
        #expect(lines[0].text == "It was cold" && lines[1].start == second[0].start && lines[1].end == second.last!.end)
    }

    @Test func sentenceEndsAndAbbreviationsDoNotBreakLines() {
        let lines = StoryNames.lines(words("He ran. Then Mr. Smith and Dr. Hall met J. Edgar Hoover in St. Petersburg.", from: 0))
        #expect(lines.count == 1)
    }
}
