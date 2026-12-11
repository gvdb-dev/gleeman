import Testing
@testable import GleemanKit

private struct Some: Entitlements {
    let open: Set<Feature>
    func isUnlocked(_ feature: Feature) -> Bool { open.contains(feature) }
}

@Suite struct ExtensionsTests {
    @Test func theOpenAppUnlocksNothing() {
        #expect(!NoEntitlements().isUnlocked(Feature("anything")))
    }

    @Test func featuresAreToldApartByName() {
        let entitlements = Some(open: [Feature("even volume")])
        #expect(entitlements.isUnlocked(Feature("even volume")))
        #expect(!entitlements.isUnlocked(Feature("other")))
    }
}
