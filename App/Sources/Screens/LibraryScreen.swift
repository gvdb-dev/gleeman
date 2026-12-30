import GleemanKit
import SwiftUI
import UniformTypeIdentifiers

/// The books on this phone: carry on at the top, everything beneath.
struct LibraryScreen: View {
    @Bindable var model: Model
    @AppStorage("librarySort") private var sort = "recent"
    /// Whether the library shows only the books that are on this phone.
    @AppStorage("onlyHere") private var onlyHere = false
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    /// Whether the listening card shows at the bottom.
    @AppStorage("listeningCard") private var listeningCard = true
    @State private var query = ""
    @State private var settings = false
    @State private var removing: Book?
    /// The series whose list is open, by its name.
    @State private var opened: String?
    @State private var adding = false
    @FocusState private var searching: Bool

    var body: some View {
        ZStack {
            Theme.ground.ignoresSafeArea()
            if !model.loaded { Color.clear } else if model.books.isEmpty { empty } else if let series = openSeries {
                SeriesList(model: model, series: series, removing: $removing) { opened = nil }.transition(.move(edge: .trailing))
            } else { full }
        }
        .animation(.snappy(duration: 0.28), value: opened)
        // The fetching line floats above the player's bar, so that the list does not jump under a finger when it comes and goes.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if !model.queue.isEmpty { fetchingLine.padding(.horizontal, 22).transition(.move(edge: .bottom).combined(with: .opacity)) }
                MiniBar(model: model) { model.showingCover = true }
            }
            .animation(.snappy(duration: 0.25), value: model.queue.isEmpty)
        }
        .sheet(isPresented: $settings) { SettingsScreen(model: model) }
        .sheet(isPresented: $adding) { AddBooksScreen(model: model) }
        .confirmationDialog("Remove \u{201C}\(removing?.title ?? "")\u{201D} from \(removing?.link == nil ? "this iPhone" : "the library")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let book = removing { Task { await model.remove(book) } } }
        } message: {
            Text(removing?.link == nil ? "Your marks, your place and your book map are kept." : "The file stays in its folder. Your marks, your place and your book map are kept.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Library").font(.system(size: 34, weight: .bold)).tracking(-0.8).accessibilityAddTraits(.isHeader)
            Spacer()
            if !model.books.isEmpty {
                round("gearshape", "Settings") { settings = true }
                SortMenu()
            } else {
                round("gearshape", "Settings") { settings = true }
            }
            round("plus", "Add books") { adding = true }
        }
        .frame(height: 52)
    }


    private func round(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { roundLabel(symbol) }.accessibilityLabel(name)
    }

    private var empty: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 6)
            Spacer(minLength: 24)
            Text("Your books will be here.").font(.system(size: 30, design: .serif)).multilineTextAlignment(.center).padding(.bottom, 12)
            Text("Add audiobook files you own: M4B, M4A or MP3.").font(.system(size: 17)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.bottom, 26)
            Button { adding = true } label: {
                Label("Add books", systemImage: "plus").font(.system(size: 17, weight: .semibold)).padding(.horizontal, 26).frame(height: 54)
                    .background(Color.primary, in: .capsule).foregroundStyle(Theme.ground)
            }
            SampleOffer(model: model).padding(.top, 34)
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
                    if let sample = model.sampleBook, model.books.count > 1 { SampleCard(model: model, sample: sample) }
                    ContinueShelf(model: model, removing: $removing)
                    MarksCard(model: model)
                    HStack(spacing: 8) {
                        Text("All books").font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        if !model.away.isEmpty { hereSwitch }
                    }
                    .padding(.bottom, 12)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible())], spacing: 22) {
                        ForEach(GleemanKit.shelf(sorted)) { item in
                            switch item {
                            case .book(let book): tile(book)
                            case .series(let series): stack(series)
                            }
                        }
                        if model.books.count == 1, model.sampleBook != nil { addYours }
                    }
                    if listeningCard { ListeningCard(model: model).padding(.top, 34) }
                    if !model.removed.isEmpty { RemovedRow(model: model).padding(.top, 26) }
                } else {
                    results
                }
            }
            .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// All books, or only the ones that play without a connection, with how many those are.
    private var hereSwitch: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { only in
                let on = onlyHere == only
                Button { withAnimation(.snappy(duration: 0.2)) { onlyHere = only } } label: {
                    Text(only ? "On this iPhone \u{00B7} \(model.books.count - model.away.count)" : "All").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(on ? (dark ? Color.white.opacity(0.18) : Theme.card) : Color.clear, in: .rect(cornerRadius: 8))
                        .frame(minHeight: 40).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 2).background(Theme.field.clipShape(.rect(cornerRadius: 10)).padding(.vertical, 4))
    }

    /// Shown while books are being fetched: how many, how much is left, and a way to stop.
    private var fetchingLine: some View {
        let line = model.fetchingLine
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title).font(.system(size: 15, weight: .semibold))
                Text(line.detail).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            Button("Stop") { model.stopAllFetching() }.font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.primary).frame(minWidth: 44, minHeight: 44)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 4)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
        .accessibilityElement(children: .contain)
    }

    private var shown: [Book] { onlyHere && !model.away.isEmpty ? model.books.filter { !model.away.contains($0.id) } : model.books }

    private var sorted: [Book] {
        let books = shown
        return switch sort {
        case "title": books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "author": books.sorted { ($0.author, $0.title) < ($1.author, $1.title) }
        default: books.sorted { ($0.lastPlayed ?? $0.added) > ($1.lastPlayed ?? $1.added) }
        }
    }

    /// The open series as the library has it now, so its ticks and lines keep up.
    private var openSeries: Series? {
        guard let opened else { return nil }
        for case .series(let series) in GleemanKit.shelf(model.books) where series.name == opened { return series }
        return nil
    }

    /// A series as one fanned stack, with the next book to hear on top.
    private func stack(_ series: Series) -> some View {
        let top = series.top, behind = Array(series.books.filter { $0.id != top.id }.prefix(2))
        return Button { searching = false; opened = series.name } label: {
            VStack(alignment: .leading, spacing: 0) {
                GeometryReader { geo in
                    let side = geo.size.width * 0.8
                    ZStack(alignment: .bottomLeading) {
                        ForEach(Array(behind.enumerated().reversed()), id: \.element.id) { index, book in
                            CoverView(book: book, model: model).faded(model.away.contains(book.id)).frame(width: side, height: side).clipShape(.rect(cornerRadius: 9))
                                .overlay(Color.black.opacity(index == 0 ? 0.07 : 0.14).clipShape(.rect(cornerRadius: 9)))
                                .rotationEffect(.degrees(index == 0 ? 4 : 8))
                                .offset(x: side * (index == 0 ? 0.075 : 0.14), y: -side * (index == 0 ? 0.085 : 0.16))
                                .shadow(color: .black.opacity(0.2), radius: 5, y: 3)
                        }
                        CoverView(book: top, model: model).faded(model.away.contains(top.id)).frame(width: side, height: side).clipShape(.rect(cornerRadius: 9))
                            .shadow(color: .black.opacity(0.28), radius: 8, y: 6)
                    }
                    .frame(width: geo.size.width, height: geo.size.width, alignment: .bottomLeading)
                }
                .aspectRatio(1, contentMode: .fit)
                Text(series.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.top, 9)
                Text("\(series.books.count) books · \(top.author)").font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(["\(series.name), series, \(series.books.count) books", spokenLength(of: series.books.map { model.duration(of: $0) })].compactMap { $0 }.joined(separator: ", "))
    }

    /// Beside the sample while it is the only book: the way to one's own.
    private var addYours: some View {
        Button { adding = true } label: {
            // As big as a cover, at the top of its row like the covers.
            RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 24, weight: .light))
                        Text("Add your books").font(.system(size: 14))
                    }
                    .foregroundStyle(.secondary)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func tile(_ book: Book) -> some View {
        // A book that is not on this phone is faded, so that what plays without a connection stands out.
        let away = model.away.contains(book.id)
        return Button { model.showPage(book) } label: {
            VStack(alignment: .leading, spacing: 0) {
                CoverView(book: book, model: model).faded(away).clipShape(.rect(cornerRadius: 10))
                    .overlay(alignment: .bottomTrailing) { PlaceRing(model: model, book: book).padding(7) }
                    .overlay(alignment: .bottomLeading) {
                        if book.sample == true {
                            Text("SAMPLE").font(.system(size: 11, weight: .bold)).tracking(0.3).padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.white.opacity(0.9), in: .rect(cornerRadius: 8)).foregroundStyle(.black).padding(10)
                        }
                    }
                    .shadow(color: .black.opacity(away ? 0.1 : 0.22), radius: 10, y: 8)
                Text(book.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.top, 9)
                Text(model.whereLine(book) ?? [book.author, model.seriesLine(book, numberFirst: false)?.replacingOccurrences(of: " · Book", with: ", Book")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { BookMenu(model: model, book: book, removing: $removing) }
        .accessibilityLabel("\(book.title), \(book.author)\(model.whereLine(book).map { ", \($0)" } ?? "")")
        .modifier(SpokenPlace(model: model, book: book))
        // Over the cover's corner and outside the book's own button, so a tap on the cloud fetches and does not open.
        .overlay(alignment: .topTrailing) { CloudMark(model: model, book: book).padding(1) }
    }

    private var results: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        // A series whose name matches comes first, then its books in order, then everything else that matches.
        let named: [Series] = GleemanKit.shelf(model.books).compactMap { if case .series(let series) = $0, series.name.localizedCaseInsensitiveContains(q) { series } else { nil } }
        let inNamed = Set(named.flatMap { $0.books.map(\.id) })
        let found: [(Book, String)] = model.books.filter { !inNamed.contains($0.id) }.compactMap { book in
            if book.title.localizedCaseInsensitiveContains(q) { return (book, book.author) }
            if book.author.localizedCaseInsensitiveContains(q) { return (book, book.author) }
            if book.narrator.localizedCaseInsensitiveContains(q) { return (book, "Narrated by \(book.narrator)") }
            if let series = book.series, series.localizedCaseInsensitiveContains(q) { return (book, model.seriesLine(book, numberFirst: false) ?? series) }
            return nil
        }
        return LazyVStack(alignment: .leading, spacing: 0) {
            if found.isEmpty && named.isEmpty { Text("No book matches \u{201C}\(q)\u{201D}.").foregroundStyle(.secondary).padding(.top, 8) }
            ForEach(named) { series in
                Button { searching = false; query = ""; opened = series.name } label: {
                    row(cover: series.top, title: series.name, line: "Series · \(series.books.count) books", stacked: true)
                }
                .buttonStyle(.plain)
                Divider()
                ForEach(series.books) { book in
                    Button { searching = false; model.showPage(book) } label: { row(cover: book, title: book.title, line: model.whereLine(book) ?? model.seriesLine(book, numberFirst: false) ?? book.author) }.buttonStyle(.plain)
                    Divider()
                }
            }
            ForEach(found, id: \.0.id) { book, line in
                Button { searching = false; model.showPage(book) } label: { row(cover: book, title: book.title, line: model.whereLine(book) ?? line) }.buttonStyle(.plain)
                Divider()
            }
        }
    }

    private func row(cover: Book, title: String, line: String, stacked: Bool = false) -> some View {
        HStack(spacing: 14) {
            ZStack {
                if stacked {
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.22)).frame(width: 44, height: 44).rotationEffect(.degrees(8)).offset(x: 7, y: -6)
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.38)).frame(width: 44, height: 44).rotationEffect(.degrees(4)).offset(x: 3, y: -3)
                }
                CoverView(book: cover, model: model).faded(!stacked && model.away.contains(cover.id)).frame(width: stacked ? 44 : 54, height: stacked ? 44 : 54).clipShape(.rect(cornerRadius: 6)).offset(x: stacked ? -4 : 0, y: stacked ? 4 : 0)
            }
            .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16.5, weight: .semibold)).lineLimit(1)
                Text(line).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9).contentShape(.rect)
    }
}

