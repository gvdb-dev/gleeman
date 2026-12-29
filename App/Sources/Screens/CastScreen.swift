import GleemanKit
import SwiftUI

/// What a book's map is made from: the people, and the places, things and ideas the listener keeps, from what was heard before the place.
struct CastLoad: Sendable {
    /// Whether the people the app finds show; those the listener kept always do, as do places, things and ideas.
    var state: CastState
    /// Everyone and everything so far, with passages and spellings, all made here off the main actor. Ideas last.
    var members: [CastEntry]
    /// Those taken out, by the name they had, to put back.
    var takenOut: [CastFixLine] = []
    /// The colour each has on the maps, and the most any two are together: the same on every map of this reading.
    var groups: [Int: Int] = [:]
    var closest = 0.0
    /// The story's people before the edits, which the edits are made against.
    var story: Story
    var edits: CastEdits
    var listened: Listened
    var place: Double
    /// Where the names kept by hand are said, so the sheets need not look again.
    var uses = CastUses()
    /// Which reading of the book this is: the numbers of its members hold for this one only.
    var reading = 0
    /// It has a map from the Mac, or one someone sent, which opens as far as the book was heard.
    var isMade = false
    var isSent = false
    /// The recording is known well enough for the map to be sent.
    var canSend = false
    /// For the row that opens a map that waits.
    var waitsWords: String { "\(isSent ? "Sent to you" : "From your Mac"), opens as you listen" }
    /// That map has shown nothing yet.
    var waits: Bool { isMade && state == .shown && members.isEmpty && takenOut.isEmpty }
    var people: [Person] { story.people }
    /// The listener kept something besides people.
    var hasKept: Bool { members.contains { $0.person.kind != .person } }
    /// "8 people and 3 ideas", nil with nothing yet.
    var words: String? { mapWords(members.map(\.person.kind)) }

    /// Reads the book's story, edits and heard words off the main actor, and makes everything the map shows. `passages` only for
    /// the map's own screen: the rows that open it need the count alone. `reached` is how far the listener is, where `place` is further on:
    /// a map from the Mac tells nothing past it.
    @concurrent nonisolated static func load(_ door: MapDoor, listened: Listened, place: Double, reached: Double? = nil, marks: [Mark], showCast: Bool?, passages: Bool) async -> CastLoad {
        let isMade = door.isMade, edits = door.edits(listened: listened, place: min(place, reached ?? place)), kind = door.kind, state = castState(showCast: showCast, kind: kind)
        var out = CastLoad(state: state, members: [], story: Story(people: [], scenes: [], links: [], kind: kind ?? .undecided, madeFrom: 0, music: false),
                           edits: edits, listened: listened, place: place, isMade: isMade, isSent: door.isSent, canSend: passages && door.canSend)
        guard state == .shown || !edits.isEmpty else { return out }
        let words = HeardWords.recent(door.folder.appending(path: HeardWords.fileName))?.words
        let story = door.story(listened: listened, place: isMade ? min(place, reached ?? place) : place, words: words) ?? out.story
        out.story = story
        // What was kept by hand shows at once; the people wait for the book rule.
        out.members = bookMap(story, listened: listened, place: place, edits: edits, words: words, marks: marks, showPeople: state == .shown, passages: passages, memo: out.uses)
        if passages {
            out.takenOut = castTakenOut(story: story, listened: listened, place: place, edits: edits, words: words, members: out.members, memo: out.uses)
            out.groups = mapGroups(out.members, place: place, known: Set(edits.known))
            out.closest = mapClosest(out.members)
        }
        return out
    }

    /// The fixes that made this person, off the main actor.
    @concurrent nonisolated func fixes(of who: Person, folder: URL) async -> [CastFixLine] {
        castFixes(who, story: story, listened: listened, place: place, edits: edits, words: HeardWords.recent(folder.appending(path: HeardWords.fileName))?.words, memo: uses)
    }

