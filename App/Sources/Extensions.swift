import AVFoundation
import GleemanKit
import SwiftUI

/// One row of a settings group: a name, an optional line beneath, and the control on the right.
struct SettingsRow {
    let name: String
    var note: String?
    let control: AnyView
}

/// A group of settings added to the Settings page, drawn like the app's own groups.
struct SettingsSection {
    let name: String
    let rows: @MainActor (Model) -> [SettingsRow]
}

/// The places where an addition can join the app. The open app adds nothing, so every list here is empty
/// and the app behaves exactly as its own code says. An addition fills these in once, before the app starts.
@MainActor final class AppExtensions {
    /// Which features may be used.
    var entitlements: any Entitlements = NoEntitlements()
    /// Called once, when the app has started and the library has been read.
    var onStart: [(Model) -> Void] = []
    /// Groups added to Settings, after the app's own Listening and Marks.
    var settings: [SettingsSection] = []
    /// The sliders behind the Custom row of the Sound panel, given the model and what to call to go back.
    /// Without it there is no Custom row.
    var customSound: (@MainActor (Model, @escaping () -> Void) -> AnyView)?
    /// Called with each book's player item before it plays, for anything that works on the sound itself.
    var onItem: [(AVPlayerItem, Book) async -> Void] = []
}

extension Feature {
    /// Choosing a sound for every book read by one narrator.
    static let narratorSound = Feature("narrator sound")
}
