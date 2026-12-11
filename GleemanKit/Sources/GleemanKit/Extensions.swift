/// Something an addition to the app can do, named so it can be allowed or not.
public struct Feature: Hashable, Sendable {
    public let name: String

    public init(_ name: String) { self.name = name }
}

/// Says which features may be used.
public protocol Entitlements: Sendable {
    func isUnlocked(_ feature: Feature) -> Bool
}

/// The open app's own answer: there are no extra features to unlock.
public struct NoEntitlements: Entitlements {
    public init() {}

    public func isUnlocked(_ feature: Feature) -> Bool { false }
}
