import Testing
@testable import GleemanKit

@Suite struct SettingsSearchTests {
    private let connect: [String?] = ["Connect", "In step", "To VoxCarrel on your Mac, or to an Audiobookshelf server.", nil]

    @Test func whatIsSaidUnderASettingFindsIt() {
        #expect(settingFound("Audiobookshelf", in: connect))
        #expect(settingFound("audiobookshelf ", in: connect))
        #expect(settingFound("audio bookshelf", in: connect))
    }

    @Test func everyWordHasToBeThere() {
        #expect(settingFound("step mac", in: connect))
        #expect(!settingFound("step windows", in: connect))
    }

    @Test func nothingTypedFindsEverything() {
        #expect(settingFound("", in: connect))
        #expect(settingFound("  ", in: connect))
    }

    /// The keyboard types a curly apostrophe, or a straight one.
    @Test func eitherApostropheFinds() {
        #expect(settingFound("what\u{2019}s", in: ["What's new"]))
        #expect(settingFound("what's", in: ["What\u{2019}s new"]))
    }
}
