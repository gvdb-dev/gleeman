import GleemanKit
import SwiftUI
import UniformTypeIdentifiers

@main struct GleemanApp: App {
    @Environment(\.scenePhase) private var phase

    init() { Model.shared?.start() }

    var body: some Scene {
        WindowGroup {
            if let model = Model.shared {
                Workbench(model: model)
                    .onOpenURL { url in Task { await model.add([url], move: false) } }
            } else {
                ContentUnavailableView("The library could not be read", systemImage: "exclamationmark.triangle",
                                       description: Text("Nothing has been changed or deleted. The file is library.json in Gleeman's folder."))
            }
        }
        .onChange(of: phase) {
            guard let model = Model.shared else { return }
            Task {
                if phase == .active { await model.takeInDocuments() }
                if phase == .background { await model.player.save() }
            }
        }
    }
}

/// A plain screen for trying the engine, until the drawn screens are built.
struct Workbench: View {
    @Bindable var model: Model
    @State private var picking = false

    var body: some View {
        let player = model.player
        NavigationStack {
            List {
                Section("Playing") {
                    Text(player.book?.title ?? "No book").font(.headline)
                    Text("\(player.chapterTitle), \(Int(player.place)) s, \(player.speed.formatted())×")
                    HStack {
                        Button("Back") { player.skip(-Settings.skipBack) }
                        Spacer()
                        Button(player.isPlaying ? "Pause" : "Play") { player.toggle() }
                        Spacer()
                        Button("Forward") { player.skip(Settings.skipForward) }
                    }
                    .buttonStyle(.bordered)
                    Button("Mark (\(model.openMarks.count))") { Task { await model.marking.mark(from: .button, pressed: .now) } }
                        .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
                }
                Section("Books") {
                    ForEach(model.books) { book in
                        Button(book.title) { Task { await player.open(book); await model.refreshMarks() } }
                    }
                }
            }
            .navigationTitle("Gleeman")
            .toolbar { Button("Add", systemImage: "plus") { picking = true } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await model.add(urls, move: false) } }
            }
            .alert("This file could not be added", isPresented: .init(get: { model.importProblem != nil }, set: { if !$0 { model.importProblem = nil } })) {
                Button("OK") {}
            } message: {
                Text(model.importProblem ?? "")
            }
        }
    }
}