// A view of its own, as is the ring on a cover: they follow the place while a book plays, and nothing else is drawn or sorted again for that.

/// Books begun and not finished, the last played first.
private struct ContinueShelf: View {
    let model: Model
    @Binding var removing: Book?

    var body: some View {
        let begun = inProgress(model.books)
        if let first = begun.first {
            Text("Continue").font(.system(size: 20, weight: .bold)).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
            let seconds = model.seconds(into: first), index = chapterIndex(at: seconds, in: first.chapters)
            let end = index + 1 < first.chapters.count ? first.chapters[index + 1].start : first.duration
            let playing = model.player.book?.id == first.id && model.player.isPlaying
            HStack(spacing: 12) {
                HStack(spacing: 14) {
                    CoverView(book: first, model: model).frame(width: 104, height: 104).clipShape(.rect(cornerRadius: 10)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        if let line = model.seriesLine(first) { Text(line).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
                        Text(first.title).font(.system(size: 19, weight: .bold)).lineLimit(2)
                        Text(first.chapter(at: seconds).title == first.title ? first.author : first.chapter(at: seconds).title).font(.system(size: 14.5)).foregroundStyle(.secondary).lineLimit(1)
                        Text("\(Words.length(listenersTime(end - seconds, speed: model.speed(of: first)))) left\(first.sample == true ? "\u{00A0}\u{00B7} Sample" : " in chapter")").font(.system(size: 14.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        ProgressView(value: model.fraction(of: first)).tint(.primary).padding(.top, 6)
                            // The time above is the chapter’s, so this says what it is of.
                            .accessibilityElement(children: .ignore).accessibilityLabel(bookPercentWords(model.fraction(of: first)))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
                .onTapGesture { Task { await model.open(first) } }
                .readsAsButton("Opens the player") { Task { await model.open(first) } }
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
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 26))
            .contextMenu { BookMenu(model: model, book: first, removing: $removing) }
            .shadow(color: .black.opacity(0.1), radius: 14, y: 8)
            if begun.count > 1 {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(begun.dropFirst().prefix(4)) { book in
                        Button { Task { await model.open(book) } } label: {
                            HStack(spacing: 10) {
                                CoverView(book: book, model: model).frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(book.title).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                                    Text("\(Words.length(listenersTime(book.duration - model.seconds(into: book), speed: model.speed(of: book)))) left").font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(8).background(Theme.card, in: .rect(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                        .contentShape(.contextMenuPreview, .rect(cornerRadius: 18))
                        .contextMenu { BookMenu(model: model, book: book, removing: $removing) }
                    }
                }
                .padding(.top, 12)
            }
            Color.clear.frame(height: 26)
        }
    }
}

/// After a book's name, VoiceOver says how long it is, or once it is begun how much is left, as the ring on its cover shows.
/// Its own place in the tree, as the ring is: only this follows the place while the book plays.
private struct SpokenPlace: ViewModifier {
    let model: Model
    let book: Book

    func body(content: Content) -> some View {
        let fraction = model.fraction(of: book), length = model.duration(of: book)
        let left = listenersTime(length - model.seconds(into: book), speed: model.speed(of: book))
        content.accessibilityValue(fraction >= 1 ? "Finished" : fraction > 0.005 ? spokenLength(left).map { "\($0) left" } ?? "" : spokenLength(length) ?? "")
    }
}

/// How far into a book the listener is, on its cover.
private struct PlaceRing: View {
    let model: Model
    let book: Book

    var body: some View {
        let fraction = model.fraction(of: book)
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
}

/// What a long press on a book offers, wherever the book is shown.
/// The library's round button label.
private func roundLabel(_ symbol: String) -> some View {
    Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
}

// The two header menus are views of their own: the library redraws twice a second while a book plays (the Continue
// card's time left), and a menu rebuilt while it is open pulses.

struct SortMenu: View {
    @AppStorage("librarySort") private var sort = "recent"

    var body: some View {
        Menu {
            Picker("Sort", selection: $sort) {
                Text("Recent").tag("recent")
                Text("Title").tag("title")
                Text("Author").tag("author")
            }
        } label: { roundLabel("arrow.up.arrow.down") }
        .accessibilityLabel("Sort")
    }
}

struct BookMenu: View {
    let model: Model
    let book: Book
    @Binding var removing: Book?

    var body: some View {
        if book.link != nil {
            // Ticked while the book has, or is to have, a copy on this phone.
            Toggle(isOn: .init(get: { book.keep ?? !model.away.contains(book.id) }, set: { keep in Task { await model.setKeep(book, keep) } })) {
                Text("Keep on this iPhone")
                Text(model.keepNote(book))
            }
            let series = Keeping.series(of: book, in: model.books).filter { $0.link != nil }
            if series.count > 1, let name = book.series {
                Button { Task { await model.fetchAhead(series) } } label: {
                    Text("Keep the whole series")
                    Text(([name, "\(series.count) books"] + [series.compactMap { model.size(of: $0) }].filter { $0.count == series.count }.map { Fetching.size($0.reduce(0, +)) }).joined(separator: ", ") + ".")
                }
            }
            Divider()
        }
        if !book.isWaiting {
            Button(book.text == nil ? "Add the book\u{2019}s text" : "The book\u{2019}s text") { model.textSheet = book.id }
            Divider()
        }
        // The people in this book's map, whatever its book rule says. Shows what the book shows now.
        if model.bookMaps {
        Toggle("Show people", isOn: .init(get: { castOn(showCast: book.showCast, kind: model.castKinds[book.id] ?? nil) },
                                        set: { on in Task { await model.setShowCast(book, on) } }))
        Divider()
        }
        Button("Mark as finished") { Task { await model.setFinished(book, true) } }
        Button("Mark as not started") { Task { await model.setFinished(book, false) } }
        // For when Gleeman's guess about which files are one book was wrong.
        if book.files.count > 1 {
            Divider()
            Button { Task { await model.split(book) } } label: {
                Text("Split into \(book.files.count) books")
                Text("One for each file.")
            }
        } else if case let mates = Parts.mates(of: book, in: model.books), !mates.isEmpty {
            Divider()
            Button { Task { await model.join(book) } } label: {
                Text("Join into one book")
                Text("With the \(mates.count == 1 ? "other file" : "\(mates.count) other files") \(book.link == nil ? "that \(mates.count == 1 ? "goes" : "go") with it" : "in its folder").")
            }
        }
        Divider()
        Button(book.link == nil ? "Remove from this iPhone" : "Remove from the library", role: .destructive) { removing = book }
    }
}

/// On the cover of a linked book that is not on this phone: a cloud to tap to fetch it, or a ring that fills while it arrives.
/// A tap on the ring stops that book.
struct CloudMark: View {
    let model: Model
    let book: Book
    var size: CGFloat = 30

    var body: some View {
        let fetching = model.fetching.contains(book.id), queued = model.queue.contains(book.id)
        if fetching || queued {
            Button { model.stopFetching(book.id) } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.3), lineWidth: size * 0.1)
                    if let arrived = model.arrived[book.id] {
                        Circle().trim(from: 0, to: max(0.02, arrived)).stroke(.white, style: .init(lineWidth: size * 0.1, lineCap: .round)).rotationEffect(.degrees(-90))
                    } else if fetching {
                        ProgressView().controlSize(.mini).tint(.white).environment(\.colorScheme, .dark)
                    }
                }
                .padding(size * 0.2).frame(width: size, height: size).background(.black.opacity(0.55), in: .circle)
                .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fetching ? "Being fetched. Stop" : "Waiting to be fetched. Stop")
        } else if model.away.contains(book.id) {
            Button { Task { await model.fetchAhead([book]) } } label: {
                Image(systemName: "icloud.fill").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white).frame(width: size, height: size)
                    .background(.black.opacity(0.55), in: .circle)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not on this iPhone. Fetch \(book.title)")
        }
    }
}

/// The books of one series, in reading order.
struct SeriesList: View {
    let model: Model
    let series: Series
    @Binding var removing: Book?
    let close: () -> Void

    var body: some View {
        let current = series.top
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: close) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
                }
                .accessibilityLabel("Library").frame(height: 52).padding(.bottom, 4)
                Text(series.name).font(.system(size: 30, weight: .bold)).tracking(-0.7).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text([series.books[0].author, "\(series.books.count) books", Words.length(series.duration)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 3).padding(.bottom, 18)
                ForEach(series.books) { book in
                    row(book, current: book.id == current.id && !book.finished)
                    Divider()
                    if let words = gapWords(series.missing(after: book)) {
                        Text(words).font(.system(size: 13.5)).foregroundStyle(.secondary).padding(.vertical, 10).padding(.leading, 35)
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 24)
        }
        .background(Theme.ground)
        .gesture(DragGesture(minimumDistance: 30).onEnded { if $0.translation.width > 90, abs($0.translation.height) < 70, $0.startLocation.x < 60 { close() } })
    }

    private func row(_ book: Book, current: Bool) -> some View {
        let fraction = model.fraction(of: book), seconds = model.seconds(into: book)
        let playing = model.player.book?.id == book.id && model.player.isPlaying
        let begun = !book.finished && fraction > 0.005
        let marks = SeriesRow.marks(next: current, begun: begun, finished: book.finished)
        return HStack(spacing: 13) {
            HStack(spacing: 13) {
                Text(book.seriesNumber.map(numberWords) ?? "").font(.system(size: 17, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6).frame(width: 22)
                CoverView(book: book, model: model).faded(model.away.contains(book.id)).frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true)
                    .overlay(alignment: .topTrailing) { CloudMark(model: model, book: book, size: 22).padding(-7) }.shadow(color: .black.opacity(0.2), radius: 6, y: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    Text("\(Text(marks.next ? "Next \u{00B7} " : "").fontWeight(.semibold).foregroundStyle(Color.primary))\(model.whereLine(book) ?? (book.isWaiting ? "Not fetched yet" : book.finished ? "Finished · \(Words.length(book.duration))" : begun ? "\(Words.length(listenersTime(book.duration - seconds, speed: model.speed(of: book)))) left" : Words.length(book.duration)))")
                        .font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    if begun { ProgressView(value: fraction).tint(.primary).frame(width: 120).padding(.top, 5) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
            .onTapGesture { model.showPage(book) }
            .readsAsButton("Opens the book\u{2019}s page") { model.showPage(book) }
            if book.finished {
                Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary).frame(width: 40, height: 40).accessibilityLabel("Finished")
            } else {
                Button {
                    if playing { model.player.pause() } else { Task { await model.play(book) } }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 14)).frame(width: 40, height: 40)
                        .background(marks.dark ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Theme.field), in: .circle)
                        .foregroundStyle(marks.dark ? Theme.ground : Color.primary)
                }
                .accessibilityLabel(playing ? "Pause \(book.title)" : "Play \(book.title)")
            }
        }
        .accessibilityValue(marks.next ? "Next" : marks.dark ? "Under way" : "")
        .padding(.vertical, 11)
        .contextMenu { BookMenu(model: model, book: book, removing: $removing) }
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// A cover of a book that is not on this phone: washed out, so that what plays without a connection stands out.
    func faded(_ away: Bool) -> some View {
        saturation(away ? 0.3 : 1).overlay { if away { Theme.ground.opacity(0.52) } }
    }
}
