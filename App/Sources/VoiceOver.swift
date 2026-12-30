import SwiftUI

extension View {
    /// Something tapped that is not a button in the code, such as a book with its lines beside a Play button: VoiceOver reads it
    /// as one, says that it is a button, and opens it.
    func readsAsButton(_ hint: String, _ action: @escaping () -> Void) -> some View {
        accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint(hint).accessibilityAction { action() }
    }

    /// A row with a minus and a plus: to VoiceOver one thing with a value, changed by a swipe up or down.
    func adjusts(_ name: String, _ value: String, down: @escaping () -> Void, up: @escaping () -> Void) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(value).accessibilityAdjustableAction { way in
            switch way {
            case .increment: up()
            case .decrement: down()
            @unknown default: break
            }
        }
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
