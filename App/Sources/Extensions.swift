import AVFoundation
import GleemanKit
import SwiftUI

/// One row of a settings group: a name, an optional line beneath, and the control on the right.
struct SettingsRow {
    let name: String
    var note: String?
    let control: AnyView
    /// Drawn with a PRO tag beside its name, for something not yet bought.
    var pro = false
    /// Other words that find it in Settings, for what is not said on the row itself.
    var finds: String?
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
    /// The app's number on the App Store, in the build that is sold there. Without it nobody is asked for a rating.
    var storeID: String?
    /// Called once, when the app has started and the library has been read.
    var onStart: [(Model) -> Void] = []
    /// Groups added to Settings, after the app's own Listening and Marks.
    var settings: [SettingsSection] = []
    /// The sliders behind the Custom row of the Sound panel, given the model and what to call to go back.
    /// Without it there is no Custom row.
    var customSound: (@MainActor (Model, @escaping () -> Void) -> AnyView)?
    /// More places a book's marks can go, shown in the menu on the marks screen after VoxCarrel.
    var markActions: [MarkAction] = []
    /// More places every book's marks can go at once, shown on the sheet for sending all marks.
    var allMarkActions: [AllMarkAction] = []
    /// Rows added to "Marks go to" in Settings, and rows added before the app's own under "Or by hand".
    var marksGoTo: [@MainActor (Model) -> [SettingsRow]] = []
    var marksByHand: [@MainActor (Model) -> [SettingsRow]] = []
    /// Called when marks of a book have been kept, for anything that sends them on by itself.
    var onKept: [(Model, Book) async -> Void] = []
    /// Called before books are joined into one, or one is split: the books there were, and the ones there will be.
    var onRemade: [(Model, [UUID], [Book]) async -> Void] = []
    /// Ways to fetch a book that is in no linked folder, such as one on a server. Each is given the book and the folder its files go in,
    /// and answers nil when the book is not its own. It may fill in the book's files first; it throws a `FetchProblem` to say why it could not.
    var fetchers: [(Model, Book, URL) async throws -> (size: Int64, modified: Date?)?] = []
    /// Why a book should not be fetched just now, such as "Waiting for Wi-Fi". Nil when it may be.
    var holdFetch: [@MainActor (Model, Book) -> String?] = []
    /// Books that are fetched without being asked for, and so are not freed again.
    var ahead: [@MainActor (Model) -> Set<UUID>] = []

    /// Whether the bin may be emptied by itself now. Every one has to say yes.
    var mayEmptyBin: [(Model) async -> Bool] = []
    /// How many of a removed book's marks are in iCloud. They stay there when it is forgotten here, and the question says so.
    var marksInCloud: ([UUID]) async -> Int = { _ in 0 }
    /// Called before the marks of a removed book are deleted for good, with the id of each, for anything that keeps them elsewhere too.
    var onForget: [(Model, [UUID]) async -> Void] = []
    /// Told when the listener goes back to the beginning of a book, to hear it again.
    var onRewind: [@MainActor (Model, Book) -> Void] = []
    /// Where a book that is not on this phone is, in words: "On your Mac".
    var whereabouts: [@MainActor (Model, Book) -> String?] = []
    /// A card shown on the player above the book's title, when there is something to ask.
    var playerCard: (@MainActor (Model, Book) -> AnyView?)?
    /// Cards added under the sheet for a book's text, such as other ways to get its words.
    var textCards: [@MainActor (Model, Book) -> AnyView?] = []
    /// Called when a book is opened to play, and with nil when the open one is let go of.
    var onOpen: [@MainActor (Model, Book?) -> Void] = []
    /// Links that are not files, such as the one in a code scanned with the Camera. Each answers whether the link was its own.
    var onLink: [@MainActor (Model, URL) -> Bool] = []
    /// Something that sits behind the whole app, to ask about what arrived from outside.
    var behind: (@MainActor (Model) -> AnyView)?
    /// Ways in on the Add books sheet, such as VoxCarrel on a Mac or an Audiobookshelf server.
    var addSources: [@MainActor (Model) -> [AddSource]] = []
    /// Called with each book's player item before it plays, for anything that works on the sound itself.
    var onItem: [(AVPlayerItem, Book) async -> Void] = []
}

/// Why a book could not be fetched, in words for the listener.
struct FetchProblem: Error {
    let why: String
    let title: String
    let message: String
    /// When the book may arrive later without anything being done: what to say meanwhile, such as "Waiting for your Mac".
    var wait: String?
}

extension Feature {
    /// Choosing a sound for every book read by one narrator.
    static let narratorSound = Feature("narrator sound")
}
