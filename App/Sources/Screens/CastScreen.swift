import GleemanKit
import SwiftUI

/// What Cast is made from for a book: who's who so far, with the listener's edits made, from what was heard before the place.
struct CastLoad: Sendable {
    var state: CastState
    /// Only the people the listener kept by hand show: the book rule has not decided yet.
    var keptOnly = false
    /// Everyone heard so far, with their passages and spellings, all made here off the main actor.
    var members: [CastEntry]
    /// Those taken out, by the name they had, to put back.
    var takenOut: [CastFixLine] = []
    /// The story's people before the edits, which the edits are made against.
    var story: Story
    var edits: CastEdits
    var listened: Listened
    var place: Double
    var people: [Person] { story.people }

    /// Reads the book's story, edits and heard words off the main actor, and makes everything Cast shows. `passages` only for
    /// the Cast screen itself: the Chapters row needs the count alone.
    @concurrent nonisolated static func load(folder: URL, listened: Listened, place: Double, showCast: Bool?, passages: Bool) async -> CastLoad {
        let found = Story.read(folder.appending(path: Story.fileName))
        let edits = CastEdits.read(folder.appending(path: CastEdits.fileName))
        let state = castState(showCast: showCast, kind: found?.kind)
        let story = found ?? Story(people: [], scenes: [], links: [], kind: .undecided, madeFrom: 0, music: false)
        // Names kept by hand show at once; the rest of Cast waits for the book rule.
        let keptOnly = state == .reading && !edits.kept.isEmpty
        var out = CastLoad(state: keptOnly ? .shown : state, keptOnly: keptOnly, members: [], story: story, edits: edits, listened: listened, place: place)
        guard out.state == .shown else { return out }
        let words = HeardWords.read(folder.appending(path: HeardWords.fileName))?.words
        out.members = castEntries(story, listened: listened, place: place, edits: edits, words: words, passages: passages)
        if keptOnly {
            out.members.removeAll { $0.person.kept.isEmpty }
            let shown = Set(out.members.map(\.person.id))
            for i in out.members.indices {
                out.members[i].linked.removeAll { !shown.contains($0.id) }
                out.members[i].often.removeAll { !shown.contains($0.id) }
            }
        }
        if passages { out.takenOut = castTakenOut(story: story, listened: listened, place: place, edits: edits, words: words, members: out.members) }
        return out
    }

    /// The fixes that made this person, off the main actor.
    @concurrent nonisolated func fixes(of who: Person, folder: URL) async -> [CastFixLine] {
        castFixes(who, story: story, listened: listened, place: place, edits: edits, words: HeardWords.read(folder.appending(path: HeardWords.fileName))?.words)
    }

    /// The last change asked for in each book, which the next one waits for.
    @MainActor private static var saving: [UUID: Task<Void, Never>] = [:]

    /// Makes a change to the edits kept with a book, one after another and always on what the file holds, so no two lose each other.
    /// The catch-up is made again, so the card and Where Was I? use it.
    @MainActor static func change(_ model: Model, _ book: Book, _ edit: @escaping @MainActor (inout CastEdits) -> Void) async {
        let url = model.library.folder(for: book.id).appending(path: CastEdits.fileName), before = saving[book.id]
        let task = Task {
            await before?.value
            var edits = await Task.detached { CastEdits.read(url) }.value
            edit(&edits)
            edits.stamp()
            let made = edits
            let why = await Task.detached { () -> String? in
                do { try made.write(to: url); return nil } catch { return "\(error)" }
            }.value
            if let why { return await model.log.write("cast edit failed", ["why": why]) }
            await model.log.write("cast edited", ["names": String(made.names.count), "merged": String(made.merged.count), "split": String(made.split.count),
                                                  "taken out": String(made.hidden.count), "lines": String(made.lines.count), "kept": String(made.kept.count),
                                                  "notes": String(made.notes.count), "links": String(made.ties.count)])
        }
        saving[book.id] = task
        await task.value
        if let open = model.player.book, open.id == book.id { await model.comeback.prepare(model, open, again: true) }
    }
}

/// "1 person so far", "8 people so far".
func peopleSoFar(_ n: Int) -> String { n == 1 ? "1 person so far" : "\(n) people so far" }

/// Where Was I?, whose names open that person in Cast in its place, with the way back to Where Was I?.
struct WhereWasIWithCast: View {
    let model: Model
    let book: Book
    let back: () -> Void
    let done: () -> Void
    @State private var person: String?

