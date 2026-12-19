import GleemanKit
import SwiftUI

/// What Cast is made from for a book: who's who so far, with the listener's edits made, from what was heard before the place.
struct CastLoad: Sendable {
    var state: CastState
    /// Everyone heard so far, with their passages and spellings, all made here off the main actor.
    var members: [CastEntry]
    /// The story's people before the edits, which the edits are made against.
    var people: [Person]
    var edits: CastEdits
    var place: Double

    /// Reads the book's story, edits and heard words off the main actor, and makes everything Cast shows. `passages` only for
    /// the Cast screen itself: the Chapters row needs the count alone.
    @concurrent nonisolated static func load(folder: URL, listened: Listened, place: Double, showCast: Bool?, passages: Bool) async -> CastLoad {
        let story = Story.read(folder.appending(path: Story.fileName))
        let edits = CastEdits.read(folder.appending(path: CastEdits.fileName))
        let state = castState(showCast: showCast, kind: story?.kind)
        var members: [CastEntry] = []
        if let story, state == .shown {
            let words = HeardWords.read(folder.appending(path: HeardWords.fileName))?.words
            members = castEntries(story, listened: listened, place: place, edits: edits, words: words, passages: passages)
        }
        return CastLoad(state: state, members: members, people: story?.people ?? [], edits: edits, place: place)
    }

