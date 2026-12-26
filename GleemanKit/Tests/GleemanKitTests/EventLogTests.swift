import Foundation
import Testing
@testable import GleemanKit

struct EventLogTests {
    @Test func aWrittenEventSurvivesANewLog() async throws {
        let file = try emptyFolder().appending(path: "events.jsonl")
        await EventLog(file: file).write("mark", ["source": "button"])
        let lines = await EventLog(file: file).text().split(separator: "\n")
        #expect(lines.count == 1)
        let event = try JSONDecoder().decode([String: String].self, from: Data(lines[0].utf8))
        #expect(event["event"] == "mark")
        #expect(event["source"] == "button")
    }

    @Test func timesCarryTheDateAndOffset() async throws {
        let file = try emptyFolder().appending(path: "events.jsonl")
        let log = EventLog(file: file)
        await log.write("play")
        let event = try JSONDecoder().decode([String: String].self, from: Data(await log.text().utf8))
        let time = try #require(event["time"])
        #expect(time.wholeMatch(of: /\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [+-]\d{2}:\d{2}/) != nil)
    }

    @Test func thePhonesStateIsAddedToEachEvent() async throws {
        let file = try emptyFolder().appending(path: "events.jsonl")
        let log = EventLog(file: file) { ["locked": "yes"] }
        await log.write("mark")
        let event = try JSONDecoder().decode([String: String].self, from: Data(await log.text().utf8))
        #expect(event["locked"] == "yes")
    }

    @Test func aLogGrownLargeKeepsItsNewerHalf() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jsonl")
        let first = EventLog(file: file)
        for n in 0..<100 { await first.write("event \(n)") }
        let whole = await first.text().count, next = EventLog(file: file, largest: 1_000)
        await next.write("newest")
        let lines = await next.text().split(separator: "\n")
        #expect(await next.text().count < whole * 2 / 3)
        #expect(lines.allSatisfy { $0.hasPrefix("{") && $0.hasSuffix("}") }, "cut between two lines")
        #expect(lines.last?.contains("newest") == true && lines[lines.count - 2].contains("event 99"))
    }
}