    var body: some View {
        if let person {
            CastScreen(model: model, book: book, start: person, back: { self.person = nil }, done: done)
        } else {
            WhereWasIScreen(model: model, book: book, back: back, done: done, openPerson: { person = $0 })
        }
    }
}

/// Cast: who's who so far, from the book's own words. The list, most named first; a person's page with the listener's note,
/// who they are linked to and the passages they were named in; the map; and Fix…, which keeps every correction with the book.
/// Only what was heard, before the place, ever shows.
struct CastScreen: View {
    let model: Model
    let book: Book
    /// A spelling of the person to open at, from Where Was I?. Back from that person goes back there.
    var start: String?
    let back: () -> Void
    /// Closes the sheet, after a jump, so the way back shows on the cover.
    let done: () -> Void

    /// A page opened from the list: a person, or the map round them, each by one of their spellings.
    private enum Step: Hashable {
        case person(String), map(String)
        var key: String { switch self { case .person(let k), .map(let k): k } }
    }

    @State private var load: CastLoad?
    @State private var reading = 0
    /// The pages opened, the one showing last.
    @State private var trail: [Step] = []
    @State private var sheet: Sheet?
    /// What to open once the sheet showing has gone.
    @State private var next: (() -> Void)?
    @State private var renaming = false
    @State private var newName = ""

    private enum Sheet: Identifiable {
        case fix, split, merge, note, who(Double), pick, link(Int), move(CastPassage)
        var id: String {
            switch self {
            case .fix: "fix"
            case .split: "split"
            case .merge: "merge"
            case .note: "note"
            case .who: "who"
            case .pick: "pick"
            case .link(let id): "link \(id)"
            case .move(let line): "move \(line.at)"
            }
        }
    }

