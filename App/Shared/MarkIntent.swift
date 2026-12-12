import AppIntents
import Foundation

enum MarkSource: String, Sendable {
    case button, liveActivity, headphones, car
    /// The Action Button or Siri: iOS does not say which.
    case shortcut
}

/// Marks the place without opening the app. The system runs it in the app, not in the widget.
struct MarkIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark this"
    static let description = IntentDescription("Keeps the last half minute of the book you are listening to.")
    static let openAppWhenRun = false
    /// Marking must work on a locked phone, without Face ID.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "From the lock screen", default: false)
    var fromLiveActivity: Bool

    /// Set by the app as it launches. Nil in the widget, which never runs the intent.
    @MainActor static var run: (@MainActor @Sendable (MarkSource, Date) async -> Void)?

    init() {}
    init(fromLiveActivity: Bool) { self.fromLiveActivity = fromLiveActivity }

    func perform() async throws -> some IntentResult {
        let pressed = Date.now
        await Self.run?(fromLiveActivity ? .liveActivity : .shortcut, pressed)
        return .result()
    }
}
