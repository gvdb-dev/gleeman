import GleemanKit
import SwiftUI
import UIKit

/// The few things the listener can set. Kept in UserDefaults.
@MainActor enum Settings {
    private static let saved = UserDefaults.standard

    static func register() {
        saved.register(defaults: ["skipBack": 30.0, "skipForward": 30.0, "defaultSpeed": 1.0, "restartEarlier": true, "markLength": 30.0, "markSound": true, "nextTrackMarks": false])
    }

    static var skipBack: Double { saved.double(forKey: "skipBack") }
    static var skipForward: Double { saved.double(forKey: "skipForward") }
    static var defaultSpeed: Double {
        get { saved.double(forKey: "defaultSpeed") }
        set { saved.set(newValue, forKey: "defaultSpeed") }
    }
    static var restartEarlier: Bool { saved.bool(forKey: "restartEarlier") }
    static var markLength: Double { saved.double(forKey: "markLength") }
    static var markSound: Bool { saved.bool(forKey: "markSound") }
    static var nextTrackMarks: Bool { saved.bool(forKey: "nextTrackMarks") }
}

/// Everything the screens share: the library, the player and the marks.
@MainActor @Observable final class Model {
    /// Nil if the library file is there and cannot be read. Nothing is overwritten in that case.
    static let shared: Model? = try? Model()
    static var root: URL { URL.applicationSupportDirectory.appending(path: "Gleeman") }

    let library: Library
    let places: PlaceStore
    let marks: MarkStore
    let log: EventLog
    let player: BookPlayer
    let activity = LiveActivity()
    @ObservationIgnored private(set) var marking: Marking!

    private(set) var books: [Book] = []
    /// The marks of the open book, for the progress line and the count.
    private(set) var openMarks: [Mark] = []
    /// When the last mark was made, so the button can say so for a moment.
    var justMarked: Date?
    /// A message for the listener about a file that could not be added.
    var importProblem: String?
    @ObservationIgnored private var takingIn = false

    private init() throws {
        Settings.register()
        let root = Self.root
        library = try Library(folder: root)
        places = PlaceStore(folder: root)
        marks = MarkStore(folder: root)
        log = EventLog(file: root.appending(path: "events.jsonl")) { await phoneState() }
        player = BookPlayer(library: library, places: places, log: log)
        marking = Marking(model: self)
    }

    func start() {
        MarkIntent.run = { [weak self] source, pressed in await self?.marking.mark(from: source, pressed: pressed) }
        player.onPlay = { [weak self] in Task { await self?.activity.show(why: "play") } }
        player.onPause = { [weak self] in Task { await self?.activity.paused() } }
        player.onNextTrack = { [weak self] pressed in
            guard let self else { return }
            if Settings.nextTrackMarks { Task { await self.marking.mark(from: .headphones, pressed: pressed) } } else { self.player.nextChapter() }
        }
        player.onChange = { [weak self] in Task { await self?.refresh() } }
        Task {
            await log.write("launched")
            await refresh()
            await takeInDocuments()
            if let book = await library.latest() { await player.open(book) }
            await refreshMarks()
            try? await marks.emptyBin(now: .now)
            await marking.findMissingWords()
        }
    }

    func refresh() async {
        books = await library.books()
    }

    func refreshMarks() async {
        guard let book = player.book else { openMarks = []; return }
        openMarks = (try? await marks.marks(for: book.id)) ?? []
    }

    /// Adds files to the library, each as its own book. Says plainly why one was refused.
    func add(_ urls: [URL], move: Bool) async {
        let importer = Importer(library: library, reader: AVBookReader())
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            do {
                let book = try await importer.add(url, move: move)
                await log.write("book added", ["chapters": String(book.chapters.count), "hours": String(format: "%.1f", book.duration / 3600)])
            } catch ImportError.protected {
                importProblem = "\u{201C}\(name)\u{201D} has copy protection, so Gleeman cannot play it. Gleeman plays files without it, such as M4B and MP3."
                await log.write("book refused", ["why": "protected"])
            } catch ImportError.notAudio {
                importProblem = "\u{201C}\(name)\u{201D} is not an audio file Gleeman can play."
                await log.write("book refused", ["why": "not audio"])
            } catch ImportError.alreadyHere {
                await log.write("book refused", ["why": "already here"])
                if move { try? FileManager.default.removeItem(at: url) }
            } catch {
                importProblem = "\u{201C}\(name)\u{201D} could not be added. \(error.localizedDescription)"
                await log.write("book refused", ["why": "\(error)"])
            }
        }
        await refresh()
    }

    /// Files dropped into the app's folder in Files are moved into the library.
    func takeInDocuments() async {
        guard !takingIn else { return }
        takingIn = true
        defer { takingIn = false }
        let found = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        let audio = found.filter { ["m4b", "m4a", "mp3", "aax"].contains($0.pathExtension.lowercased()) }
        if !audio.isEmpty { await add(audio, move: true) }
    }

    func cover(for book: Book) -> UIImage? {
        guard book.hasCover else { return nil }
        return UIImage(contentsOfFile: library.folder(for: book.id).appending(path: "cover.jpg").path)
    }
}

/// What each event says about the phone at the time.
@MainActor private func phoneState() -> [String: String] {
    let device = UIDevice.current, app = UIApplication.shared
    device.isBatteryMonitoringEnabled = true
    return [
        "app": ["active", "inactive", "background"][app.applicationState.rawValue],
        "locked": app.isProtectedDataAvailable ? "no" : "yes",
        "battery": device.batteryLevel.formatted(.number.precision(.fractionLength(2))),
    ]
}
