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

    init() { Model.shared?.start() }

    var body: some Scene {
        WindowGroup {
            if let model = Model.shared {
                Root(model: model)
                    .onOpenURL { url in
                        if model.extensions.onLink.contains(where: { $0(model, url) }) { return }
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
            Task {
                if phase == .active {
                    await model.takeInDocuments()
                    await model.syncFolders()
                }
                if phase == .background { await model.player.save() }
            }
        }
    }
}

/// The library, with the cover screen over it.
struct Root: View {
    @Bindable var model: Model
    @AppStorage("appearance") private var appearance = "system"
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LibraryScreen(model: model)
            .fullScreenCover(isPresented: $model.showingCover) { CoverScreen(model: model, outer: scheme) }
            .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
            .tint(.primary)
    }
}
