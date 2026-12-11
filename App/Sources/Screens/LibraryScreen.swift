import GleemanKit
import SwiftUI
import UniformTypeIdentifiers

/// The books on this phone: carry on at the top, everything beneath.
struct LibraryScreen: View {
    @Bindable var model: Model
    @AppStorage("librarySort") private var sort = "recent"
    @State private var query = ""
    @State private var picking = false
    @State private var settings = false
    @State private var removing: Book?
    @FocusState private var searching: Bool

    var body: some View {
        ZStack {
            Theme.ground.ignoresSafeArea()
            if model.books.isEmpty { empty } else { full }
        }
        .safeAreaInset(edge: .bottom) { MiniBar(model: model) { model.showingCover = true } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio, .data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await model.add(urls, move: false) } }
        }
        .sheet(isPresented: $settings) { SettingsScreen(model: model) }
        .alert(model.importProblem?.title ?? "", isPresented: .init(get: { model.importProblem != nil }, set: { if !$0 { model.importProblem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.importProblem?.message ?? "")
        }
        .confirmationDialog("Remove \u{201C}\(removing?.title ?? "")\u{201D} from this iPhone?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let book = removing { Task { await model.remove(book) } } }
        } message: {
            Text("Your marks and your place are kept.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Library").font(.system(size: 34, weight: .bold)).tracking(-0.8)
            Spacer()
            if !model.books.isEmpty {
                round("gearshape", "Settings") { settings = true }
                Menu {
                    Picker("Sort", selection: $sort) {
                        Text("Recent").tag("recent")
                        Text("Title").tag("title")
                        Text("Author").tag("author")
                    }
                } label: { roundLabel("arrow.up.arrow.down") }
                .accessibilityLabel("Sort")
            } else {
                round("gearshape", "Settings") { settings = true }
            }
            round("plus", "Add books") { picking = true }
        }
        .frame(height: 52)
    }

    private func roundLabel(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
    }

    private func round(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { roundLabel(symbol) }.accessibilityLabel(name)
    }

    private var empty: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 6)
            Spacer()
            Text("Your books will be here.").font(.system(size: 30, design: .serif)).multilineTextAlignment(.center).padding(.bottom, 12)
            Text("Add audiobook files you own: M4B, M4A or MP3.").font(.system(size: 17)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.bottom, 26)
            Button { picking = true } label: {
                Label("Add books", systemImage: "plus").font(.system(size: 17, weight: .semibold)).padding(.horizontal, 26).frame(height: 54)
                    .background(Color.primary, in: .capsule).foregroundStyle(Theme.ground)
            }
            Text("You can also share a file to Gleeman from Files, or send one by AirDrop.").font(.system(size: 14)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.top, 22)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 20)
    }

    private var full: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Title, author, narrator or series", text: $query).focused($searching).autocorrectionDisabled().submitLabel(.search)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Clear") }
                }
                .font(.system(size: 17)).padding(.horizontal, 14).frame(height: 44)
                .background(Theme.field, in: .capsule)
                .overlay { if searching { Capsule().stroke(Color.primary, lineWidth: 2) } }
                .padding(.top, 10).padding(.bottom, 22)
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    shelf
                    Text("All books").font(.system(size: 20, weight: .bold)).padding(.bottom, 12)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible())], spacing: 22) {
                        ForEach(sorted) { book in tile(book) }
                    }
                } else {
                    results
                }
            }
            .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var sorted: [Book] {
        switch sort {
        case "title": model.books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "author": model.books.sorted { ($0.author, $0.title) < ($1.author, $1.title) }
        default: model.books.sorted { ($0.lastPlayed ?? $0.added) > ($1.lastPlayed ?? $1.added) }
        }
    }

    /// Books begun and not finished, the last played first.
    private var begun: [Book] {
        model.books.filter { $0.lastPlayed != nil && !$0.finished }.sorted { $0.lastPlayed! > $1.lastPlayed! }
    }

    @ViewBuilder private var shelf: some View {
        if let first = begun.first {
            Text("Continue").font(.system(size: 20, weight: .bold)).padding(.bottom, 12)
            let seconds = model.seconds(into: first), index = chapterIndex(at: seconds, in: first.chapters)
            let end = index + 1 < first.chapters.count ? first.chapters[index + 1].start : first.duration
            let playing = model.player.book?.id == first.id && model.player.isPlaying
            HStack(spacing: 12) {
                HStack(spacing: 14) {
                    CoverView(book: first, model: model).frame(width: 104, height: 104).clipShape(.rect(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(first.title).font(.system(size: 19, weight: .bold)).lineLimit(2)
                        Text(first.chapters[index].title == first.title ? first.author : first.chapters[index].title).font(.system(size: 14.5)).foregroundStyle(.secondary).lineLimit(1)
                        Text("\(Words.length(end - seconds)) left in chapter").font(.system(size: 14.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        ProgressView(value: model.fraction(of: first)).tint(.primary).padding(.top, 6)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
                .onTapGesture { Task { await model.open(first) } }
                Button {
                    if playing { model.player.pause() } else { Task { await model.play(first) } }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 22)).frame(width: 58, height: 58)
                        .background(Color.primary, in: .circle).foregroundStyle(Theme.ground)
                }
                .accessibilityLabel(playing ? "Pause \(first.title)" : "Play \(first.title)")
            }
            .padding(14)
            .background(Theme.card, in: .rect(cornerRadius: 26))
            .shadow(color: .black.opacity(0.1), radius: 14, y: 8)
            if begun.count > 1 {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(begun.dropFirst().prefix(4)) { book in
                        Button { Task { await model.open(book) } } label: {
                            HStack(spacing: 10) {
                                CoverView(book: book, model: model).frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(book.title).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                                    Text("\(Words.length(book.duration - model.seconds(into: book))) left").font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(8).background(Theme.card, in: .rect(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 12)
            }
            Color.clear.frame(height: 26)
        }
    }

    private func tile(_ book: Book) -> some View {
        Button { Task { await model.open(book) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                CoverView(book: book, model: model).clipShape(.rect(cornerRadius: 10))
                    .overlay(alignment: .bottomTrailing) { ring(model.fraction(of: book)).padding(7) }
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 8)
                Text(book.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.top, 9)
                Text(book.author).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Mark as finished") { Task { await model.setFinished(book, true) } }
            Button("Mark as not started") { Task { await model.setFinished(book, false) } }
            Divider()
            Button("Remove from this iPhone", role: .destructive) { removing = book }
        }
        .accessibilityLabel("\(book.title), \(book.author)")
    }

    @ViewBuilder private func ring(_ fraction: Double) -> some View {
        if fraction >= 1 {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 30, height: 30).background(.black.opacity(0.55), in: .circle)
        } else if fraction > 0.005 {
            ZStack {
                Circle().stroke(.white.opacity(0.3), lineWidth: 2.6)
                Circle().trim(from: 0, to: fraction).stroke(.white, style: StrokeStyle(lineWidth: 2.6, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: 17, height: 17).frame(width: 30, height: 30).background(.black.opacity(0.55), in: .circle)
        }
    }

    private var results: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let found: [(Book, String)] = model.books.compactMap { book in
            if book.title.localizedCaseInsensitiveContains(q) { return (book, book.author) }
            if book.author.localizedCaseInsensitiveContains(q) { return (book, book.author) }
            if book.narrator.localizedCaseInsensitiveContains(q) { return (book, "Narrated by \(book.narrator)") }
            if let series = book.series, series.localizedCaseInsensitiveContains(q) { return (book, series) }
            return nil
        }
        return VStack(alignment: .leading, spacing: 0) {
            if found.isEmpty { Text("No book matches \u{201C}\(q)\u{201D}.").foregroundStyle(.secondary).padding(.top, 8) }
            ForEach(found, id: \.0.id) { book, line in
                Button { Task { await model.open(book) } } label: {
                    HStack(spacing: 14) {
                        CoverView(book: book, model: model).frame(width: 54, height: 54).clipShape(.rect(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(book.title).font(.system(size: 16.5, weight: .semibold)).lineLimit(1)
                            Text(line).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 9).contentShape(.rect)
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
    }
}
