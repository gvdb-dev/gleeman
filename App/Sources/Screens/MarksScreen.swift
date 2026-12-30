import AVFoundation
import GleemanKit
import SwiftUI

/// Plays one mark on a player of its own, so the book keeps its place.
@MainActor @Observable final class MarkPlayer {
    private(set) var playing: UUID?
    private(set) var fraction = 0.0
    /// Where it has got to, in seconds from the start of the file.
    private(set) var time = 0.0
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var start = 0.0
    @ObservationIgnored private var end = 0.0
    @ObservationIgnored private var resume = false
    @ObservationIgnored private weak var book: BookPlayer?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    /// Whether the mark has been heard yet: only then is a player that stands still one that stopped.
    @ObservationIgnored private var begun = false
    /// The one that is playing a mark, on whichever screen.
    private static weak var sounding: MarkPlayer?

    /// The book is started or paused: a mark playing gives way, and does not start the book itself. Says whether one was playing.
    @discardableResult static func quiet() -> Bool {
        guard let sounding else { return false }
        sounding.resume = false
        sounding.stop()
        return true
    }

    /// The book is about to be moved: a mark playing gives way, and the book goes on if it was playing before.
    static func giveWay() { sounding?.stop() }

    init() {
        // Each player hears only its own time, so two screens that play marks never stop each other's.
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated { self?.reached(seconds) }
        }
        // It also stops by itself: at the end of the file, for a call, or when another app plays.
        watching = [player.observe(\.timeControlStatus) { @Sendable [weak self] _, _ in Task { @MainActor in self?.statusChanged() } }]
    }

    func toggle(_ mark: Mark, file: URL, book: BookPlayer) {
        if playing == mark.id { stop(); return }
        play(mark.id, from: mark.start, to: max(mark.end, mark.start + 1), file: file, book: book)
    }

    /// Plays a stretch of a file, under a name of its own so whoever asked can tell it is playing.
    func play(_ id: UUID, from: Double, to: Double, file: URL, book: BookPlayer) {
        if playing == nil {
            resume = book.isPlaying
            book.pause()
        }
        self.book = book
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        start = from
        end = to
        fraction = 0
        time = from
        playing = id
        begun = false
        Self.sounding = self
        let item = AVPlayerItem(url: file)
        watching = [watching[0], item.observe(\.status) { @Sendable [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in if self?.player.currentItem === item { self?.stop() } }
        }]
        player.replaceCurrentItem(with: item)
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }

    /// Stops the mark. The book starts again only if it was playing.
    func stop() {
        guard playing != nil else { return }
        player.pause()
        playing = nil
        Self.sounding = nil
        let again = resume
        resume = false
        if again { book?.play(byItself: true) }
    }

    private func statusChanged() {
        guard playing != nil else { return }
        switch player.timeControlStatus {
        case .playing: begun = true
        case .paused where begun:
            // At the end of its file the mark is over. Cut off by a call or another app, the book does not start over that.
            if let length = player.currentItem?.duration.seconds, length.isFinite, player.currentTime().seconds < length - 0.5 { resume = false }
            stop()
        default: break
        }
    }

    private func reached(_ seconds: Double) {
        guard playing != nil, seconds.isFinite else { return }
        fraction = min(1, max(0, (seconds - start) / (end - start)))
        time = seconds
        if seconds >= end { stop() }
    }
}

/// A book's marks: new ones first, the rest by chapter. The open book's unless another is given.
struct MarksScreen: View {
    /// How much a mark keeps, in words: "half minute" for the usual 30 s.
    static var length: String {
        switch Int(Settings.markLength) { case 30: "half minute"; case 60: "minute"; case let s: "\(s) seconds" }
    }

    @Bindable var model: Model
    /// A book other than the open one, from the list of all marks.
    var other: Book? = nil
    @State private var ownMarks: [Mark] = []
    @State private var ownButton: MarkButton?
    @Environment(\.dismiss) private var dismiss
    @State private var replay = MarkPlayer()
    @State private var binned: [Mark] = []
    /// Marks just binned: gone from the list in the same moment as the swipe, before the bin is written, so the list
    /// never sees its rows change in two steps (which brings the app down).
    @State private var going: Set<UUID> = []
    /// The names of the ideas each mark is under.
    @State private var ideas: [UUID: [String]] = [:]
    /// The mark being put under ideas.
    @State private var mapping: Mark?
    @State private var undo: Mark?
    @State private var showBinned = false
    @State private var ready = ReadyToSend()
    @State private var notes: [Int: String] = [:]
    @State private var copied = false
    @State private var trimming: Mark?
    @State private var choosingButton = false
    @State private var tipping = false
    @State private var sendingAll = false
    /// Counts notes saved, so what the send menu shares is made again with them.
    @State private var edits = 0
    @AppStorage("sendShown") private var sendShown = false

