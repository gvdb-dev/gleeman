import GleemanKit
import SwiftUI

/// What a book's page is made from, read once off the main actor and again when something changes.
private struct BookFacts {
    var catchUp: CatchUp?
    /// Away long enough for Previously.
    var due = false
    var cast: CastLoad?
    var about: String?
    var bytes: Int64?
    var place = 0.0
}

/// A book's own page: the way in, where you were, and what the book has. Opened from All books, a series or search, and by the
/// title on Now Playing. A row shows only when it has something, and nothing on it comes from past the listener's place.
struct BookPage: View {
    let model: Model
    let id: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var facts: BookFacts?
    @State private var sheet: Sheet?
    @State private var removing: Book?
    /// The title has gone under the bar, which then says it.
    @State private var scrolled = false
    @State private var wholeAbout = false

    private enum Sheet: String, Identifiable {
        case cast, marks, chapters
        var id: String { rawValue }
    }

    private var book: Book? { model.books.first { $0.id == id } }

    var body: some View {
        Group {
            if let book { page(book) } else { Theme.ground.ignoresSafeArea() }
        }
        .navigationTitle(book?.title ?? "").navigationBarTitleDisplayMode(.inline)
        // Removed from the library: there is no page to stay on.
        .onChange(of: book == nil) { _, gone in if gone { dismiss() } }
    }