    var body: some View {
        Group {
            if let load {
                if load.state != .shown {
                    VStack(alignment: .leading, spacing: 0) {
                        header("Cast", book.title) { if load.state == .reading { plus } }
                        Text("Still reading this book. Cast is ready after about an hour of it.")
                            .font(.system(size: 16)).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.top, 18)
                        Spacer()
                    }
                } else if let step = trail.last, let member = member(step.key, in: load) {
                    if case .map = step { map(member, load) } else { page(member, load) }
                } else {
                    list(load)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header("Cast", book.title) {}
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
        .task(id: book.id) {
            await reload()
            if let start, let load, member(start, in: load) != nil { trail = [.person(start)] }
        }
        .sheet(item: $sheet, onDismiss: { next?(); next = nil }) { which in
            if let load { sheetView(which, load).presentationDragIndicator(.visible) }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName).autocorrectionDisabled().textInputAutocapitalization(.words)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                guard let load, let key = trail.last?.key, let member = member(key, in: load) else { return }
                change { $0.rename(member.person, to: newName) }
            }
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ which: Sheet, _ load: CastLoad) -> some View {
        if case .who(let place) = which {
            WhoSheet(model: model, book: book, place: place, playing: model.player.book?.id == book.id && model.player.isPlaying) { spelling, at in
                change { $0.keep(spelling, at: at) }
                sheet = nil
            }
        } else if let key = trail.last?.key, let member = member(key, in: load) {
            let who = member.person, others = load.members.filter { $0.person.id != who.id }
            switch which {
            case .who: EmptyView()
            case .fix:
                FixSheet(member: member, load: load, folder: model.library.folder(for: book.id), alone: others.isEmpty) { act in
                    switch act {
                    case .rename: then { newName = who.name; renaming = true }
                    case .merge: then { sheet = .merge }
                    case .split: then { sheet = .split }
                    case .link: then { sheet = .pick }
                    case .hide:
                        change { $0.hide(who) }
                        trail.removeLast()
                        sheet = nil
                    case .undo(let fix):
                        change { $0 = $0.without(fix) }
                    }
                }
            case .split:
                SplitSheet(model: model, book: book, member: member, load: load) { spellings, name in
                    // The page stays with the person the spellings were taken from.
                    let kept = who.spellings.filter { !spellings.contains($0.key) }
                    if let key = kept.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key })?.key { trail[trail.count - 1] = .person(key) }
                    change { $0.split(spellings, from: who, named: name, people: load.people) }
                    sheet = nil
                }
            case .merge:
                MergeSheet(member: member, load: load, chapters: book.chapters) { into in
                    if let key = lead(into.person) { trail[trail.count - 1] = .person(key) }
                    change { $0.merge(who, into: into.person, people: load.people) }
                    sheet = nil
                }
            case .note:
                NoteSheet(name: who.name, note: member.note ?? "") { text in
                    change { $0.setNote(text, for: who) }
                    sheet = nil
                }
            case .pick:
                PersonPicker(title: "Link \(who.name) to\u{2026}", sub: "Pick someone. Next, say what \(who.name) is to them.", people: others, typed: false) { found, _ in
                    if let found { then { sheet = .link(found.person.id) } }
                }
            case .link(let id):
                if let other = others.first(where: { $0.person.id == id }) {
                    LinkSheet(model: model, book: book, a: member, b: other) { kind, word in
                        change { if kind == nil && word.isEmpty { $0.untie(who, other.person) } else { $0.tie(who, to: other.person, kind, word: word) } }
                        sheet = nil
                    }
                }
            case .move(let line):
                PersonPicker(title: "Who is it here?", sub: "Only this line moves. The others stay with \(who.name).", people: others, typed: true) { found, name in
                    // By a spelling heard, so none from further on shows.
                    if let to = found.flatMap({ $0.spellings.first?.spelling ?? lead($0.person) }) ?? name { change { $0.move(who, line: line, to: to) } }
                    sheet = nil
                }
            }
        }
    }

    /// Closes the sheet showing, then does this.
    private func then(_ act: @escaping () -> Void) {
        next = act
        sheet = nil
    }

    // MARK: Loading and keeping

    /// Reads it all again. Only the newest reading is shown: an older one can end later.
    private func reload() async {
        reading += 1
        let mine = reading
        let records = await Comeback.records(model, book), open = model.player.book
        let made = await CastLoad.load(folder: model.library.folder(for: book.id), listened: records.listened, place: records.place,
                                       showCast: (open?.id == book.id ? open?.showCast : nil) ?? book.showCast, passages: true)
        guard mine == reading else { return }
        load = made
        // Someone with no line left has no page to show, nor a sheet about them.
        let left = trail.filter { member($0.key, in: made) != nil }
        if left.count != trail.count {
            trail = left
            if sheet != nil { sheet = nil }
        }
    }

    private func change(_ edit: @escaping @MainActor (inout CastEdits) -> Void) {
        Task {
            await CastLoad.change(model, book, edit)
            await reload()
        }
    }

    /// The person holding this spelling now.
    private func member(_ key: String, in load: CastLoad) -> CastEntry? {
        load.members.first { $0.person.spellings[key] != nil }
    }

    /// A spelling the person is found by: their most said.
    private func lead(_ p: Person) -> String? {
        p.spellings.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    }

    private func open(_ id: Int, in load: CastLoad) {
        if let found = load.members.first(where: { $0.person.id == id }), let key = lead(found.person) { trail.append(.person(key)) }
    }

    // MARK: The list

    private var plus: some View {
        Button { Task { sheet = .who(await Comeback.records(model, book).place) } } label: {
            Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).background(Theme.field, in: .circle)
        }
        .buttonStyle(.plain).accessibilityLabel("Add someone")
    }

    private func list(_ load: CastLoad) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Cast", "\(book.title) · \(peopleSoFar(load.members.count))") { plus }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(load.members.enumerated()), id: \.offset) { index, member in
                        Button { if let key = lead(member.person) { trail.append(.person(key)) } } label: {
                            HStack(spacing: 12) {
                                Avatar(name: member.person.name)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(member.person.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                    Text("First heard \(ch(member.first)) · last heard \(ch(member.last))").font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text(times(member.count)).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .padding(.vertical, 9).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if index < load.members.count - 1 { Divider() }
                    }
                    Text(load.keptOnly ? "The names you kept. The rest of Cast is ready after about an hour of the book."
                                       : "From what you\u{2019}ve heard, up to \(placeWords(load.place)).")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 12)
                    if !load.takenOut.isEmpty {
                        castHeading("Not people").padding(.top, 22)
                        ForEach(load.takenOut) { out in
                            HStack {
                                Text(out.text).font(.system(size: 15.5)).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 6)
                                smallPill("Put back") { change { $0 = $0.without(out.fix) } }
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 30)
            }
        }
    }

    // MARK: A person

    private func page(_ member: CastEntry, _ load: CastLoad) -> some View {
        let person = member.person, passages = member.passages
        return VStack(alignment: .leading, spacing: 0) {
            header(person.name, "\(times(member.count)) · first heard \(chAt(member.first))", lines: 2) {
                if !person.spellings.isEmpty { capsule("Fix\u{2026}") { sheet = .fix } }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !person.spellings.isEmpty {
                        Button { sheet = .note } label: {
                            Group {
                                if let note = member.note {
                                    Text("\(Text(note)) \(Text("Edit").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary))")
                                } else {
                                    Text("Add a note about \(person.name)").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                                }
                            }
                            .font(.system(size: 15.5)).lineSpacing(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain).padding(.top, 8)
                    }
                    if !member.linked.isEmpty {
                        HStack {
                            castHeading("Linked to")
                            Spacer()
                            Button { if let key = lead(person) { trail.append(.map(key)) } } label: {
                                Label("Map", systemImage: "point.3.connected.trianglepath.dotted").font(.system(size: 14.5, weight: .semibold)).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.top, 16)
                        // Their own stack: in the lazy one their row numbers clash with the passages' and rows draw blank.
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(member.linked.prefix(8).enumerated()), id: \.offset) { index, other in
                                Button { open(other.id, in: load) } label: {
                                    HStack(spacing: 12) {
                                        Avatar(name: other.name)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(other.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                            Text(other.label == nil ? other.phrase : "\(other.phrase), you said").font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 6)
                                        if other.scenes > 0 { Text(scenes(other.scenes)).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit() }
                                    }
                                    .padding(.vertical, 8).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                if index < min(8, member.linked.count) - 1 { Divider() }
                            }
                        }
                    }
                    castHeading("Where \(person.name) came up").padding(.top, 18)
                    ForEach(Array(passages.enumerated()), id: \.offset) { index, passage in
                        PassageRow(model: model, book: book, meta: chAt(passage.at, joiner: " · "), passage: passage, done: done)
                            .contextMenu {
                                Button("Play from here", systemImage: "play") { jump(passage.range.lowerBound) }
                                if !person.spellings.isEmpty, !passage.text.isEmpty {
                                    Button("This is someone else\u{2026}", systemImage: "person.2") { sheet = .move(passage) }
                                    Button("Not a person here", systemImage: "person.slash", role: .destructive) { change { $0.move(person, line: passage, to: nil) } }
                                }
                            }
                        if index < passages.count - 1 { Divider() }
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 30)
            }
        }
    }

    /// Plays the book on from a line, with the way back showing on the cover.
    private func jump(_ t: Double) {
        Task {
            if model.player.book?.id != book.id { await model.open(book) }
            guard model.player.book?.id == book.id else { return }
            model.player.seek(to: t, why: "cast line")
            model.player.play()
            done()
        }
    }

    // MARK: The map

    private func map(_ member: CastEntry, _ load: CastLoad) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(member.person.name, "Links so far, up to \(placeWords(load.place))") {}
            CastMap(model: model, book: book, member: member, centre: { id in
                if let found = load.members.first(where: { $0.person.id == id }), !found.linked.isEmpty, let key = lead(found.person) {
                    withAnimation(.spring(duration: 0.5)) { trail[trail.count - 1] = .map(key) }
                }
            }, open: { open($0, in: load) }, link: { sheet = .link($0) })
        }
    }

    // MARK: Pieces

    private func header(_ title: String, _ sub: String, lines: Int = 1, @ViewBuilder right: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    if trail.isEmpty || (start != nil && trail.count == 1) { back() } else { trail.removeLast() }
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).background(Theme.field, in: .circle)
                }
                .buttonStyle(.plain).accessibilityLabel("Back")
                Spacer()
                right()
            }
            .padding(.top, 4).padding(.bottom, 8)
            Text(title).font(.system(size: 25, weight: .bold)).tracking(-0.4).lineLimit(2)
            Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().lineLimit(lines).padding(.top, 2).padding(.bottom, 6)
        }
        .padding(.horizontal, 22).padding(.top, 22)
    }

    private func times(_ n: Int) -> String { n == 1 ? "1 time" : "\(n) times" }

    /// "Ch 2".
    private func ch(_ t: Double) -> String { "Ch \(chapterIndex(at: t, in: book.chapters) + 1)" }

    /// "Ch 2, 4:10", or with another joiner.
    private func chAt(_ t: Double, joiner: String = ", ") -> String { castPlace(t, in: book, joiner: joiner) }

    /// "Low Water 31:40": the chapter of the place and how far into it.
    private func placeWords(_ place: Double) -> String { castPlaceWords(place, in: book) }
}