    static let notKept = (title: "That was not kept", message: "The iPhone could not save it. Check there is room, then try again.")

    /// The last change asked for in each book, which the next one waits for.
    @MainActor private static var saving: [UUID: Task<Bool, Never>] = [:]

    /// Returns once every change asked for so far is kept.
    @MainActor static func settled(_ book: UUID) async { _ = await saving[book]?.value }

    /// Makes a change to the edits kept with a book, one after another and always on what the file holds, so no two lose each other.
    /// The catch-up is made again after, so the card and Where Was I? use it. False when it could not be kept.
    /// With a map someone sent, the change is made to what shows, the sender's too, and what it touched is the listener's from then on;
    /// `ownOnly` leaves the sender's out of it.
    @discardableResult @MainActor static func change(_ model: Model, _ book: Book, ownOnly: Bool = false, _ edit: @escaping @MainActor (inout CastEdits) -> Void) async -> Bool {
        let url = model.library.map(for: book.id), before = saving[book.id]
        let task = Task { () -> Bool in
            _ = await before?.value
            let found = await Task.detached { SavedFile.read(CastEdits.self, from: url) }.value
            var edits: CastEdits
            switch found {
            case .kept(let there): edits = there
            case .missing: edits = CastEdits()
            // Nothing is written over what may still be there.
            case .unreadable:
                await model.log.write("cast edit failed", ["why": "unreadable"])
                return false
            }
            if edits.dropped > 0 {
                // Some of it made no sense: the file is kept beside the new one as it was.
                await model.log.write("cast edits damaged", ["left out": String(edits.dropped)])
                let aside = url.deletingLastPathComponent().appending(path: "\(url.lastPathComponent).damaged-\(Int(Date.now.timeIntervalSince1970))")
                do { try FileManager.default.copyItem(at: url, to: aside) } catch {
                    await model.log.write("cast edit failed", ["why": "\(error)"])
                    return false
                }
                edits.dropped = 0
            }
            let here = model.books.first { $0.id == book.id } ?? book, door = MapDoor(here, in: model.library), records = await Comeback.records(model, here)
            if !ownOnly {
                let own = edits
                edits = await Task.detached { door.laid(over: own, listened: records.listened, place: records.place) }.value
            }
            edit(&edits)
            let changed = edits, at = records.listened.furthest(records.place)
            let (made, why) = await Task.detached { () -> (CastEdits, String?) in
                var made = changed
                made.settle()
                made.stamp(at: at)
                do { try made.write(to: url); return (made, nil) } catch { return (made, "\(error)") }
            }.value
            if let why {
                await model.log.write("cast edit failed", ["why": why])
                return false
            }
            await model.log.write("cast edited", ["names": String(made.names.count), "merged": String(made.merged.count), "split": String(made.split.count),
                                                  "taken out": String(made.hidden.count), "lines": String(made.lines.count), "kept": String(made.kept.count),
                                                  "notes": String(made.notes.count), "links": String(made.ties.count), "ideas": String(made.ideas.count),
                                                  "moments": String(made.ideas.reduce(0) { $0 + $1.moments.count }), "kinds": String(made.kinds.count)])
            return true
        }
        saving[book.id] = task
        let kept = await task.value
        // Not waited for: on a long book it takes seconds, and what was changed is kept already.
        if kept, let open = model.player.book, open.id == book.id { Task { await model.comeback.prepare(model, open, again: true) } }
        return kept
    }
}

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

/// The book map: the listener's ideas, who's who so far from the book's own words, and the places and things they named. The list;
/// a page for each with the listener's note, what it is linked to and where it came up; the whole map, and the map round one; and Fix…, which keeps every
/// correction with the book.
/// Only what was heard, before the place, ever shows.
struct CastScreen: View {
    let model: Model
    let book: Book
    /// A spelling of the person to open at, from Where Was I?. Back from that person goes back there.
    var start: String?
    let back: () -> Void
    /// Closes the sheet, after a jump, so the way back shows on the cover.
    let done: () -> Void