    private func page(_ book: Book) -> some View {
        let look = model.look(for: book), all = GleemanKit.series(of: book, in: model.books)
        let marks = model.allMarks.filter { $0.book == id }
        // Read with the rest: the player's own place moves twice a second, and would draw the whole page again each time.
        let place = facts?.place ?? model.progress[id] ?? 0
        // Left part way again after it was finished, it is a book under way.
        let done = book.finished && BookPageButton(away: false, queued: false, arrived: nil, finished: true, seconds: place, duration: book.duration, playing: false) == .again
        let begun = !done && place > 0.005 * book.duration && book.duration > 0
        return GeometryReader { screen in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    top(book, all)
                    BookPageAction(model: model, book: book).padding(.top, 18)
                    if done {
                        if let newest = marks.first { yourMarks(newest, marks.count) }
                        if let next = GleemanKit.next(after: book, in: model.books), let name = book.series { nextUp(next, name) }
                    } else if begun, !(model.player.book?.id == id && model.player.isPlaying), let catchUp = facts?.catchUp, !catchUp.lastLines.isEmpty {
                        whereWasI(book, catchUp)
                    }
                    let about = about(book)
                    if !begun && !done { about }
                    rows(book, marks, done: done, begun: begun).padding(.top, 16)
                    if begun || done { about }
                    if let all { series(all) }
                    foot(book)
                }
                .padding(.horizontal, 22).padding(.bottom, 28)
                .background(alignment: .top) { CoverWash(look: look, above: screen.safeAreaInsets.top) }
            }
            // The cover stands beside the round buttons, not under them.
            .contentMargins(.top, -40, for: .scrollContent)
            // At the top the bar's blur would smear the cover beside the buttons.
            .scrollEdgeEffectHidden(!scrolled, for: .top)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 226 } action: { scrolled = $1 }
        }
        .background(Theme.ground)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(book.title).font(.system(size: 17, weight: .semibold)).lineLimit(1).opacity(scrolled ? 1 : 0).accessibilityHidden(!scrolled)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu { BookMenu(model: model, book: book, removing: $removing) } label: { Image(systemName: "ellipsis") }.accessibilityLabel("More")
            }
        }
        .toolbarColorScheme(scrolled || look.pale ? nil : .dark, for: .navigationBar)
        .animation(.easeOut(duration: 0.15), value: scrolled)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Only another book's: this one has its own button above.
            if let open = model.player.book, open.id != id { MiniBar(model: model) { model.showingCover = true } }
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .cast:
                CastScreen(model: model, book: book, back: { sheet = nil }, done: { sheet = nil; model.showingCover = true }).presentationDragIndicator(.visible)
            case .marks: MarksScreen(model: model, other: book)
            case .chapters: BookChapters(model: model, book: book)
            }
        }
        .confirmationDialog("Remove \u{201C}\(book.title)\u{201D} from \(book.link == nil ? "this iPhone" : "the library")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await model.remove(book) } }
        } message: {
            Text(book.link == nil ? "Your marks, your place and your book map are kept." : "The file stays in its folder. Your marks, your place and your book map are kept.")
        }
        .task(id: Reading(book: book, marks: marks.count, playing: model.player.book?.id == id && model.player.isPlaying, covered: model.showingCover, kind: model.castKinds[id] ?? nil, sheet: sheet?.rawValue,
                          away: model.away.contains(id), maps: model.mapsUsed)) {
            await read(book)
        }
    }

    /// What the page is read again for.
    private struct Reading: Equatable {
        var book: Book
        var marks: Int
        var playing: Bool
        var covered: Bool
        var kind: CastShown?
        var sheet: String?
        var away: Bool
        var maps: Int
    }

    private func read(_ book: Book) async {
        // Under the playing screen or a sheet nothing is seen, and it is read again when that closes.
        guard !model.showingCover, sheet == nil else { return }
        let folder = model.library.folder(for: book.id), known = model.size(of: book)
        let records = await Comeback.records(model, book)
        async let glance = Comeback.glance(model, book, records)
        let marks = model.allMarks.filter { $0.book == book.id }
        async let cast = model.bookMaps ? CastLoad.load(MapDoor(book, in: model.library), listened: records.listened, place: records.place, marks: marks, showCast: book.showCast, passages: false) : nil
        async let rest = Self.beside(book, folder, known: known, here: !model.away.contains(book.id) && !book.isWaiting)
        let made = await (glance: glance, cast: cast, rest: rest)
        guard !Task.isCancelled else { return }
        facts = BookFacts(catchUp: made.glance.catchUp, due: made.glance.due, cast: made.cast, about: made.rest.about, bytes: made.rest.bytes, place: records.place)
        if made.glance.due, made.glance.catchUp.replay != nil { model.comeback.seen(book.id) }
    }

    /// What the book is about, asked of its file the first time, and how much room its files take.
    @concurrent private nonisolated static func beside(_ book: Book, _ folder: URL, known: Int64?, here: Bool) async -> (about: String?, bytes: Int64?) {
        var about: String?
        switch BookAbout.read(folder) {
        case .text(let text): about = text
        case .none: break
        case .notAsked:
            if here, let file = book.files.first {
                about = await BookAbout.said(byFile: folder.appending(path: file.name))
                try? BookAbout.write(about, folder)
            }
        }
        let bytes = known ?? (here ? book.files.reduce(0) { $0 + Int64((try? folder.appending(path: $1.name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) } : nil)
        return (about, bytes)
    }

    // MARK: The top

    private func top(_ book: Book, _ all: Series?) -> some View {
        VStack(spacing: 0) {
            CoverView(book: book, model: model).frame(width: 204, height: 204).clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
                .shadow(color: .black.opacity(0.35), radius: 17, y: 14)
            Text(book.title).font(.system(size: 26, weight: .bold)).tracking(-0.5).padding(.top, 18).accessibilityAddTraits(.isHeader)
            if !book.author.isEmpty { Text(book.author).font(.system(size: 15.5)).padding(.top, 4) }
            Group {
                if !book.narrator.isEmpty { Text("Read by \(book.narrator)") }
                if let name = book.series, !name.trimmingCharacters(in: .whitespaces).isEmpty {
                    let number = numberInSeries(book, in: all?.books ?? [])
                    Text("\(Text(name).fontWeight(.semibold).foregroundStyle(Color.primary))\(number.map { ", " + $0 } ?? "")")
                }
            }
            .font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    // MARK: Where you were

    @ViewBuilder private func whereWasI(_ book: Book, _ catchUp: CatchUp) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                heading("Where was I?")
                Spacer()
                if facts?.due == true, let replay = catchUp.replay { PreviouslyPill(model: model, book: book, replay: replay) }
            }
            .frame(minHeight: 36)
            Text("\u{201C}\(catchUp.lastLines.joined(separator: " "))\u{201D}").font(.system(size: 17, design: .serif)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 18)
    }

    private func yourMarks(_ newest: Mark, _ count: Int) -> some View {
        Button { sheet = .marks } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    heading("Your marks")
                    Spacer()
                    if count > 1 { Text("All \(count)").font(.system(size: 14.5, weight: .semibold)).padding(.horizontal, 14).frame(height: 36).background(Theme.field, in: .capsule) }
                }
                MarkWords(mark: newest, lines: 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.top, 18).accessibilityHint("Opens this book\u{2019}s marks")
    }

    private func nextUp(_ next: Book, _ name: String) -> some View {
        Button { model.showPage(next) } label: {
            VStack(alignment: .leading, spacing: 8) {
                heading("Next in \(name)")
                HStack(spacing: 12) {
                    CoverView(book: next, model: model).faded(model.away.contains(next.id)).frame(width: 62, height: 62).clipShape(.rect(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(next.title).font(.system(size: 16.5, weight: .semibold)).lineLimit(2)
                        Text([next.seriesNumber.map { "Book \(numberWords($0))" }, model.whereLine(next) ?? left(next)].compactMap { $0 }.joined(separator: " \u{00B7} "))
                            .font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 6)
                    chevron
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.top, 22)
    }

    private func left(_ book: Book) -> String {
        let seconds = model.seconds(into: book), time = Words.length(listenersTime(book.duration - seconds, speed: model.speed(of: book)))
        return model.fraction(of: book) > 0.005 ? "\(time) left" : Words.length(book.duration)
    }

    // MARK: What the book has

    @ViewBuilder private func rows(_ book: Book, _ marks: [Mark], done: Bool, begun: Bool) -> some View {
        let chapter = chapterIndex(at: facts?.place ?? model.progress[id] ?? 0, in: book.chapters)
        VStack(spacing: 0) {
            if !model.bookMaps {
            } else if let cast = facts?.cast, let words = cast.words {
                row("Book map", cast.hasKept ? words : castWords(cast.members.map(\.person.name), finished: done) ?? words) { sheet = .cast }
            } else if facts?.cast?.waits == true {
                row("Book map", facts?.cast?.waitsWords ?? "") { sheet = .cast }
            }
            if let newest = marks.first, !done { row("Marks", "\(marks.count), newest \(dayWords(newest.made, now: .now))") { sheet = .marks } }
            if book.chapters.count > 1 { row("Chapters", begun ? "\(chapter + 1) of \(book.chapters.count)" : "\(book.chapters.count)") { sheet = .chapters } }
            if !done, !book.isWaiting, !model.away.contains(id) {
                if book.text != nil {
                    row("Read along", "Text ready") { Task { await model.readAlong.read(book) } }
                } else {
                    row("Read along", model.readAlong.canListen ? "Starts as you listen" : "Add the book\u{2019}s text") { model.textSheet = id }
                }
            }
            Divider()
        }
    }

    private func row(_ name: String, _ said: String, _ action: @escaping () -> Void) -> some View { BookPageRow(name: name, said: said, action: action) }

    @ViewBuilder private func about(_ book: Book) -> some View {
        if let about = facts?.about {
            VStack(alignment: .leading, spacing: 5) {
                heading("About")
                AboutText(text: about, whole: $wholeAbout)
            }
            .padding(.top, 22)
        }
    }

    private func series(_ all: Series) -> some View {
        let said = seriesStates(all.books) { model.duration(of: $0) > 0 ? (model.progress[$0.id] ?? 0) / model.duration(of: $0) : 0 }
        return VStack(alignment: .leading, spacing: 11) {
            Text("\(Text(all.name).fontWeight(.bold)) \(Text("\(all.books.count) books").foregroundStyle(.secondary))").font(.system(size: 17)).tracking(-0.2)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(all.books) { one in
                            Button { if one.id != id { model.showPage(one) } } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    CoverView(book: one, model: model).faded(model.away.contains(one.id)).frame(width: 112, height: 112).clipShape(.rect(cornerRadius: 9))
                                        .overlay { if one.id == id { RoundedRectangle(cornerRadius: 12).stroke(Color.primary, lineWidth: 2.5).padding(-3.5) } }
                                        .padding(.bottom, 6)
                                    Text(one.title).font(.system(size: 13, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(said[one.id] ?? "").font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                                }
                                .frame(width: 112, alignment: .leading)
                            }
                            .buttonStyle(.plain).id(one.id)
                            .accessibilityAddTraits(one.id == id ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 22).padding(.vertical, 5)
                }
                .frame(height: 182)
                // The book before this one stays in sight, so it is seen that the row goes both ways.
                .onAppear { if let at = all.books.firstIndex(where: { $0.id == id }), at > 1 { proxy.scrollTo(all.books[at - 1].id, anchor: .leading) } }
            }
            .padding(.horizontal, -22)
        }
        .padding(.top, 22)
    }

    private func foot(_ book: Book) -> some View {
        let here = !model.away.contains(id) && !book.isWaiting
        let one = [book.duration > 0 ? Words.length(book.duration) : nil, book.chapters.count > 1 ? "\(book.chapters.count) chapters" : nil,
                   here ? facts?.bytes.map { "\(Fetching.size($0)) on this iPhone" } : nil].compactMap { $0 }.joined(separator: " \u{00B7} ")
        let place = book.link == nil ? nil : model.place(of: book)
        let from = place.flatMap { $0 == "Not on this iPhone" ? nil : $0.firstIndex(of: " ").map { i in " from" + place![i...] } } ?? ""
        return VStack(alignment: .leading, spacing: 3) {
            if !one.isEmpty { Text(one) }
            Text("Added \(dayWords(book.added, now: .now))\(from)")
        }
        .font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().padding(.top, 20)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 17, weight: .bold)).tracking(-0.2).accessibilityAddTraits(.isHeader)
    }

    private var chevron: some View { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary) }
}

