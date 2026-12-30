import GleemanKit
import SwiftUI

extension Model {
    /// Every mark of a book still in the library, the newest made first.
    var marksInLibrary: [Mark] {
        let here = Set(books.map(\.id))
        return allMarks.filter { here.contains($0.book) }
    }
}

/// The Library's way into every mark: the newest in the book's own words, how many are new and how many there are.
struct MarksCard: View {
    let model: Model

    var body: some View {
        let marks = model.marksInLibrary, books = Dictionary(uniqueKeysWithValues: model.books.map { ($0.id, $0) })
        if let newest = marks.first, let book = books[newest.book] {
            let new = marks.filter { !$0.reviewed }.count, count = Set(marks.map(\.book)).count
            HStack(alignment: .firstTextBaseline) {
                Text("Marks").font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(marks.count) in \(count) \(count == 1 ? "book" : "books")").font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.bottom, 10)
            Button { model.stats.path.append(.marks) } label: {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 10) {
                        Image(systemName: "bookmark.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.markInk)
                            .frame(width: 34, height: 34).background(Theme.mark, in: .rect(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Newest").font(.system(size: 17, weight: .semibold))
                            let day = MarkDays.label(newest.made, now: .now).lowercased()
                            // Where not all of it fits, the chapter goes first and the day stays whole.
                            ViewThatFits(in: .horizontal) {
                                Text([book.title, chapter(of: newest, in: book), day].joined(separator: " · ")).lineLimit(1)
                                HStack(spacing: 0) {
                                    Text(book.title).lineLimit(1)
                                    Text(" · \(day)").lineLimit(1).fixedSize()
                                }
                            }
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        if new > 0 {
                            Text("\(new) new").font(.system(size: 12, weight: .bold)).monospacedDigit().padding(.horizontal, 8).padding(.vertical, 2)
                                .background(Color.primary, in: .capsule).foregroundStyle(Theme.card)
                        }
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    MarkWords(mark: newest, size: 16, lines: 3)
                }
                .padding(.horizontal, 15).padding(.top, 14).padding(.bottom, 13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: .rect(cornerRadius: 22))
                .shadow(color: .black.opacity(0.08), radius: 10, y: 6)
                .contentShape(.rect(cornerRadius: 22))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 26)
            .accessibilityLabel("Marks, \(marks.count) in \(count) \(count == 1 ? "book" : "books")\(new > 0 ? ", \(new) new" : ""). Newest from \(book.title)")
        }
    }
}

/// A mark's words, lit as a highlighter would, with any matches of a search lit brighter. Its note or its time when it has no words.
struct MarkWords: View {
    let mark: Mark
    var size: CGFloat = 17
    var lines: Int? = nil
    var query = ""
    var waiting: String? = nil

    var body: some View {
        if let waiting, mark.note.isEmpty {
            WordsWaiting(line: waiting)
        } else if !mark.text.isEmpty {
            Text(lit(mark.text, query: query, base: Theme.mark.opacity(0.34))).font(.system(size: size, design: .serif)).lineSpacing(4).lineLimit(lines)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(mark.note.isEmpty ? "No words yet, at \(Words.clock(mark.pressed))" : mark.note).font(.system(size: size - 1)).italic().foregroundStyle(.secondary).lineLimit(lines)
        }
    }
}

/// Text with its matches of a search lit in yellow, ignoring case and accents, over an optional colour for the whole.
func lit(_ text: String, query: String, base: Color? = nil) -> AttributedString {
    var line = AttributedString(text)
    if let base { line.backgroundColor = base }
    for word in MarkSearch.fold(query).split(separator: " ") {
        var from = text.startIndex
        while let found = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
            if let range = Range(found, in: line) { line[range].backgroundColor = Theme.mark }
            from = found.upperBound
        }
    }
    return line
}

private func chapter(of mark: Mark, in book: Book) -> String {
    // A book of one chapter often calls it by the book's own name, which says nothing here.
    let title = book.chapters.isEmpty ? "" : book.chapters[chapterIndex(at: mark.pressed, in: book.chapters)].title
    return title.isEmpty || title == book.title ? Words.clock(mark.pressed) : title
}

/// What the page of all marks shows, worked out again only when the marks, the books or the search have changed.
@MainActor private final class MarksFound {
    private(set) var all: [Mark] = [], books: [UUID: Book] = [:], shown: [Mark] = [], days: [(label: String, marks: [Mark])] = [], bookCount = 0
    private var marks: [Mark]?, library: [Book] = [], query = "", today = Date.distantPast
    private var search = MarkSearch([], books: [:])

    func look(_ model: Model, for query: String) -> MarksFound {
        let today = Calendar.current.startOfDay(for: .now), same = marks == model.allMarks && library == model.books
        guard !same || query != self.query || today != self.today else { return self }
        if !same {
            marks = model.allMarks
            library = model.books
            all = model.marksInLibrary
            books = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
            search = MarkSearch(all, books: books)
        }
        self.query = query
        self.today = today
        shown = search.find(query)
        days = MarkDays.group(shown, now: .now)
        bookCount = Set(shown.map(\.book)).count
        return self
    }
}

/// Every mark in every book: newest first or by book, searchable through the words and the notes, and sent out whole.
struct AllMarksScreen: View {
    @Bindable var model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var replay = MarkPlayer()
    @State private var query = ""
    @State private var found = MarksFound()
    @State private var byBook = false
    @State private var opened: Book?
    @State private var sending = false
    @State private var tipping = false
    @AppStorage("sendShown") private var sendShown = false
    @FocusState private var searching: Bool

    var body: some View {
        let found = found.look(model, for: query), all = found.all, books = found.books, shown = found.shown, bookCount = found.bookCount
        let searched = !query.trimmingCharacters(in: .whitespaces).isEmpty
        List {
            VStack(alignment: .leading, spacing: 0) {
                Text("Marks").font(.system(size: 32, weight: .heavy)).tracking(-0.8)
                Text(searched ? "\(shown.count) \(shown.count == 1 ? "mark" : "marks") with \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}"
                              : all.isEmpty ? "No marks yet" : "\(all.count) \(all.count == 1 ? "mark" : "marks") in \(bookCount) \(bookCount == 1 ? "book" : "books")")
                    .font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                if !all.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search the words and your notes", text: $query).focused($searching).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.borderless).accessibilityLabel("Clear") }
                }
                .font(.system(size: 16)).padding(.horizontal, 12).frame(height: 42)
                .background(Theme.field, in: .rect(cornerRadius: 12))
                .padding(.top, 12).padding(.bottom, 12)
                Picker("Order", selection: $byBook) {
                    Text("Newest").tag(false)
                    Text("By book").tag(true)
                }
                .pickerStyle(.segmented).controlSize(.large)
                }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 6, trailing: 22)).listRowSeparator(.hidden).listRowBackground(Color.clear)
            if all.isEmpty {
                VStack(spacing: 8) {
                    Text("Nothing marked yet.").font(.system(size: 26, design: .serif))
                    Text("Every mark from every book gathers here, newest first, to search and send.")
                        .font(.system(size: 16)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 14)
                }
                .frame(maxWidth: .infinity).padding(.top, 60).padding(.bottom, 22).listRowSeparator(.hidden).listRowBackground(Color.clear)
                WaysToMark(model: model, short: true)
                    .listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22)).listRowSeparator(.hidden).listRowBackground(Color.clear)
            } else if shown.isEmpty {
                Text(searched ? "No marks with those words." : "Nothing marked yet.").font(.system(size: 22, design: .serif)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.top, 60).listRowSeparator(.hidden).listRowBackground(Color.clear)
            } else if byBook {
                ForEach(MarkShelf.byBook(shown), id: \.book) { entry in
                    if let book = books[entry.book] { shelfRow(book, entry) }
                }
            } else {
                ForEach(found.days, id: \.label) { day in
                    Text(day.label.uppercased()).font(.system(size: 12.5, weight: .semibold)).kerning(1).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                        .listRowInsets(EdgeInsets(top: 14, leading: 22, bottom: 0, trailing: 22)).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    ForEach(day.marks) { mark in
                        if let book = books[mark.book] { row(mark, book) }
                    }
                }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).scrollDismissesKeyboard(.immediately)
        .background(Theme.paper)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { if sendShown { sending = true } else { tipping = true } } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Send all marks").disabled(all.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) { MiniBar(model: model) { model.showingCover = true } }
        .task { await model.refreshMarks() }
        .onAppear { model.rating.opened(marksOf: nil, in: model) }
        .onDisappear { replay.stop() }
        .sheet(item: $opened, onDismiss: { Task { await model.refreshMarks() } }) { MarksScreen(model: model, other: $0) }
        .sheet(isPresented: $tipping) { SendTip { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sending = true } } }
        .sheet(isPresented: $sending) { SendAllSheet(model: model, all: all, shown: searched ? shown : nil).presentationDetents([.medium, .large]) }
        .alert(model.sendNotice?.title ?? "", isPresented: .init(get: { model.sendNotice != nil && !sending && opened == nil }, set: { if !$0 { model.sendNotice = nil } })) {
            Button("OK") { model.sendNotice = nil }
        } message: { Text(model.sendNotice?.message ?? "") }
    }

    private func row(_ mark: Mark, _ book: Book) -> some View {
        let playing = replay.playing == mark.id, file = model.file(of: book, at: max(0, mark.pressed - 0.001))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                CoverView(book: book, model: model).frame(width: 22, height: 22).clipShape(.rect(cornerRadius: 4))
                (Text(book.title).fontWeight(.semibold).foregroundStyle(Color.primary) + Text(" · " + chapter(of: mark, in: book)))
                    .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                if !mark.reviewed {
                    HStack(spacing: 5) { Circle().fill(Theme.mark).frame(width: 7, height: 7); Text("new") }.font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 7)
            MarkWords(mark: mark, query: query, waiting: model.waiting(mark, in: book))
            if !mark.note.isEmpty, !mark.text.isEmpty {
                HStack(spacing: 9) {
                    Rectangle().fill(Theme.hair).frame(width: 2)
                    Text(lit(mark.note, query: query)).font(.system(size: 14.5))
                }
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            HStack(spacing: 6) {
                Button {
                    guard let file else { return }
                    var inFile = mark
                    inFile.start = max(0, mark.start - file.start)
                    inFile.end = max(0, mark.end - file.start)
                    replay.toggle(inFile, file: file.url, book: model.player)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 10))
                        Text(Words.clock(mark.trimmed == true ? mark.start : mark.pressed)).foregroundStyle(Color.primary)
                    }
                    .frame(minHeight: 30).contentShape(.rect)
                }
                .buttonStyle(.borderless).disabled(file == nil)
                .accessibilityLabel(playing ? "Stop this mark" : "Play this mark")
                Text("· \(Int((mark.end - mark.start).rounded())) s")
                Spacer(minLength: 0)
            }
            .font(.system(size: 12.5)).monospacedDigit().foregroundStyle(.secondary).padding(.top, 2)
            if playing { ProgressView(value: replay.fraction).tint(.primary) }
        }
        .contentShape(.rect)
        .onTapGesture { replay.stop(); opened = book }
        .accessibilityAction(named: "Open in \(book.title)") { opened = book }
        .listRowInsets(EdgeInsets(top: 11, leading: 22, bottom: 8, trailing: 22))
        .listRowBackground(Color.clear).alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private func shelfRow(_ book: Book, _ entry: MarkShelf.Entry) -> some View {
        let when = MarkDays.label(entry.newest.made, now: .now)
        return Button { replay.stop(); opened = book } label: {
            HStack(spacing: 12) {
                CoverView(book: book, model: model).frame(width: 54, height: 54).clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(book.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Text(book.author).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    Text(entry.newest.text.isEmpty ? entry.newest.note : entry.newest.text).font(.system(size: 14, design: .serif)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 3)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(entry.count)").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    Text(["Today", "Yesterday", "Last week"].contains(when) ? when.lowercased() : when).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 11, leading: 22, bottom: 11, trailing: 22))
        .listRowBackground(Color.clear).alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

/// Sending every mark at once: all of them, or only those a search shows, in the forms a single book offers.
struct SendAllSheet: View {
    let model: Model
    let all: [Mark]
    /// The marks a search shows, when there is one.
    let shown: [Mark]?
    @State private var onlyShown = false
    @State private var ready = ReadyToSend()
    @State private var books: [Book] = []

    var body: some View {
        let chosen = onlyShown ? shown ?? all : all
        VStack(alignment: .leading, spacing: 0) {
            Text(ready.count == 0 ? "Send all your marks" : "Send \(ready.count) \(ready.count == 1 ? "mark" : "marks")").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
            Text(ready.count == 0 ? "A mark goes out once it has its words or a note."
                                  : "\(ready.count) \(ready.count == 1 ? "mark" : "marks") from \(books.count) \(books.count == 1 ? "book" : "books"), each under its book, with its chapter, time and your note.")
                .font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 4).padding(.bottom, 14)
            if let shown {
                HStack(spacing: 8) {
                    choice("All, \(Sending.marks(all).count)", !onlyShown) { onlyShown = false }
                    choice("Shown, \(Sending.marks(shown).count)", onlyShown) { onlyShown = true }
                }
                .padding(.bottom, 12)
            }
            VStack(spacing: 0) {
                if let note = ready.note { ShareLink(item: note) { item("text.document", "A Markdown note", books.count > 1 ? "One file, a heading for each book" : "For Obsidian or any notes app") } }
                Divider().padding(.leading, 42)
                if let sheet = ready.sheet { ShareLink(item: sheet) { item("tablecells", "A spreadsheet", "One row a mark, for Numbers, Excel or Notion") } }
                Divider().padding(.leading, 42)
                ShareLink(item: ready.text) { item("text.alignleft", "Plain text", "To copy, or send in a message") }
                Divider().padding(.leading, 42)
                if let file = ready.file { ShareLink(item: file) { item("square.and.arrow.up", "A file for VoxCarrel", "To open on your Mac") } }
            }
            .padding(.horizontal, 15).background(Theme.card, in: .rect(cornerRadius: 18))
            .disabled(ready.count == 0).opacity(ready.count == 0 ? 0.45 : 1)
            ForEach(Array(model.extensions.allMarkActions.enumerated()), id: \.offset) { _, action in
                Button { Task { await action.run(model, books) } } label: { item("books.vertical", action.name, action.note, pro: action.pro()) }
                    .padding(.horizontal, 15).background(Theme.card, in: .rect(cornerRadius: 18)).padding(.top, 12)
                    .disabled(ready.count == 0)
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .background(Theme.paper)
        .presentationBackground(Theme.paper)
        .presentationDragIndicator(.visible)
        .alert(model.sendNotice?.title ?? "", isPresented: .init(get: { model.sendNotice != nil }, set: { if !$0 { model.sendNotice = nil } })) {
            Button("OK") { model.sendNotice = nil }
        } message: { Text(model.sendNotice?.message ?? "") }
        .task(id: onlyShown) { await prepare(chosen) }
    }

    private func prepare(_ marks: [Mark]) async {
        let byID = Dictionary(uniqueKeysWithValues: model.books.map { ($0.id, $0) })
        let grouped = Dictionary(grouping: marks, by: \.book).compactMap { id, marks in byID[id].map { (book: $0, marks: marks) } }
            .sorted { $0.book.title.localizedStandardCompare($1.book.title) == .orderedAscending }
        books = grouped.filter { !Sending.marks($0.marks).isEmpty }.map(\.book)
        let made = await model.ready(grouped)
        // The other choice was made meanwhile.
        if !Task.isCancelled { ready = made }
    }

    private func choice(_ name: String, _ on: Bool, _ pick: @escaping () -> Void) -> some View {
        Text(name).font(.system(size: 14, weight: .semibold)).monospacedDigit().frame(maxWidth: .infinity).frame(height: 36)
            .foregroundStyle(on ? Theme.paper : Color(uiColor: .label))
            .background { RoundedRectangle(cornerRadius: 10).fill(on ? Color(uiColor: .label) : Theme.field) }
            .contentShape(.rect).onTapGesture(perform: pick)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func item(_ icon: String, _ name: String, _ note: String, pro: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 30, height: 30).background(Theme.field, in: .rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 16))
                    if pro { Text("PRO").font(.system(size: 10, weight: .bold)).tracking(0.6).padding(.horizontal, 5).padding(.vertical, 2).overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.hair)).foregroundStyle(.secondary) }
                }
                Text(note).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12).contentShape(.rect)
    }
}
