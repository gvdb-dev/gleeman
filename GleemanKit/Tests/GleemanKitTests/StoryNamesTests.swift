import Foundation
import Testing
@testable import GleemanKit

struct StoryNamesTests {
    private func words(_ text: String, from start: Double) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($0.element), start: start + Double($0.offset) * 0.4, end: start + Double($0.offset) * 0.4 + 0.3) }
    }

    @Test func findsPeople() async {
        guard await prepareNames() else { print("Name assets are not available, skipping."); return }
        let lines = StoryNames.lines(words("Mary Pat Foley met Vatutin in Moscow.", from: 0))
        let hits = StoryNames.hits(in: lines)
        #expect(hits.contains { $0.name == "Mary Pat Foley" && $0.kind == .person })
        #expect(hits.contains { $0.name == "Vatutin" && $0.kind == .person })
        #expect(hits.contains { $0.name == "Moscow" && $0.kind == .place })
    }

    @Test func hitsKeepTheirTime() async {
        guard await prepareNames() else { print("Name assets are not available, skipping."); return }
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

    @Test func linesBreakAtSentenceEnds() {
        let lines = StoryNames.lines(words("He ran. \"Stop!\" she cried… Nobody did", from: 0))
        #expect(lines.map { $0.text } == ["He ran.", "\"Stop!\"", "she cried…", "Nobody did"])
    }
}