    /// Keeps these edits beside the book's story, off the main actor.
    @concurrent nonisolated static func save(_ edits: CastEdits, folder: URL) async {
        try? edits.write(to: folder.appending(path: CastEdits.fileName))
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

/// Cast: who's who so far, from the book's own words. The list, most named first; a person's page with the passages they were
/// named in and who they were often with; and Rename, Merge with… and Split…, kept with the book. Only what was heard, before
/// the place, ever shows.
struct CastScreen: View {
    let model: Model
    let book: Book
    /// A spelling of the person to open at, from Where Was I?. Back from that person goes back there.
    var start: String?
    let back: () -> Void
    /// Closes the sheet, after a jump, so the way back shows on the cover.
    let done: () -> Void

    @State private var load: CastLoad?
    /// The people opened, each by one of their spellings, the one showing last.
    @State private var trail: [String] = []
    @State private var sheet: Sheet?
    @State private var renaming = false
    @State private var newName = ""

    enum Sheet: String, Identifiable {
        case split, merge
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if let load {
                if load.state != .shown {
                    VStack(alignment: .leading, spacing: 0) {
                        header("Cast", book.title)
                        Text("Still reading this book. Cast is ready after about an hour of it.")
                            .font(.system(size: 16)).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.top, 18)
                        Spacer()
                    }
                } else if let key = trail.last, let member = member(key, in: load) {
                    page(member, load)
                } else {
                    list(load)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header("Cast", book.title)
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
        .task(id: book.id) {
            await reload()
            if let start, let load, member(start, in: load) != nil { trail = [start] }
        }
        .sheet(item: $sheet) { which in
            if let load, let key = trail.last, let member = member(key, in: load) {
                Group {
                    if which == .split {
                        SplitSheet(model: model, book: book, member: member, load: load) { spellings, name in
                            var edits = load.edits
                            edits.split(spellings, from: member.person, named: name, people: load.people)
                            // The page stays with the person the spellings were taken from.
                            let kept = member.person.spellings.filter { !spellings.contains($0.key) }
                            if let key = kept.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key })?.key { trail[trail.count - 1] = key }
                            // Held at once, so a second edit made before this one is saved builds on it.
                self.load?.edits = edits
                Task { await save(edits) }
                            sheet = nil
                        }
                    } else {
                        MergeSheet(member: member, load: load, chapters: book.chapters) { into in
                            var edits = load.edits
                            edits.merge(member.person, into: into.person, people: load.people)
                            if let key = lead(into.person) { trail[trail.count - 1] = key }
                            // Held at once, so a second edit made before this one is saved builds on it.
                self.load?.edits = edits
                Task { await save(edits) }
                            sheet = nil
                        }
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName).autocorrectionDisabled().textInputAutocapitalization(.words)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                guard let load, let key = trail.last, let member = member(key, in: load) else { return }
                var edits = load.edits
                edits.rename(member.person, to: newName)
                // Held at once, so a second edit made before this one is saved builds on it.
                self.load?.edits = edits
                Task { await save(edits) }
            }
        }
    }

    // MARK: Loading and keeping

    private func reload() async {
        let player = model.player
        guard player.book?.id == book.id else { return }
        await WordsFromAudio.shared.flush(model, book.id)
        load = await CastLoad.load(folder: model.library.folder(for: book.id), listened: player.listened, place: player.place,
                                   showCast: player.book?.showCast ?? book.showCast, passages: true)
    }

    /// Keeps the edits with the book, shows them, and makes the catch-up again so the card and Where Was I? use the new names.
    private func save(_ edits: CastEdits) async {
        await CastLoad.save(edits, folder: model.library.folder(for: book.id))
        await model.log.write("cast edited", ["names": String(edits.names.count), "merged": String(edits.merged.count), "split": String(edits.split.count)])
        await reload()
        if let open = model.player.book, open.id == book.id { await model.comeback.prepare(model, open, again: true) }
    }

    /// The person holding this spelling now.
    private func member(_ key: String, in load: CastLoad) -> CastEntry? {
        load.members.first { $0.person.spellings[key] != nil }
    }

    /// A spelling the person is found by: their most said.
    private func lead(_ p: Person) -> String? {
        p.spellings.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    }

    // MARK: The list

    private func list(_ load: CastLoad) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Cast", "\(book.title) · \(peopleSoFar(load.members.count))")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(load.members.enumerated()), id: \.offset) { index, member in
                        Button { if let key = lead(member.person) { trail.append(key) } } label: {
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
                    Text("From what you\u{2019}ve heard, up to \(placeWords(load.place)).").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 12)
                }
                .padding(.horizontal, 22).padding(.bottom, 30)
            }
        }
    }

    // MARK: A person

    private func page(_ member: CastEntry, _ load: CastLoad) -> some View {
        let person = member.person
        let passages = member.passages
        let others = load.members.filter { $0.person.id != person.id }
        return VStack(alignment: .leading, spacing: 0) {
            header(person.name, "\(times(member.count)) · first heard \(chAt(member.first)) · last heard \(chAt(member.last))", lines: 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        act("Rename") { newName = person.name; renaming = true }
                        act("Merge with\u{2026}") { sheet = .merge }.disabled(others.isEmpty)
                        act("Split\u{2026}") { sheet = .split }.disabled(member.spellings.count < 2)
                    }
                    .padding(.top, 12).padding(.bottom, 4)
                    heading("Where \(person.name) came up").padding(.top, 16)
                    ForEach(Array(passages.enumerated()), id: \.offset) { index, passage in
                        PassageRow(model: model, book: book, meta: chAt(passage.at, joiner: " · "), text: passage.text, range: passage.range, done: done)
                        if index < passages.count - 1 { Divider() }
                    }
                    if !member.often.isEmpty {
                        heading("Often with").padding(.top, 14)
                        ForEach(Array(member.often.enumerated()), id: \.offset) { index, other in
                            Button {
                                if let found = load.members.first(where: { $0.person.id == other.id }), let key = lead(found.person) { trail.append(key) }
                            } label: {
                                HStack(spacing: 12) {
                                    Avatar(name: other.name)
                                    Text(other.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                    Spacer(minLength: 6)
                                    Text(other.scenes == 1 ? "1 scene" : "\(other.scenes) scenes").font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
                                }
                                .padding(.vertical, 9).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            if index < member.often.count - 1 { Divider() }
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 30)
            }
        }
    }

    // MARK: Pieces

    private func header(_ title: String, _ sub: String, lines: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if trail.isEmpty || (start != nil && trail.count == 1) { back() } else { trail.removeLast() }
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).background(Theme.field, in: .circle)
            }
            .buttonStyle(.plain).accessibilityLabel("Back").padding(.top, 4).padding(.bottom, 8)
            Text(title).font(.system(size: 25, weight: .bold)).tracking(-0.4).lineLimit(2)
            Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().lineLimit(lines).padding(.top, 2).padding(.bottom, 6)
        }
        .padding(.horizontal, 22).padding(.top, 22)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).padding(.bottom, 4)
    }

    private func act(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14.5, weight: .semibold)).padding(.horizontal, 14).frame(height: 36).background(Theme.field, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private func times(_ n: Int) -> String { n == 1 ? "1 time" : "\(n) times" }

    /// "Ch 2".
    private func ch(_ t: Double) -> String { "Ch \(chapterIndex(at: t, in: book.chapters) + 1)" }

    /// "Ch 2, 4:10", or with another joiner.
    private func chAt(_ t: Double, joiner: String = ", ") -> String {
        let i = chapterIndex(at: t, in: book.chapters)
        let start = book.chapters.isEmpty ? 0 : book.chapters[i].start
        return "Ch \(i + 1)\(joiner)\(Words.clock(t - start))"
    }

    /// "Low Water 31:40": the chapter of the place and how far into it.
    private func placeWords(_ place: Double) -> String {
        guard !book.chapters.isEmpty else { return Words.clock(place) }
        let chapter = book.chapters[chapterIndex(at: place, in: book.chapters)]
        return "\(chapter.title) \(Words.clock(place - chapter.start))"
    }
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
private struct PassageRow: View {
    let model: Model
    let book: Book
    let meta: String
    let text: String
    let range: ClosedRange<Double>
    let done: () -> Void

    var body: some View {
        let previously = model.previously
        let on = previously.book == book.id && previously.range == range && (previously.playing || previously.preparing)
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(meta).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
                Text("\u{201C}\(text)\u{201D}").font(.system(size: 15, design: .serif)).lineSpacing(2).lineLimit(4)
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
                    previously.play(model, book, range)
                }
            }
            PlayButton(on: on) { on ? previously.stop() : previously.play(model, book, range) }.padding(.top, 6)
        }
        .padding(.vertical, 9)
    }
}

private struct PlayButton: View {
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

/// The dark pill at the foot of the Split and Merge sheets.
private func pill(_ title: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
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
                            PlayButton(on: playing, size: 30) { playing ? previously.stop() : previously.play(model, book, range) }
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
                pill("Split off \(n) \(n == 1 ? "spelling" : "spellings")", enabled: n > 0 && n < spellings.count && !name.trimmingCharacters(in: .whitespaces).isEmpty) {
                    // A name made up here is not kept: the person is named from their heard spellings as they come.
                    split(spellings.map(\.spelling).filter(ticked.contains), typed ? name : nil)
                }
                .padding(.top, 16)
                Text("Kept with this book. Merge them again to undo.").font(.system(size: 12.5)).foregroundStyle(.secondary)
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
                Text("Merge \(name) with\u{2026}").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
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
                pill(into.map { "Merge into \($0.person.name)" } ?? "Merge into\u{2026}", enabled: into != nil) {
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