    /// The size of the Mark button for this book. The chosen size is dark: yellow is for marks only.
    private var shown: Book? { other.flatMap { $0.id == model.player.book?.id ? nil : $0 } }

    /// Once a book has marks the Mark button choice is set: it folds to one quiet line, and opens in place when tapped.
    @ViewBuilder private func size(_ book: Book, folds: Bool) -> some View {
        let chosen = shown == nil ? model.player.markButton : ownButton ?? book.markButton(app: Settings.markButton)
        if folds && !choosingButton {
            Button { withAnimation(.snappy(duration: 0.2)) { choosingButton = true } } label: {
                HStack(spacing: 6) {
                    Text("Mark button").foregroundStyle(.secondary)
                    Text(chosen.name).fontWeight(.semibold)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 14.5)).padding(.vertical, 6).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark button in this book, \(chosen.name)")
        } else {
            card(book, chosen: chosen)
        }
    }

    private func card(_ book: Book, chosen: MarkButton) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Mark button in this book").font(.system(size: 16, weight: .semibold))
            HStack(spacing: 0) {
                ForEach(MarkButton.allCases, id: \.self) { each in
                    Button { choose(each, for: book) } label: {
                        Text(each.name).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 36)
                            .background(each == chosen ? Color.primary : .clear, in: .rect(cornerRadius: 10))
                            .foregroundStyle(each == chosen ? Theme.paper : Color.primary)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(each == chosen ? .isSelected : [])
                }
            }
            .padding(2).background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 12)).padding(.top, 10)
            Text("The Action Button, headphones and the car still mark.").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 8)
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 12)
        .background(Theme.field, in: .rect(cornerRadius: 18))
        .animation(.snappy(duration: 0.15), value: chosen)
    }

    /// The open book's button changes through the player; another book's is written to the library.
    private func choose(_ size: MarkButton, for book: Book) {
        withAnimation(.snappy(duration: 0.2)) { choosingButton = false }
        guard shown != nil else { model.player.setMarkButton(size); return }
        ownButton = size
        Task { try? await model.library.update(book.id) { $0.markButton = size }; await model.refresh() }
    }

    var body: some View {
        if let book = shown ?? model.player.book {
            let marks = shown == nil ? model.openMarks : ownMarks, page = BookMarksPage(marks, chapters: book.chapters)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    CoverView(book: book, model: model).frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Marks").font(.system(size: 28, weight: .bold)).tracking(-0.5).accessibilityAddTraits(.isHeader)
                        let counts = "\(marks.isEmpty ? "No marks yet" : "\(marks.count) \(marks.count == 1 ? "mark" : "marks")")\(page.new > 0 && !marks.isEmpty ? " · \(page.new) new" : "")"
                        // On one line when both fit. If not, the counts go beneath, so the title is not cut to nothing.
                        ViewThatFits(in: .horizontal) {
                            Text("\(book.title) · \(counts)").lineLimit(1)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(book.title).lineLimit(1)
                                Text(counts).lineLimit(1)
                            }
                        }
                        .monospacedDigit()
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if ready.count > 0 {
                        if sendShown { send(book) } else {
                            // The first send says every way marks can go, then opens the same choices as all marks do.
                            Button { tipping = true } label: {
                                Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .semibold)).offset(y: -1).frame(width: 44, height: 44).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
                            }
                            .accessibilityLabel("Send marks")
                        }
                    }
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
                    }
                    .accessibilityLabel("Close")
                }
                .padding(.horizontal, 24).padding(.top, 26).padding(.bottom, 14)
                // On the header, which stays while the send button changes from the first-time one to the menu.
                .sheet(isPresented: $tipping) { SendTip { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sendingAll = true } } }
                .sheet(isPresented: $sendingAll) {
                    SendAllSheet(model: model, all: model.allMarks.filter { $0.book == book.id }, shown: nil).presentationDetents([.medium, .large])
                }
                if !model.isGone(book.id) { size(book, folds: !(marks.isEmpty && binned.isEmpty)).padding(.horizontal, 24).padding(.bottom, 10) }
                if marks.isEmpty && binned.isEmpty {
                    ScrollView {
                        VStack(spacing: 8) {
                            Text("Nothing marked yet.").font(.system(size: 26, design: .serif))
                            Text("When you hear a line worth keeping, mark it. The last \(Self.length) is kept here, in the book\u{2019}s own words.")
                                .font(.system(size: 16)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 14)
                        }
                        .padding(.top, 34).padding(.bottom, 22)
                        WaysToMark(model: model).padding(.bottom, 110)
                    }
                    .padding(.horizontal, 22)
                } else {
                    List {
                        Section { ForEach(page.marks.filter { !going.contains($0.id) }) { row($0, book) } }
                        if !binned.isEmpty { bin(book) }
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden).scrollDismissesKeyboard(.interactively)
                }
            }
            .background(Theme.paper)
            .overlay(alignment: .bottom) {
                if let undo {
                    HStack {
                        Text("Mark binned")
                        Spacer()
                        Button("Undo") { Task { await restore(undo, in: book) } }.fontWeight(.bold)
                    }
                    .font(.system(size: 16)).padding(.horizontal, 22).frame(height: 52)
                    .background(Color.primary, in: .capsule).foregroundStyle(Theme.paper)
                    .padding(.horizontal, 24).padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .safeAreaInset(edge: .bottom) { MiniBar(model: model) { dismiss() } }
            .animation(.snappy, value: undo?.id)
            .presentationDragIndicator(.visible)
            .task { await load(book) }
            // A note typed just now goes out with the marks even if the send menu is opened straight away.
            .task(id: edits) {
                guard edits > 0, (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
                ready = await model.ready(book)
            }
            .onAppear { model.rating.opened(marksOf: book.id, in: model) }
            .alert(model.sendNotice?.title ?? "", isPresented: .init(get: { model.sendNotice != nil }, set: { if !$0 { model.sendNotice = nil } })) {
                Button("OK") { model.sendNotice = nil }
            } message: { Text(model.sendNotice?.message ?? "") }
            .onDisappear { replay.stop() }
            .sheet(item: $mapping) { mark in
                KeepSheet(model: model, book: book, place: mark.pressed, playing: false, mark: mark) { kept in
                    Task {
                        if await !CastLoad.change(model, book, { kept.make(in: &$0, at: mark.pressed, mark: mark.id) }) { model.sendNotice = CastLoad.notKept }
                        await readIdeas(book)
                    }
                }
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $trimming, onDismiss: { Task { await load(book) } }) { TrimScreen(mark: $0, book: book, model: model, replay: replay) }
        }
    }

    private func row(_ mark: Mark, _ book: Book) -> some View {
        MarkRow(mark: mark, book: book, model: model, replay: replay, ideas: ideas[mark.id] ?? [], map: { mapping = mark }, seen: { Task { await seen(mark, in: book) } }, saved: { edits += 1 }) {
            // A mark is trimmed against its audio, so a book whose copy has been freed waits.
            guard model.library.hasAudio(book), model.file(of: book, at: max(0, mark.pressed - 0.001)) != nil else { return }
            replay.stop()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            trimming = mark
        }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 10, leading: 24, bottom: 0, trailing: 24))
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                    withAnimation { _ = going.insert(mark.id) }
                    Task { await bin(mark, in: book) }
                } label: { Label("Bin", systemImage: "trash") }
            }
    }

    private func bin(_ book: Book) -> some View {
        Section {
            Button { showBinned.toggle() } label: {
                HStack {
                    Text("Recently binned").font(.system(size: 15.5))
                    Spacer()
                    Text("\(binned.count)").monospacedDigit()
                    Image(systemName: showBinned ? "chevron.down" : "chevron.right").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if showBinned {
                ForEach(binned) { mark in
                    HStack {
                        Text(mark.text.isEmpty ? Words.clock(mark.pressed) : mark.text).font(.system(size: 15, design: .serif)).lineLimit(2).foregroundStyle(.secondary)
                        Spacer()
                        Button("Restore") { Task { await restore(mark, in: book) } }.buttonStyle(.borderless).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.primary)
                    }
                }
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 10, leading: 24, bottom: 10, trailing: 24))
    }

    private func readIdeas(_ book: Book) async {
        let url = model.library.map(for: book.id)
        ideas = await Task.detached {
            var under: [UUID: [String]] = [:]
            for idea in CastEdits.read(url).ideas { for m in idea.moments { if let mark = m.mark { under[mark, default: []].append(idea.name) } } }
            return under
        }.value
    }

    private func load(_ book: Book) async {
        await readIdeas(book)
        await model.refreshMarks()
        if shown != nil { ownMarks = (try? await model.marks.marks(for: book.id)) ?? [] }
        binned = (try? await model.marks.binned(for: book.id)) ?? []
        ready = await model.ready(book)
        for (index, action) in model.extensions.markActions.enumerated() { notes[index] = await action.note(model, book) }
    }

    /// Where this book's marks can go. VoxCarrel first.
    private func send(_ book: Book) -> some View {
        Menu {
            if let file = ready.file {
                ShareLink(item: file) {
                    Text("Send to VoxCarrel")
                    Text("With your other highlights of this book.")
                }
            }
            ForEach(Array(model.extensions.markActions.enumerated()), id: \.offset) { index, action in
                Button { Task { await action.run(model, book); notes[index] = await action.note(model, book) } } label: {
                    Text(action.name)
                    if let note = notes[index] { Text(note) }
                }
            }
            if let note = ready.note {
                ShareLink(item: note) {
                    Text("Markdown note")
                    Text("For Obsidian or any notes app.")
                }
            }
            if let sheet = ready.sheet {
                ShareLink(item: sheet) {
                    Text("Spreadsheet")
                    Text("CSV, one row a mark.")
                }
            }
            Divider()
            Button(copied ? "Copied" : "Copy as text") {
                UIPasteboard.general.string = ready.text
                copied = true
            }
        } label: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .semibold)).offset(y: -1).frame(width: 44, height: 44).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Send marks")
    }

    /// Playing a mark is looking at it: its new dot goes.
    private func seen(_ mark: Mark, in book: Book) async {
        guard !mark.reviewed else { return }
        try? await model.marks.update(mark.id, in: book.id) { $0.reviewed = true }
        await load(book)
    }

    static let notSaved = (title: "This could not be saved", message: "Check there is a little room on the iPhone, then try again.")

    private func bin(_ mark: Mark, in book: Book) async {
        if replay.playing == mark.id { replay.stop() }
        do { try await model.marks.bin(mark.id, in: book.id, at: .now) } catch {
            _ = withAnimation { going.remove(mark.id) }
            model.sendNotice = Self.notSaved
            return
        }
        await load(book)
        undo = mark
        try? await Task.sleep(for: .seconds(5))
        if undo?.id == mark.id { undo = nil }
    }

    private func restore(_ mark: Mark, in book: Book) async {
        undo = nil
        do { try await model.marks.restore(mark.id, in: book.id) } catch { model.sendNotice = Self.notSaved; return }
        await load(book)
        going.remove(mark.id)
    }
}

