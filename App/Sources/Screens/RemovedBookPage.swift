import GleemanKit
import SwiftUI

/// A removed book's own page: its map and its marks, which open without the audio, and the only way to delete them for good.
struct RemovedBookPage: View {
    let model: Model
    let id: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var cast: CastLoad?
    @State private var hasNotes = false
    @State private var inCloud = 0
    @State private var sheet: Sheet?
    @State private var forgetting = false
    @State private var scrolled = false

    private enum Sheet: String, Identifiable {
        case cast, marks
        var id: String { rawValue }
    }

    private var gone: RemovedBook? { model.removed.first { $0.id == id } }

    var body: some View {
        Group {
            if let gone { page(gone) } else { Theme.ground.ignoresSafeArea() }
        }
        .navigationTitle(gone?.book.title ?? "").navigationBarTitleDisplayMode(.inline)
        // Forgotten, or added again: there is no page to stay on.
        .onChange(of: gone == nil) { _, gone in if gone { dismiss() } }
    }

    private func page(_ gone: RemovedBook) -> some View {
        let book = gone.book, look = model.look(for: book)
        return GeometryReader { screen in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        CoverView(book: book, model: model).frame(width: 204, height: 204).clipShape(.rect(cornerRadius: 12)).saturation(0.75).opacity(0.8)
                            .accessibilityHidden(true).shadow(color: .black.opacity(0.35), radius: 17, y: 14)
                        Text(book.title).font(.system(size: 26, weight: .bold)).tracking(-0.5).padding(.top, 18).accessibilityAddTraits(.isHeader)
                        if !book.author.isEmpty { Text(book.author).font(.system(size: 15.5)).padding(.top, 4) }
                        Text(gone.when()).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().padding(.top, 2)
                    }
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 0) {
                        if model.bookMaps, let words = cast?.words { BookPageRow(name: "Book map", said: words) { sheet = .cast } }
                        if gone.marks > 0 || !gone.hasMap || !model.bookMaps { BookPageRow(name: "Marks", said: "\(gone.marks)") { sheet = .marks } }
                        Divider()
                        Text("The audio is no longer here. Add the same book again and it picks up where you were, with all of this.")
                            .font(.system(size: 14)).foregroundStyle(.secondary).lineSpacing(2).padding(.top, 12)
                    }
                    .padding(.top, 24)
                    Spacer(minLength: 36)
                    Button { forgetting = true } label: {
                        Text("Forget this book").font(.system(size: 16, weight: .semibold)).foregroundStyle(.red).padding(.horizontal, 20).frame(height: 48).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 22).padding(.bottom, 12)
                // As tall as the screen, so the last button is at its foot.
                .frame(minHeight: screen.size.height + 40)
                .background(alignment: .top) { CoverWash(look: look, above: screen.safeAreaInsets.top) }
            }
            .contentMargins(.top, -40, for: .scrollContent)
            .scrollEdgeEffectHidden(!scrolled, for: .top)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 226 } action: { scrolled = $1 }
        }
        .background(Theme.ground)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(book.title).font(.system(size: 17, weight: .semibold)).lineLimit(1).opacity(scrolled ? 1 : 0).accessibilityHidden(!scrolled)
            }
        }
        .toolbarColorScheme(scrolled || look.pale ? nil : .dark, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.player.book != nil { MiniBar(model: model) { model.showingCover = true } }
        }
        .sheet(item: $sheet, onDismiss: { Task { await model.refresh() } }) { which in
            switch which {
            case .cast: CastScreen(model: model, book: book, back: { sheet = nil }, done: { sheet = nil }).presentationDragIndicator(.visible)
            case .marks: MarksScreen(model: model, other: book)
            }
        }
        .alert("Forget \u{201C}\(book.title)\u{201D}?", isPresented: $forgetting) {
            Button("Forget this book", role: .destructive) { Task { await model.forget(gone) } }
            Button("Keep it", role: .cancel) {}
        } message: { Text(lost(gone)) }
        .task(id: sheet == nil) { if sheet == nil { await read(book) } }
    }

    private func lost(_ gone: RemovedBook) -> String {
        var gone = gone
        // Something can have been added to the map since.
        gone.hasMap = gone.hasMap || cast?.words != nil
        return gone.lost(notes: hasNotes, inCloud: inCloud)
    }

    private func read(_ book: Book) async {
        let records = await Comeback.records(model, book), marks = (try? await model.marks.marks(for: id)) ?? []
        let url = model.library.map(for: id)
        cast = await CastLoad.load(MapDoor(book, in: model.library), listened: records.listened, place: records.place, marks: marks, showCast: book.showCast, passages: false)
        inCloud = await model.extensions.marksInCloud(marks.map(\.id))
        hasNotes = await Task.detached { !CastEdits.read(url).notes.isEmpty }.value
    }
}
