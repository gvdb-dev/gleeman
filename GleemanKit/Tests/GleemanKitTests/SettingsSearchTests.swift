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
}
