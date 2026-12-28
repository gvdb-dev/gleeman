import SwiftUI

extension View {
    /// Something tapped that is not a button in the code, such as a book with its lines beside a Play button: VoiceOver reads it
    /// as one, says that it is a button, and opens it.
    func readsAsButton(_ hint: String, _ action: @escaping () -> Void) -> some View {
        accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint(hint).accessibilityAction { action() }
    }
}

/// Says something aloud to a listener who uses VoiceOver, for what the screen only shows. Nobody else hears it.
@MainActor enum VoiceOver {
    static func say(_ words: String) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        var said = AttributedString(words)
        // Not cut short by VoiceOver reading out the button that was just pressed.
        said.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(said).post()
    }
}