/// "Ch 2, 4:10", or with another joiner.
func castPlace(_ t: Double, in book: Book, joiner: String) -> String {
    let i = chapterIndex(at: t, in: book.chapters)
    let start = book.chapters.isEmpty ? 0 : book.chapters[i].start
    return "Ch \(i + 1)\(joiner)\(Words.clock(t - start))"
}

/// "Low Water 31:40": the chapter of the place and how far into it.
func castPlaceWords(_ place: Double, in book: Book) -> String {
    guard !book.chapters.isEmpty else { return Words.clock(place) }
    let chapter = book.chapters[chapterIndex(at: place, in: book.chapters)]
    return "\(chapter.title) \(Words.clock(place - chapter.start))"
}

/// "1 scene", "9 scenes".
func scenes(_ n: Int) -> String { n == 1 ? "1 scene" : "\(n) scenes" }

func castHeading(_ text: String) -> some View {
    Text(text).font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).padding(.bottom, 4)
}

func capsule(_ title: String, icon: String? = nil, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 12)) }
            Text(title).lineLimit(1)
        }
        .font(.system(size: 14.5, weight: .semibold)).padding(.horizontal, 12).frame(height: 36).background(Theme.field, in: .capsule)
    }
    .buttonStyle(.plain)
}

func smallPill(_ title: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 11).frame(height: 30).background(Theme.card, in: .capsule).overlay(Capsule().stroke(Theme.hair))
    }
    .buttonStyle(.plain)
}