/// The cover's colour behind the top of a book's page.
struct CoverWash: View {
    let look: Look
    let above: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            // Carries the colour up behind the clock, and past it when the page is pulled down.
            look.edge.frame(height: 600)
            LinearGradient(stops: [.init(color: look.edge, location: 0), .init(color: look.edge.mix(with: Theme.ground, by: 0.45), location: 0.45), .init(color: Theme.ground, location: 1)],
                           startPoint: .top, endPoint: .bottom).frame(height: 330)
        }
        .offset(y: -600 - above + 40)
        .accessibilityHidden(true)
    }
}

/// One thing a book has, with a word on it, and the way to it.
struct BookPageRow: View {
    let name: String
    let said: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Button(action: action) {
                HStack(spacing: 12) {
                    Text(name).font(.system(size: 16.5, weight: .semibold)).fixedSize()
                    Spacer(minLength: 0)
                    Text(said).font(.system(size: 14.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 54).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        }
    }
}

/// The main button, and the line under it. Views of their own, so only they are drawn again as the book plays.
private struct BookPageAction: View {
    let model: Model
    let book: Book

    var body: some View {
        let seconds = model.seconds(into: book), playing = model.player.book?.id == book.id && model.player.isPlaying
        let away = model.away.contains(book.id) || book.isWaiting
        let now = BookPageButton(away: away, queued: model.queue.contains(book.id) || model.fetching.contains(book.id), arrived: model.arrived[book.id],
                                 finished: book.finished, seconds: seconds, duration: book.duration, playing: playing)
        let left = Words.length(listenersTime(book.duration - seconds, speed: model.speed(of: book)))
        VStack(spacing: 0) {
            switch now {
            case .download: button("arrow.down.to.line", "Download", model.size(of: book).map(Fetching.size)) { Task { await model.fetchAhead([book]) } }
            case .downloading(let part):
                button("stop.fill", "Downloading", part.map { "\(Int(($0 * 100).rounded()))%" }, quiet: true) { model.stopFetching(book.id) }.accessibilityHint("Stops the download")
            case .start: button("play.fill", "Start", nil) { play() }
            case .resume: button("play.fill", "Continue", "\(left) left") { play() }
            case .again: button("play.fill", "Listen again", nil, quiet: true) { play(fromStart: true) }
            case .playing: button("waveform", "Now Playing", "\(left) left") { model.showingCover = true }
            }
            let part = book.duration > 0 ? min(1, seconds / book.duration) : 0
            if now == .resume || now == .playing || (away && !book.finished && part > 0.005) {
                let chapter = book.chapters.isEmpty ? nil : book.chapters[chapterIndex(at: seconds, in: book.chapters)].title
                VStack(spacing: 6) {
                    Capsule().fill(Color.primary.opacity(0.12)).frame(height: 4)
                        .overlay(alignment: .leading) { GeometryReader { geo in Capsule().fill(Color.primary).frame(width: max(4, geo.size.width * part)) } }
                    HStack {
                        Text(chapter == book.title ? "" : chapter ?? "").lineLimit(1)
                        Spacer()
                        Text("\(Int((part * 100).rounded(.down)))%")
                    }
                    .font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.horizontal, 2).padding(.top, 14).accessibilityElement(children: .combine)
            } else if let line = line(away: away) {
                Text(line).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().frame(maxWidth: .infinity).padding(.top, 12)
            }
        }
    }

