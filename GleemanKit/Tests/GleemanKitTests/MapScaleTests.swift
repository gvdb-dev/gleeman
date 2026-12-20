import Foundation
import Testing
@testable import GleemanKit

/// A long book that its listener and its sender both wrote a lot about. The limit is far above what it takes, and far below what it took
/// when each entry was looked for among all the others.
struct MapScaleTests {
    private func edits(_ whose: String, _ many: Int) -> CastEdits {
        var e = CastEdits()
        for i in 0..<many { e.names["\(whose) \(i)"] = "Name \(i)"; e.notes["\(whose) \(i)"] = "Note \(i)"; e.kept.append(CastKept(at: Double(i), spelling: "\(whose) place \(i)")) }
        return e
    }

    @Test func manyOfASendersUnderManyOfYours() {
        let theirs = edits("Theirs", 400).parts().map { JSONValue.object(["id": .string($0.id), "what": .string($0.what), "value": .object($0.value)]) }
        let own = edits("Yours", 400), clock = ContinuousClock()
        var all = own
        let took = clock.measure {
            all.lay(theirs)
            all.settle()
        }
        #expect(all.parts().count == own.parts().count && took < .seconds(5))
    }
}
