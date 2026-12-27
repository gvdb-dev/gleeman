import GleemanKit
import SwiftUI
import UniformTypeIdentifiers

/// Keeps what the system hands over when a fetch finishes while Gleeman is asleep, to be called once the fetch has been dealt with.
final class AppDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var wokenFor: [String: () -> Void] = [:]

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        Self.wokenFor[identifier] = completionHandler
    }
}

@main struct GleemanApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    init() {
        guard let model = Model.shared else { return }
        WordsFromAudio.install(into: model.extensions)
        WordsOnCharger.shared.install(into: model.extensions)
        model.start()
    }

    // SwiftUI's, not GleemanKit's story scene.
    var body: some SwiftUI.Scene {
        WindowGroup {
            if let model = Model.shared {
                Root(model: model)
                    .onOpenURL { url in
                        if model.extensions.onLink.contains(where: { $0(model, url) }) { return }
                        if url.pathExtension.lowercased() == "bookmap" { Task { await model.openMap(url) }; return }
                        Task { await model.add([url], move: false) }
                    }
                    .background { model.extensions.behind?(model) }
            } else {
                ContentUnavailableView("The library could not be read", systemImage: "exclamationmark.triangle",
                                       description: Text("Nothing has been changed or deleted. The file is library.json in Gleeman's folder."))
            }
        }
        .onChange(of: phase) {
            guard let model = Model.shared else { return }
            // In development builds, so a change made just before a lock shows in the log beside it.
            if DetailedLog.on.load(ordering: .relaxed) {
                let name = phase == .active ? "active" : phase == .inactive ? "inactive" : "background"
                Task { await model.log.write("app now", ["phase": name]) }
            }
            Task {
                if phase == .active {
                    // Another book may have been opened behind the lock screen, where its panel could not be made.
                    if let book = model.player.book { await model.activity.opened(book) }
                    // Back after a break with the cover left open: the card may be due now.
                    if let book = model.player.book, !model.player.isPlaying { Task { await model.comeback.prepare(model, book) } }
                    model.stats.celebrateIfDue(playing: model.player.isPlaying, covered: model.showingCover)
                    await model.takeInDocuments()
                    await model.syncFolders()
                    WordsOnCharger.shared.runWhileOpen(model)
                }
                if phase == .background {
                    HeardWords.forget()
                    model.stats.flush()
                    await model.player.save()
                    // The heard words held in memory are written before the app is suspended, with time asked for to finish.
                    let time = UIApplication.shared.beginBackgroundTask(withName: "words")
                    await WordsFromAudio.shared.flushAll(model)
                    if time != .invalid { UIApplication.shared.endBackgroundTask(time) }
                    WordsOnCharger.shared.schedule()
                }
            }
        }
    }
}

/// The library, with the cover screen over it.
struct Root: View {
    @Bindable var model: Model
    @AppStorage("appearance") private var appearance = "system"
    @Environment(\.colorScheme) private var scheme
    @Namespace private var space

    var body: some View {
        NavigationStack(path: Binding(get: { model.stats.path }, set: { model.stats.path = $0 })) {
            LibraryScreen(model: model)
                .navigationTitle("Library")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: StatsPage.self) { page in
                    switch page {
                    case .listening(let period): ListeningScreen(model: model, period: period)
                    case .goals: GoalsScreen(model: model)
                    case .badges: BadgesScreen(model: model)
                    case .removed: RemovedBooksScreen(model: model)
                    case .gone(let id): RemovedBookPage(model: model, id: id)
                    case .marks: AllMarksScreen(model: model)
                    case .book(let id): BookPage(model: model, id: id)
                    }
                }
        }
        // Here and not on the library, which a book's page covers.
        .alert(model.importProblem?.title ?? "", isPresented: .init(get: { model.importProblem != nil }, set: { if !$0 { model.importProblem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.importProblem?.message ?? "")
        }
        .sheet(isPresented: .init(get: { model.textSheet != nil && !model.showingCover }, set: { if !$0 { model.textSheet = nil } })) {
            if let book = model.books.first(where: { $0.id == model.textSheet }) { TextSheet(model: model, book: book) }
        }
        .sheet(item: $model.openedMap) { OpenedMapSheet(model: model, opened: $0) }
        // The badge screen never covers a playing book; the cover screen waits until it is closed.
        .fullScreenCover(isPresented: Binding(get: { model.stats.celebrating != nil && !model.player.isPlaying },
                                              set: { if !$0, let badge = model.stats.celebrating { model.stats.seen(badge) } })) {
            if let badge = model.stats.celebrating { BadgeEarned(model: model, badge: badge) }
        }
        .onChange(of: model.showingCover) { if !model.showingCover { model.stats.celebrateIfDue(playing: model.player.isPlaying, covered: false) } }
        .fullScreenCover(isPresented: Binding(get: { model.showingCover && model.stats.celebrating == nil }, set: { model.showingCover = $0 })) {
            // The small bars of its own sheets are not where it came from.
            CoverScreen(model: model, outer: scheme).environment(\.playerSpace, nil).navigationTransition(.zoom(sourceID: "player", in: space))
        }
            .environment(\.playerSpace, space)
            .modifier(FirstMarkSheet(model: model, here: !model.showingCover) { model.stats.path.append(.marks) })
            .modifier(AsksForRating(model: model))
            .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
            .tint(.primary)
    }
}