    private func line(away: Bool) -> String? {
        let length = model.duration(of: book) > 0 ? Words.length(model.duration(of: book)) : nil
        let first = away ? length : book.finished ? book.finishedAt.map { "Finished \(dayWords($0, now: .now))" } ?? "Finished" : nil
        let line = [first, away ? model.place(of: book) : length].compactMap { $0 }
        return line.isEmpty ? nil : line.joined(separator: " \u{00B7} ")
    }

    private func play(fromStart: Bool = false) {
        Task {
            if fromStart { await model.rewind(book) }
            await model.play(book)
            if model.player.book?.id == book.id { model.showingCover = true }
        }
    }

    private func button(_ symbol: String, _ title: String, _ more: String?, quiet: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                Text(title).font(.system(size: 17, weight: .semibold))
                if let more { Text(more).font(.system(size: 17, weight: .medium)).monospacedDigit().opacity(0.66) }
            }
            .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 16)
            .frame(maxWidth: .infinity).frame(height: 54)
            .background(quiet ? AnyShapeStyle(Theme.field) : AnyShapeStyle(Color.primary), in: .capsule)
            .foregroundStyle(quiet ? Color.primary : Theme.ground)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// Previously, beside "Where was I?": play, or stop while it plays.
private struct PreviouslyPill: View {
    let model: Model
    let book: Book
    let replay: ClosedRange<Double>