    /// A page opened from the list: a person, or the map round them, each by one of their spellings; or the whole map.
    private enum Step: Hashable {
        case person(String), map(String), whole
        var key: String? { switch self { case .person(let k), .map(let k): k; case .whole: nil } }
    }

    @State private var load: CastLoad?
    @State private var reading = 0
    /// The pages opened, the one showing last.
    @State private var trail: [Step] = []
    @State private var sheet: Sheet?
    /// What to open once the sheet showing has gone.
    @State private var next: (() -> Void)?
    @State private var renaming = false
    @State private var taken = false
    @State private var forgetting = false
    /// The one kind the list shows, or all.
    @State private var filter: MapKind?
    @State private var newName = ""
    /// How the whole map was left.
    @State private var look = MapLook()
    /// Where everyone was on the whole map, for the map round the one put in the middle to begin from.
    @State private var glide: MapGlide?
    /// Which way round the ring of each is drawn, by name, so it is the same when they are seen again.
    @State private var turned: [String: Bool] = [:]

    /// A change could not be kept.
    @State private var notKept = false
    /// Everyone on the page is listed, not only the first eight they are linked to.
    @State private var allLinks: String?

    private enum Sheet: Identifiable {
        case fix, split, merge, note, who(Double), send, pick, link(String), move(CastPassage), said
        var id: String {
            switch self {
            case .fix: "fix"
            case .split: "split"
            case .merge: "merge"
            case .note: "note"
            case .who: "who"
            case .send: "send"
            case .pick: "pick"
            case .link(let key): "link \(key)"
            case .move(let line): "move \(line.at)"
            case .said: "said"
            }
        }
    }