/// A round mark with a person's initials: "C" for Clark, "MQ" for Mara Quint.
struct Avatar: View {
    let name: String

    var body: some View {
        let words = name.split(separator: " ")
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first.map { String($0).uppercased() } }.joined()
        Text(letters).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
            .frame(width: 38, height: 38).background(Theme.field, in: .circle)
            .accessibilityHidden(true)
    }
}

/// A line a person was named in: where, the line, and play. A tap on the line while it plays goes there in the book.
struct PassageRow: View {
    let model: Model
    let book: Book
    let meta: String
    let passage: CastPassage
    let done: () -> Void

    var body: some View {
        let previously = model.previously, range = passage.range
        let on = previously.book == book.id && previously.range == range && (previously.playing || previously.preparing)
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if passage.kept {
                        Text("\(Text("You kept this").fontWeight(.semibold).foregroundStyle(Theme.keptInk)) · \(meta)")
                    } else {
                        Text(meta)
                    }
                }
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
                Text(passage.text.isEmpty ? "No words here yet." : "\u{201C}\(passage.text)\u{201D}").font(.system(size: 15, design: .serif)).lineSpacing(2).lineLimit(4)
                if on {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.field)
                            Capsule().fill(Color.primary).frame(width: geo.size.width * previously.progress)
                        }
                    }
                    .frame(height: 3).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture {
                if on {
                    previously.goToWords()
                    done()
                } else {
                    model.hear(book, range)
                }
            }
            PlayButton(on: on) { on ? previously.stop() : model.hear(book, range) }.padding(.top, 6)
        }
        .padding(.vertical, 9)
    }
}

struct PlayButton: View {
    let on: Bool
    var size: CGFloat = 32
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: size * 0.34)).frame(width: size, height: size)
                .background(Theme.card, in: .circle).overlay(Circle().stroke(Theme.hair))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Stop" : "Play")
    }
}

/// The dark pill at the foot of the sheets.
func pill(_ title: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title).font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 46)
            .background(Color.primary.opacity(enabled ? 1 : 0.3), in: .capsule).foregroundStyle(Theme.ground)
    }
    .buttonStyle(.plain).disabled(!enabled)
}

/// Split…: tick the spellings that belong to someone else, and name that person.
private struct SplitSheet: View {
    let model: Model
    let book: Book
    let member: CastEntry
    let load: CastLoad
    let split: ([String], String?) -> Void
    @State private var ticked: Set<String> = []
    @State private var name = ""
    /// Set once the listener types a name, so ticking no longer changes it.
    @State private var typed = false