    var body: some View {
        let previously = model.previously
        let on = previously.book == book.id && previously.range == replay && (previously.playing || previously.preparing)
        let length = replay.upperBound - replay.lowerBound
        Button { if on { previously.stop() } else { model.hear(book, replay) } } label: {
            HStack(spacing: 7) {
                Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 11))
                Text(on ? "Stop" : "Previously").font(.system(size: 14.5, weight: .semibold))
                Text(Words.clock(on ? length * (1 - previously.progress) : length)).font(.system(size: 14.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).frame(height: 36).background(Theme.field, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityLabel(on ? "Stop Previously" : "Previously, \(Words.length(length))")
    }
}

/// Four lines of what the book is about, with More where there is more.
private struct AboutText: View {
    let text: String
    @Binding var whole: Bool
    @State private var short: CGFloat = 0
    @State private var full: CGFloat = 0

    var body: some View {
        let cut = full > short + 1 && !whole
        words.lineLimit(whole ? nil : 4)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !whole { short = $0 } }
            .background(alignment: .top) {
                words.fixedSize(horizontal: false, vertical: true).hidden().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { full = $0 }.accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottomTrailing) {
                if cut {
                    Text("More").font(.system(size: 15.5, weight: .semibold)).padding(.leading, 34)
                        .background(LinearGradient(stops: [.init(color: Theme.ground.opacity(0), location: 0), .init(color: Theme.ground, location: 0.4)], startPoint: .leading, endPoint: .trailing))
                }
            }
            .contentShape(.rect)
            .onTapGesture { if cut || whole { withAnimation(.snappy) { whole.toggle() } } }
            .accessibilityAddTraits(cut ? .isButton : [])
    }

    private var words: some View { Text(text).font(.system(size: 15.5)).lineSpacing(3.5) }
}

/// A book's chapters, for any book. A tap opens the book there.
private struct BookChapters: View {
    let model: Model
    let book: Book
    /// Made once: the page is drawn again as the book plays.
    private let rows: [ChapterRow]
    @Environment(\.dismiss) private var dismiss

