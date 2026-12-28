import Foundation
import Testing
@testable import GleemanKit

/// Joining and taking apart books moves their audio. A file that could not be moved was lost with the folder it was in.
struct MovesTests {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        for part in ["a", "b", "home"] {
            try FileManager.default.createDirectory(at: root.appending(path: part), withIntermediateDirectories: true)
            if part != "home" { try Data(part.utf8).write(to: root.appending(path: "\(part)/\(part).mp3")) }
        }
        return root
    }
    private func text(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }

    @Test func everyFileIsMovedAndOnesThatAreNotHereArePassedOver() throws {
        let root = try folder(), home = root.appending(path: "new/home")
        let done = try Moves.all(["a", "gone", "b"].map { (root.appending(path: "\($0)/\($0).mp3"), home.appending(path: "\($0).mp3")) })
        #expect(done.count == 2)
        #expect(text(home.appending(path: "a.mp3")) == "a" && text(home.appending(path: "b.mp3")) == "b")
        Moves.undo(done)
        #expect(text(root.appending(path: "a/a.mp3")) == "a" && text(root.appending(path: "b/b.mp3")) == "b")
    }

    @Test func whenOneCannotBeMovedAllStayWhereTheyWere() throws {
        let root = try folder(), home = root.appending(path: "home")
        try Data("other".utf8).write(to: home.appending(path: "b.mp3"))
        #expect(throws: (any Error).self) {
            try Moves.all(["a", "b"].map { (root.appending(path: "\($0)/\($0).mp3"), home.appending(path: "\($0).mp3")) })
        }
        #expect(text(root.appending(path: "a/a.mp3")) == "a" && text(root.appending(path: "b/b.mp3")) == "b")
        #expect(text(home.appending(path: "b.mp3")) == "other")
        #expect(text(home.appending(path: "a.mp3")) == nil)
    }
}