    var body: some View {
        Group {
            if let load {
                if trail.last == .whole {
                    whole(load)
                } else if let step = trail.last, let key = step.key, let member = member(key, in: load) {
                    if case .map = step { map(member, load) } else { page(member, load) }
                } else {
                    list(load)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header("Book map", book.title) {}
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
        // Made again in a new way while it was open: a fix is never made on the old one.
        .onChange(of: model.mapsUsed) { Task { await reload() } }
        .sheet(item: $sheet, onDismiss: { next?(); next = nil }) { which in
            if let load { sheetView(which, load).presentationDragIndicator(.visible) }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName).autocorrectionDisabled().textInputAutocapitalization(.words)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                guard let load, let key = trail.last?.key, let member = member(key, in: load) else { return }
                if let id = member.ideaID, let other = load.edits.idea(named: newName), other.id != id { taken = true; return }
                change { $0.rename(member.person, to: newName) }
            }
        }
        .alert(CastLoad.notKept.title, isPresented: $notKept) { Button("OK") {} } message: { Text(CastLoad.notKept.message) }
        .alert("You already have an idea called that", isPresented: $taken) { Button("OK") {} }
        .confirmationDialog("Delete this idea?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Delete idea", role: .destructive) {
                guard let load, let key = trail.last?.key, let id = member(key, in: load)?.ideaID else { return }
                trail.removeLast()
                change { $0.forgetIdea(id) }
            }
        } message: { Text("Its note and links go with it. Your marks stay.") }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ which: Sheet, _ load: CastLoad) -> some View {
        if case .who(let place) = which {
            KeepSheet(model: model, book: book, place: place, playing: model.player.book?.id == book.id && model.player.isPlaying) { kept in
                change { kept.make(in: &$0, at: place, mark: nil) }
            }
        } else if case .send = which {
            SendMapSheet(model: model, book: book, load: load)
        } else if let key = trail.last?.key, let member = member(key, in: load) {
            let who = member.person, others = load.members.filter { $0.person.id != who.id }
            switch which {
            case .who, .send: EmptyView()
            case .fix:
                FixSheet(member: member, load: load, folder: model.library.home(for: book.id), alone: others.isEmpty,
                         same: others.contains { $0.person.kind == who.kind }) { act in
                    switch act {
                    case .rename: then { newName = who.name; renaming = true }
                    case .merge: then { sheet = .merge }
                    case .split: then { sheet = .split }
                    case .link: then { sheet = .pick }
                    case .kind(let kind):
                        change { $0.setKind(who, to: kind) }
                        sheet = nil
                    case .forget: then { forgetting = true }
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
                NoteSheet(name: who.name, hint: who.kind == .person ? "Who they are, in your words" : who.kind == .idea ? "What it means in this book" : "What it is, in your words", note: member.note ?? "") { text in
                    change { $0.setNote(text, for: who) }
                    sheet = nil
                }
            case .pick:
                PersonPicker(title: "Link \(who.inline) to\u{2026}", sub: load.hasKept ? "Next, say how they are linked." : "Pick someone. Next, say what \(who.inline) is to them.", people: others, typed: false) { found, _ in
                    if let key = found.flatMap({ lead($0.person) }) { then { sheet = .link(key) } }
                }
            case .link(let key):
                if let other = others.first(where: { $0.person.spellings[key] != nil }) {
                    // Read with a person first and an idea last: Clark fears loneliness.
                    let turned = who.kind.rank > other.person.kind.rank, a = turned ? other : member, b = turned ? member : other
                    LinkSheet(model: model, book: book, a: a, b: b) { kind, word in
                        change { if kind == nil && word.isEmpty { $0.untie(a.person, b.person, made: a.linked.first { $0.id == b.id }?.made) } else { $0.tie(a.person, to: b.person, kind, word: word) } }
                        sheet = nil
                    }
                }
            case .move(let line):
                PersonPicker(title: who.kind == .person ? "Who is it here?" : "What is it here?", sub: "Only this line moves. The others stay with \(who.inline).",
                             people: others.filter { $0.person.kind != .idea }, typed: who.kind == .person) { found, name in
                    // By a spelling heard, so none from further on shows.
                    if let to = found.flatMap({ $0.spellings.first?.spelling ?? lead($0.person) }) ?? name { change { $0.move(who, line: line, to: to) } }
                    sheet = nil
                }
            case .said:
                if let said = member.said {
                    SaidSheet(model: model, book: book, idea: who.name, said: said) { line in change { $0.keepIdea(who.name, at: line.at) } }
                } else {
                    Color.clear.onAppear { sheet = nil }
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
        let records = await Comeback.records(model, book), open = model.player.book, marks = (try? await model.marks.marks(for: book.id)) ?? []
        let made = await CastLoad.load(MapDoor(model.books.first { $0.id == book.id } ?? book, in: model.library), listened: records.listened, place: records.place, marks: marks,
                                       showCast: open?.id == book.id ? open?.showCast : (model.books.first { $0.id == book.id } ?? book).showCast, passages: true)
        guard mine == reading else { return }
        load = made
        load?.reading = mine
        // Someone with no line left has no page to show, nor a sheet about them.
        let left = trail.filter { $0.key.map { member($0, in: made) != nil } ?? true }
        if left.count != trail.count {
            trail = left
            if sheet != nil { sheet = nil }
        }
    }

    private func change(_ edit: @escaping @MainActor (inout CastEdits) -> Void) {
        Task {
            if await !CastLoad.change(model, book, edit) { notKept = true }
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

    private var share: some View {
        Button { sheet = .send } label: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .semibold)).offset(y: -1).frame(width: 34, height: 34).background(Theme.field, in: .circle)
        }
        .buttonStyle(.plain).accessibilityLabel("Send this map")
    }

    private var plus: some View {
        Button { Task { sheet = .who(await Comeback.records(model, book).place) } } label: {
            Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).background(Theme.field, in: .circle)
        }
        .buttonStyle(.plain).accessibilityLabel("Add to the map")
    }

    private func list(_ load: CastLoad) -> some View {
        let all = Dictionary(grouping: load.members, by: \.person.kind)
        let people = all[.person] ?? [], ideas = all[.idea] ?? [], places = all[.place] ?? [], things = all[.thing] ?? []
        let kinds = MapKind.allCases.filter { $0 == .person || all[$0] != nil }, only = filter.flatMap { kinds.contains($0) ? $0 : nil }
        // The map opens from the first heading with anyone linked to anything.
        let middle = ((only == nil || only == .idea ? ideas : []) + (only == nil || only == .person ? people : []) + (only == nil || only == .place ? places : [])
            + (only == nil || only == .thing ? things : [])).first { !$0.linked.isEmpty }
        let leads: MapKind = only ?? (ideas.isEmpty ? people.isEmpty && !(places + things).isEmpty ? .place : .person : .idea)
        return VStack(alignment: .leading, spacing: 0) {
            header("Book map", "\(book.title) · \(load.waits && load.place < 1 ? "not started" : "up to \(placeWords(load.place))")") {
                HStack(spacing: 8) {
                    if load.canSend, !load.members.isEmpty { share }
                    if !load.waits || load.place >= 1 { plus }
                }
            }
            if load.waits {
                nobody
            } else {
            if kinds.count > 1 { KindFilter(kinds: kinds, chosen: $filter).padding(.top, 4).padding(.bottom, 10) }
            else { Color.clear.frame(height: 14) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !ideas.isEmpty, only == nil || only == .idea {
                        section("Ideas", leads == .idea ? middle : nil)
                        rows(ideas)
                    }
                    if only == nil || only == .person {
                        section("People", leads == .person ? middle : nil).padding(.top, leads == .person ? 0 : 18)
                        // Places and things stay in reach below a long cast.
                        let short = only == nil && kinds.count > 1 && people.count > 9
                        rows(short ? Array(people.prefix(8)) : people)
                        if short {
                            Button { filter = .person } label: {
                                Text("All \(people.count) people").font(.system(size: 15, weight: .semibold)).padding(.vertical, 11).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                        peopleNote(load, none: people.isEmpty)
                    }
                    if only == .place || only == .thing {
                        section(only == .place ? "Places" : "Things", middle)
                        rows(only == .place ? places : things)
                    } else if only == nil, !(places + things).isEmpty {
                        section("Places and things", leads == .place ? middle : nil).padding(.top, 18)
                        rows((places + things).sorted { $0.count > $1.count })
                    }
                    if only == nil || only == .idea, ideas.isEmpty || load.state == .hidden {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Keep as you listen").font(.system(size: 15.5, weight: .semibold))
                            Text("\(keepHint) when an idea comes up, or add a mark to one later.").font(.system(size: 15)).lineSpacing(2)
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.field, in: .rect(cornerRadius: 16)).padding(.top, 20)
                    }
                    if only == nil, !load.takenOut.isEmpty {
                        castHeading("Taken out").padding(.top, 22)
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
    }

    /// A map from the Mac before anyone in it was reached. It says nothing of what is to come, not even how much.
    private var nobody: some View {
        VStack(spacing: 0) {
            Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 32, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Nobody yet").font(.system(size: 19, weight: .bold)).tracking(-0.2).padding(.top, 20)
            Text("People, places and links appear here as you reach them. Nothing from further on is shown.").font(.system(size: 15.5)).foregroundStyle(.secondary)
                .lineSpacing(3).multilineTextAlignment(.center).frame(maxWidth: 310).padding(.top, 8)
        }
        .padding(.horizontal, 22).padding(.top, 130).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The button is beside Mark only where Mark is large.
    private var keepHint: String { model.player.book?.id == book.id && model.player.markButton == .large ? "Press the button beside Mark" : "Press + here" }

    private func section(_ title: String, _ middle: CastEntry?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            castHeading(title)
            Spacer()
            if middle != nil {
                Button { look = MapLook(kind: filter); trail.append(.whole) } label: { Text("See map").font(.system(size: 14.5, weight: .semibold)).contentShape(.rect) }.buttonStyle(.plain)
            }
        }
    }

    private func rows(_ members: [CastEntry]) -> some View {
        ForEach(members, id: \.person.id) { member in
            Button { if let key = lead(member.person) { trail.append(.person(key)) } } label: {
                HStack(spacing: 12) {
                    KindMark(name: member.person.name, kind: member.person.kind)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(member.person.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                        if let under = under(member) { Text(under).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 6)
                    Text(countWords(member)).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                .padding(.vertical, 9).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if member.person.id != members.last?.person.id { Divider() }
        }
    }

    private func under(_ member: CastEntry) -> String? {
        if member.person.kind == .idea { return member.about ?? (member.count > 0 ? "First kept \(ch(member.first))" : nil) }
        return heardWords(first: ch(member.first), last: ch(member.last))
    }

    /// Why the people are not here, or not all of them.
    @ViewBuilder private func peopleNote(_ load: CastLoad, none: Bool) -> some View {
        switch load.state {
        case .shown:
            if none { quiet("Nobody named yet.") }
        case .reading:
            quiet(none ? "Gleeman finds the people after about an hour of the book." : "The ones you kept. Gleeman finds the rest after about an hour of the book.")
        // Of a book no longer here the choice cannot be changed.
        case .hidden where model.isGone(book.id): EmptyView()
        case .hidden:
            let off = load.story.kind == .on
            Button {
                Task {
                    await model.setShowCast(book, true)
                    await reload()
                }
            } label: {
                Text("\(off ? "People are left out of this book\u{2019}s map." : "This book names few people, so Gleeman leaves them out.") \(Text("Show people").fontWeight(.semibold).foregroundStyle(Color.primary))")
                    .font(.system(size: 14.5)).foregroundStyle(.secondary).lineSpacing(2).multilineTextAlignment(.leading).contentShape(.rect)
            }
            .buttonStyle(.plain).padding(.top, 2)
        }
    }

    private func quiet(_ text: String) -> some View { Text(text).font(.system(size: 14.5)).foregroundStyle(.secondary).lineSpacing(2).padding(.top, 4) }

    // MARK: A person

    private func page(_ member: CastEntry, _ load: CastLoad) -> some View {
        let person = member.person, passages = member.passages, kind = person.kind, idea = kind == .idea
        let sub = idea ? (member.count == 0 ? "Idea · no moments yet" : "Idea · \(countWords(member)) · first kept \(chAt(member.first))")
            : "\(kind == .person ? "" : kind.title + " · ")\(earlierWords(member, in: book) ?? "\(countWords(member)) · first heard \(chAt(member.first))")"
        return VStack(alignment: .leading, spacing: 0) {
            header(person.name, sub, lines: 2) {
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
                                    Text("Add a note about \(person.inline)").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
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
                        let shown = allLinks == lead(person) ? member.linked.count : 8
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(member.linked.prefix(shown).enumerated()), id: \.offset) { index, other in
                                Button { open(other.id, in: load) } label: {
                                    HStack(spacing: 12) {
                                        KindMark(name: other.name, kind: other.what)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(other.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                            Text(other.row).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 6)
                                        if other.scenes > 0, other.moments == nil, !other.saysHowOften { Text(scenes(other.scenes)).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit() }
                                    }
                                    .padding(.vertical, 8).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                if index < min(shown, member.linked.count) - 1 { Divider() }
                            }
                            if member.linked.count > shown {
                                Button { allLinks = lead(person) } label: {
                                    Text("Show all \(member.linked.count)").font(.system(size: 14.5, weight: .semibold)).padding(.vertical, 10).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !passages.isEmpty { castHeading(idea ? "Your moments" : kind == .person ? "Where \(person.name) came up" : "Where it came up").padding(.top, 18) }
                    ForEach(Array(passages.enumerated()), id: \.offset) { index, passage in
                        PassageRow(model: model, book: book, meta: chAt(passage.at, joiner: " · "), passage: passage, done: done)
                            .contextMenu {
                                if !model.isGone(book.id) { Button("Play from here", systemImage: "play") { jump(passage.range.lowerBound) } }
                                if let id = member.ideaID {
                                    if let moment = passage.moment {
                                        Button("Take out of \(person.inline)", systemImage: "minus.circle", role: .destructive) { change { $0.drop(moment, from: id) } }
                                    }
                                } else if !person.spellings.isEmpty, !passage.text.isEmpty {
                                    Button(kind == .person ? "This is someone else\u{2026}" : "This is something else\u{2026}", systemImage: kind == .person ? "person.2" : "arrow.left.arrow.right") { sheet = .move(passage) }
                                    Button(kind == .person ? "Not a person here" : "Not here", systemImage: kind == .person ? "person.slash" : "minus.circle", role: .destructive) {
                                        change { $0.move(person, line: passage, to: nil) }
                                    }
                                }
                            }
                        if index < passages.count - 1 { Divider() }
                    }
                    if idea, member.count == 0 { quiet("\(keepHint), or add a mark to it from the marks page.").padding(.top, 14) }
                    if let said = member.said {
                        HStack(spacing: 12) {
                            Text("\u{201C}\(said.word)\u{201D} is said in \(said.lines.count) \(member.count == 0 ? "" : "more ")\(said.lines.count == 1 ? "line" : "lines") you have heard.").font(.system(size: 14.5)).lineSpacing(2)
                            Spacer(minLength: 0)
                            smallPill("Look") { sheet = .said }
                        }
                        .padding(14).background(Theme.field, in: .rect(cornerRadius: 16)).padding(.top, 14)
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

    private func whole(_ load: CastLoad) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Whole map", "\(book.title) · \(look.back(from: load.place).map { "at \(book.chapters.isEmpty ? Words.clock($0) : book.chapters[chapterIndex(at: $0, in: book.chapters)].title)" } ?? "up to \(placeWords(load.place))")") {}
            WholeMapView(book: book, load: load, folder: model.library.home(for: book.id), colours: MapColours(model.look(for: book)), look: $look, centre: { entry, from in
                if let key = lead(entry.person), member(key, in: load) != nil {
                    glide = from
                    trail.append(.map(key))
                }
            }, open: { entry in
                if let key = lead(entry.person), member(key, in: load) != nil { trail.append(.person(key)) }
            })
        }
    }

    private func map(_ member: CastEntry, _ load: CastLoad) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(member.person.name, "Links so far, up to \(placeWords(load.place))") {}
            CastMap(model: model, book: book, member: member, members: load.members, groups: load.groups, closest: load.closest, colours: MapColours(model.look(for: book)), glide: $glide, turned: $turned, centre: { id in
                if let found = load.members.first(where: { $0.person.id == id }), !found.linked.isEmpty, let key = lead(found.person) {
                    withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .spring(duration: 0.55, bounce: 0.18)) { trail[trail.count - 1] = .map(key) }
                }
            }, open: { open($0, in: load) }, link: { id in
                if let found = load.members.first(where: { $0.person.id == id }), let key = lead(found.person) { sheet = .link(key) }
            })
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
            Text(title).font(.system(size: 25, weight: .bold)).tracking(-0.4).lineLimit(2).accessibilityAddTraits(.isHeader)
            Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().lineLimit(lines).padding(.top, 2).padding(.bottom, 6)
        }
        .padding(.horizontal, 22).padding(.top, 22)
    }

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
    Text(text).font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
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
        Text(initials(name)).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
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
                    if passage.mark != nil {
                        Text("\(Text("Mark").fontWeight(.semibold).foregroundStyle(Theme.keptInk)) · \(meta)")
                    } else if passage.kept {
                        Text("\(Text(passage.theirs ? "Sent to you" : "You kept this").fontWeight(.semibold).foregroundStyle(Theme.keptInk)) · \(meta)")
                    } else {
                        Text(meta)
                    }
                }
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
                line.font(.system(size: 15, design: .serif)).lineSpacing(2).lineLimit(4)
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
            if !model.isGone(book.id) { PlayButton(on: on) { on ? previously.stop() : model.hear(book, range) }.padding(.top, 6) }
        }
        .padding(.vertical, 9)
    }

    /// A mark is as it is on the marks page: yellow, and without quotation marks.
    private var line: Text {
        if passage.text.isEmpty { return Text("No words here yet.") }
        guard passage.mark != nil else { return Text("\u{201C}\(passage.text)\u{201D}") }
        var marked = AttributedString(passage.text)
        marked.backgroundColor = Theme.mark.opacity(0.34)
        return Text(marked)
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

/// The lines heard that say an idea's word, to keep the ones that belong to it.
private struct SaidSheet: View {
    let model: Model
    let book: Book
    let idea: String
    let said: IdeaSaid
    let keep: (CastPassage) -> Void
    /// Kept a moment ago: they go from the list when it is made again.
    @State private var kept: Set<Double> = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("\u{201C}\(said.word)\u{201D}").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                Text("Lines you have heard that say it. Keep the ones that belong to \(idea).").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 8)
                ForEach(said.lines, id: \.at) { line in
                    VStack(alignment: .leading, spacing: 0) {
                        PassageRow(model: model, book: book, meta: castPlace(line.at, in: book, joiner: " · "), passage: line, done: {})
                        let gone = kept.contains(line.at)
                        smallPill(gone ? "Kept" : "Keep") { if kept.insert(line.at).inserted { keep(line) } }.disabled(gone).opacity(gone ? 0.5 : 1).padding(.bottom, 10)
                    }
                    Divider()
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .background(Theme.ground)
        .presentationDetents([.fraction(0.72), .large])
    }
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
                Text("Split \(member.person.inline)").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                Text("Tick the spellings that belong to someone else.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 10)
                ForEach(Array(spellings.enumerated()), id: \.offset) { index, s in
                    let on = ticked.contains(s.spelling)
                    let range = passages.first { $0.at == s.last }?.range
                    let playing = range.map { r in previously.book == book.id && previously.range == r && (previously.playing || previously.preparing) } ?? false
                    HStack(spacing: 12) {
                        Button {
                            if on { ticked.remove(s.spelling) } else { ticked.insert(s.spelling) }
                            if !typed { name = ticked.max { $0.count != $1.count ? $0.count < $1.count : $0 > $1 }.map(writtenName) ?? "" }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(on ? Theme.ground : .clear)
                                    .frame(width: 26, height: 26)
                                    .background(on ? Theme.ink : .clear, in: .circle)
                                    .overlay(Circle().stroke(on ? Theme.ink : Color.secondary.opacity(0.5), lineWidth: 2))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(writtenName(s.spelling)).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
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
                            if !model.isGone(book.id) { PlayButton(on: playing, size: 30) { playing ? previously.stop() : model.hear(book, range) } }
                        }
                    }
                    .padding(.vertical, 8)
                    if index < spellings.count - 1 { Divider() }
                }
                Text(member.person.kind == .person ? "The other person" : "The other one").font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).padding(.top, 16)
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
        let others = load.members.filter { $0.person.id != member.person.id && $0.person.kind == member.person.kind }
        let into = others.first { $0.person.id == picked }
        let name = member.person.inline
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(name) is the same as\u{2026}").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                Text(member.person.kind == .person ? "Pick the person \(name) really is." : "Pick what \(name) really is.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 10)
                ForEach(Array(others.enumerated()), id: \.offset) { index, other in
                    let on = picked == other.person.id
                    Button { picked = other.person.id } label: {
                        HStack(spacing: 12) {
                            Circle().strokeBorder(on ? Theme.ink : Color.secondary.opacity(0.5), lineWidth: on ? 7 : 2).frame(width: 24, height: 24)
                            KindMark(name: other.person.name, kind: other.person.kind)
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
                pill(into.map { "Join with \($0.person.inline)" } ?? "Join", enabled: into != nil) {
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