    init(model: Model, book: Book) {
        self.model = model
        self.book = book
        rows = chapterRows(book, marksPressedAt: model.allMarks.filter { $0.book == book.id }.map(\.pressed))
    }

    var body: some View {
        let place = model.seconds(into: book), now = chapterIndex(at: place, in: book.chapters), begun = place > 0.005 * book.duration
        VStack(alignment: .leading, spacing: 0) {
            Text("Chapters").font(.system(size: 22, weight: .bold)).padding(.horizontal, 24).padding(.top, 26).accessibilityAddTraits(.isHeader)
            Text("\(book.chapters.count) chapters, \(Words.length(listenersTime(book.duration - (begun ? place : 0), speed: model.speed(of: book))))\(begun ? " left" : "")")
                .font(.system(size: 14.5)).foregroundStyle(.secondary).monospacedDigit().padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, chapter in
                            let here = begun && index == now
                            Button {
                                dismiss()
                                Task { await model.open(book, at: chapter.start) }
                            } label: {
                                HStack(spacing: 12) {
                                    Text("\(index + 1)").font(.system(size: 15)).foregroundStyle(here ? .primary : .secondary).monospacedDigit().frame(width: 30, alignment: .trailing)
                                    Text(chapter.title).font(.system(size: 17, weight: here ? .semibold : .regular)).lineLimit(1).foregroundStyle(begun && index < now ? .secondary : .primary)
                                    Spacer(minLength: 4)
                                    HStack(spacing: 3) { ForEach(0..<min(chapter.marks, 4), id: \.self) { _ in Circle().fill(Theme.mark).frame(width: 6, height: 6) } }
                                    Text(Words.length(chapter.length)).font(.system(size: 15)).foregroundStyle(.secondary).monospacedDigit()
                                }
                                .padding(.horizontal, 12).frame(height: 60)
                                .background(here ? Theme.field : .clear, in: .rect(cornerRadius: 16)).contentShape(.rect)
                            }
                            .buttonStyle(.plain).id(index)
                            .accessibilityLabel("\(chapter.title), \(chapter.marks) marks")
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .onAppear { if begun { proxy.scrollTo(max(0, now - 1), anchor: .top) } }
            }
        }
        .background(Theme.ground)
        .presentationDragIndicator(.visible)
    }
}