private struct MarkRow: View {
    let mark: Mark
    let book: Book
    let model: Model
    let replay: MarkPlayer
    let ideas: [String]
    let map: () -> Void
    let seen: () -> Void
    /// Called once a changed note is saved.
    let saved: () -> Void
    let trim: () -> Void
    @State private var note = ""
    @FocusState private var writing: Bool
    /// The note was changed and has not been sent on yet.
    @State private var noted = false
    /// The note as it was last saved.
    @State private var kept = ""

    var body: some View {
        let playing = replay.playing == mark.id, gone = model.isGone(book.id)
        let chapter = book.chapter(at: mark.pressed).title
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 9) {
                if !mark.text.isEmpty {
                    Text(highlighted(mark.text)).font(.system(size: 19, design: .serif)).lineSpacing(6)
                } else if let waiting = model.waiting(mark, in: book) {
                    WordsWaiting(line: waiting)
                }
                HStack(spacing: 7) {
                    // Not looked at yet.
                    if !mark.reviewed { Circle().fill(Theme.mark).frame(width: 7, height: 7).accessibilityLabel("New") }
                    if !gone { Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 11)) }
                    Text(Words.clock(mark.trimmed == true ? mark.start : mark.pressed)).foregroundStyle(Color.primary)
                    Text("·")
                    Text(chapter).lineLimit(1).frame(maxWidth: 170, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    Text("·")
                    Text("\(Int((mark.end - mark.start).rounded())) s")
                    // Words that are the book's own wording, not what was heard.
                    if mark.textFrom == .book {
                        Text("·")
                        Text("From the book").lineLimit(1).fixedSize()
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13.5)).monospacedDigit().foregroundStyle(.secondary)
                if playing { ProgressView(value: replay.fraction).tint(.primary) }
            }
            .contentShape(.rect)
            .onTapGesture {
                // In a book of several files the mark is played from the file it was pressed in.
                guard let file = model.file(of: book, at: max(0, mark.pressed - 0.001)) else { return }
                var inFile = mark
                inFile.start = max(0, mark.start - file.start)
                inFile.end = max(0, mark.end - file.start)
                replay.toggle(inFile, file: file.url, book: model.player)
                seen()
            }
            .onLongPressGesture(minimumDuration: 0.4) { trim() }
            .accessibilityElement(children: .combine).accessibilityAddTraits(gone ? [] : .isButton)
            .accessibilityHint(gone ? "" : playing ? "Stops this mark" : "Plays this mark")
            .accessibilityAction(named: "Trim") { trim() }
            HStack(alignment: .top, spacing: 0) {
                if !note.isEmpty || writing { Rectangle().fill(writing ? Color.primary : Theme.hair).frame(width: 2).padding(.trailing, 9) }
                TextField("Add a note", text: $note, axis: .vertical).font(.system(size: 15.5)).focused($writing)
            }
            .fixedSize(horizontal: false, vertical: true)
            if model.bookMaps {
            Flow(line: 7, gap: 7) {
                ForEach(ideas, id: \.self) { name in
                    Button(action: map) { IdeaChip(name: name, small: true) }.buttonStyle(.borderless).foregroundStyle(Theme.ground).accessibilityHint("Changes the ideas this mark is under")
                }
                Button(action: map) {
                    HStack(spacing: 5) { Image(systemName: "plus").font(.system(size: 11, weight: .bold)); Text("Book map") }
                        .font(.system(size: 13.5, weight: .semibold)).padding(.horizontal, 11).frame(height: 30)
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3.5, 3]))).contentShape(.capsule)
                }
                .buttonStyle(.borderless).foregroundStyle(Color.primary).accessibilityLabel("Add this mark to the book map")
            }
            }
        }
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) { Theme.hair.frame(height: 0.5) }
        .onAppear {
            note = mark.note
            kept = mark.note
        }
        .onChange(of: note) { if note != kept { noted = true } }
        // One that came from another device while this was on the screen. One being written here is joined with it when it is saved.
        .onChange(of: mark.note) { if note == kept { (note, kept) = (mark.note, mark.note) } }
        // Saved at each short pause, not at every letter.
        .task(id: note) {
            guard note != kept, (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            if await keep(note) { saved() }
        }
        // Once the note is written, not at every letter, it goes where the mark went.
        .onChange(of: writing) { if !writing { send() } }
        .onDisappear(perform: send)
    }

    private func send() {
        guard noted else { return }
        noted = false
        let note = note
        Task {
            if await !keep(note) {
                model.sendNotice = MarksScreen.notSaved
                return
            }
            await model.refreshMarks()
            saved()
            await model.kept(in: book)
        }
    }

    private func keep(_ note: String) async -> Bool {
        if note == kept { return true }
        let shown = kept
        guard (try? await model.marks.update(mark.id, in: book.id) { $0.note = noteKept(typed: note, over: $0.note, shown: shown) }) != nil else { return false }
        kept = note
        guard let now = try? await model.marks.all(for: book.id).marks.first(where: { $0.id == mark.id })?.note, now != note else { return true }
        // Joined with one that came meanwhile. What was typed since goes after it too.
        self.note = now.hasSuffix(note) ? now.dropLast(note.count) + self.note : now
        kept = now
        return true
    }

    private func highlighted(_ text: String) -> AttributedString {
        var line = AttributedString(text)
        line.backgroundColor = Theme.mark.opacity(0.34)
        return line
    }
}