    var body: some View {
        let spellings = member.spellings
        let passages = member.passages
        let previously = model.previously
        let n = ticked.count
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Split \(member.person.name)").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                Text("Tick the spellings that belong to someone else.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 10)
                ForEach(Array(spellings.enumerated()), id: \.offset) { index, s in
                    let on = ticked.contains(s.spelling)
                    let range = passages.first { $0.at == s.last }?.range
                    let playing = range.map { r in previously.book == book.id && previously.range == r && (previously.playing || previously.preparing) } ?? false
                    HStack(spacing: 12) {
                        Button {
                            if on { ticked.remove(s.spelling) } else { ticked.insert(s.spelling) }
                            if !typed { name = ticked.max { $0.count != $1.count ? $0.count < $1.count : $0 > $1 } ?? "" }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(on ? Theme.ground : .clear)
                                    .frame(width: 26, height: 26)
                                    .background(on ? Color.primary : .clear, in: .circle)
                                    .overlay(Circle().stroke(on ? Color.primary : Color.secondary.opacity(0.5), lineWidth: 2))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.spelling).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                    Text(span(s.first, s.last)).font(.system(size: 12.5)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 6)
                                Text(s.count == 1 ? "1 time" : "\(s.count) times").font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        if let range {
                            PlayButton(on: playing, size: 30) { playing ? previously.stop() : model.hear(book, range) }
                        }
                    }
                    .padding(.vertical, 8)
                    if index < spellings.count - 1 { Divider() }
                }
                Text("The other person").font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).padding(.top, 16)
                HStack(spacing: 10) {
                    Text("Name").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    TextField("", text: Binding(get: { name }, set: { name = $0; typed = true })).font(.system(size: 16))
                        .autocorrectionDisabled().textInputAutocapitalization(.words)
                }
                .padding(.horizontal, 14).frame(height: 46)
                .background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair))
                .padding(.top, 6)
                pill(n == 0 ? "Split off" : "Split off \(n) \(n == 1 ? "spelling" : "spellings")", enabled: n > 0 && n < spellings.count && !name.trimmingCharacters(in: .whitespaces).isEmpty) {
                    // A name made up here is not kept: the person is named from their heard spellings as they come.
                    split(spellings.map(\.spelling).filter(ticked.contains), typed ? name : nil)
                }
                .padding(.top, 16)
                Text("Kept with this book. Undo it any time under Fix.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.top, 12)
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .background(Theme.ground)
    }

    /// "Ch 3 to Ch 9", or "Ch 7".
    private func span(_ first: Double, _ last: Double) -> String {
        let a = chapterIndex(at: first, in: book.chapters) + 1, b = chapterIndex(at: last, in: book.chapters) + 1
        return a == b ? "Ch \(a)" : "Ch \(a) to Ch \(b)"
    }
}

/// Merge with…: pick the person this one really is. The one picked keeps the name.
private struct MergeSheet: View {
    let member: CastEntry
    let load: CastLoad
    let chapters: [Chapter]
    let merge: (CastEntry) -> Void
    @State private var picked: Int?

    var body: some View {
        let others = load.members.filter { $0.person.id != member.person.id }
        let into = others.first { $0.person.id == picked }
        let name = member.person.name
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(name) is the same as\u{2026}").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                Text("Pick the person \(name) really is.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 10)
                ForEach(Array(others.enumerated()), id: \.offset) { index, other in
                    let on = picked == other.person.id
                    Button { picked = other.person.id } label: {
                        HStack(spacing: 12) {
                            Circle().strokeBorder(on ? Color.primary : Color.secondary.opacity(0.5), lineWidth: on ? 7 : 2).frame(width: 24, height: 24)
                            Avatar(name: other.person.name)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(other.person.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                Text(span(other.first, other.last)).font(.system(size: 12.5)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 6)
                            Text(other.count == 1 ? "1 time" : "\(other.count) times").font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.vertical, 8).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    if index < others.count - 1 { Divider() }
                }
                pill(into.map { "Join with \($0.person.name)" } ?? "Join", enabled: into != nil) {
                    if let into { merge(into) }
                }
                .padding(.top, 18)
                if let into {
                    Text("\(into.person.name) keeps the name. Split\u{2026} can undo it.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.top, 12)
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .background(Theme.ground)
    }

    private func span(_ first: Double, _ last: Double) -> String {
        let a = chapterIndex(at: first, in: chapters) + 1, b = chapterIndex(at: last, in: chapters) + 1
        return a == b ? "Ch \(a)" : "Ch \(a) to Ch \(b)"
    }
}
