import GleemanKit
import SwiftUI

/// What the listener keeps for the book map.
enum MapKeep {
    /// A name, by its spelling; what it is, where they said, and what the Mac's map says it is.
    case name(String, MapKind?, common: Bool = false, made: MapKind? = nil)
    /// The name of an idea, new or not.
    case idea(String)
    /// A mark is no longer under this idea.
    case out(UUID)

    /// Makes it in the edits, for this place or this mark.
    func make(in edits: inout CastEdits, at place: Double, mark: UUID?) {
        switch self {
        // A moment before the press, so it counts as heard even when the book is paused there.
        case .name(let s, let kind, let common, let made): edits.keep(s, at: max(0, place - 0.5), as: kind, common: common, made: made)
        case .idea(let name): edits.keepIdea(name, at: mark == nil ? max(0, place - 0.5) : place, mark: mark)
        case .out(let idea): if let mark { edits.drop(mark: mark, from: idea) }
        }
    }
}

/// What was that?: the place is kept at the press and the book plays on. The names just heard and the listener's ideas, one tap
/// each, or a name or an idea typed in. For a mark, the ideas it is under, as many as they like.
struct KeepSheet: View {
    let model: Model
    let book: Book
    /// The place at the press, or the mark's.
    let place: Double
    let playing: Bool
    var mark: Mark?
    let keep: (MapKeep) -> Void

    @State private var heard: [JustHeard]?
    @State private var members: [CastEntry] = []
    /// The ideas the mark is under now, by name.
    @State private var under: Set<String> = []
    @State private var words: [TimedWord] = []
    @State private var typing = false
    @State private var name = ""
    /// What the listener says it is, and before that what it most likely is.
    @State private var picked: MapKind?
    @State private var guess = MapKind.idea
    /// The words the guess is for.
    @State private var guessed = ""
    @State private var saving = false
    @State private var detent = PresentationDetent.fraction(0.62)
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(mark == nil ? "What was that?" : "Add to the book map").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    Image(systemName: "bookmark.fill").font(.system(size: 12))
                    Text(banner).monospacedDigit().lineLimit(2)
                }
                .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.keptInk)
                .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.keptGround, in: .rect(cornerRadius: 12)).padding(.vertical, 10)
                if typing { typed } else { offered }
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.ground)
        .presentationDetents([.fraction(0.62), .large], selection: $detent)
        .task { await look() }
    }

    private var banner: String {
        if let mark { return mark.text.isEmpty ? "Mark: \(castPlaceWords(place, in: book))" : "\u{201C}\(mark.text)\u{201D}" }
        return castPlaceWords(place, in: book) + (playing ? ". The book plays on." : "")
    }

    // MARK: One tap

    private var ideas: [CastEntry] { members.filter { $0.person.kind == .idea } }

    @ViewBuilder private var offered: some View {
        if let heard {
            if !heard.isEmpty {
                castHeading(mark == nil ? "Just heard" : "In this mark").padding(.top, 4)
                ForEach(heard.prefix(4)) { item in
                    Button { done(.name(item.spelling, nil)) } label: {
                        HStack(spacing: 12) {
                            KindMark(name: item.name, kind: item.kind)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 7) {
                                    Text(item.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                    if !item.known {
                                        Text("new").font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Theme.field, in: .rect(cornerRadius: 6)).fixedSize()
                                    }
                                }
                                Text("\u{201C}\(snippet(item))\u{201D}").font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            if !ideas.isEmpty {
                castHeading("Your ideas").padding(.top, heard.isEmpty ? 4 : 16)
                Flow(line: 8, gap: 8) {
                    // A mark's own come first: they are what is looked for.
                    ForEach(ideas.filter { under.contains($0.person.name) } + ideas.filter { !under.contains($0.person.name) }.prefix(14), id: \.person.id) { idea in
                        let name = idea.person.name, on = mark == nil || under.contains(name)
                        Button { toggle(name) } label: { IdeaChip(name: name, on: on) }
                            .buttonStyle(.plain).accessibilityAddTraits(mark != nil && on ? .isSelected : [])
                    }
                }
                .padding(.top, 4)
            }
            let first = heard.isEmpty && ideas.isEmpty
            castHeading(first ? "A name or an idea" : "Something else").padding(.top, first ? 4 : 16)
            Button { typing = true; detent = .large; focused = true } label: {
                Text("Type a name or an idea").font(.system(size: 16)).foregroundStyle(.secondary).padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair)).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if mark != nil { pill("Done", enabled: true) { dismiss() }.padding(.top, 14) }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
        }
    }

    /// The sentence from a word before the name, so the name shows on one line.
    private func snippet(_ item: JustHeard) -> String {
        // "Mrs Quill" is "Mrs. Quill" in the text.
        guard let found = [item.spelling, writtenName(item.spelling)].lazy.compactMap({ item.text.range(of: $0, options: item.kind == .person ? [] : .caseInsensitive) }).first else { return item.text }
        let before = item.text[..<found.lowerBound].split(separator: " ")
        guard before.count > 2 else { return item.text }
        return "\u{2026}" + before.suffix(item.kind == .person ? 1 : 3).joined(separator: " ") + " " + item.text[found.lowerBound...]
    }

    // MARK: Typing one

    private var typed: some View {
        let said = name.trimmingCharacters(in: .whitespacesAndNewlines), found = said.isEmpty ? [] : matches(said)
        let exact = found.first { $0.person.name.caseInsensitiveCompare(said) == .orderedSame }, kind = picked ?? guess
        return VStack(alignment: .leading, spacing: 0) {
            TextField("Type a name or an idea", text: $name).font(.system(size: 16)).autocorrectionDisabled().textInputAutocapitalization(.sentences).focused($focused)
                .submitLabel(.done).onSubmit { submit(said) }
                .padding(.horizontal, 14).frame(height: 46)
                .background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary))
            if !found.isEmpty {
                castHeading("In the book map").padding(.top, 14)
                ForEach(found.prefix(3), id: \.person.id) { member in
                    Button { pick(member) } label: {
                        HStack(spacing: 12) {
                            KindMark(name: member.person.name, kind: member.person.kind)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(member.person.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                Text(countWords(member)).font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            // The same word can be a person and an idea, so a name that is there already can still be something else.
            castHeading("What is it?").padding(.top, 14)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { choice(.person, kind); choice(.place, kind) }
                GridRow { choice(.thing, kind); choice(.idea, kind) }
            }
            Text(hint(kind)).font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 8)
            pill(said.isEmpty ? "Keep" : "Keep \u{201C}\(said)\u{201D}", enabled: !said.isEmpty && !saving) { submit(said) }.padding(.top, 12)
        }
        .task(id: said) {
            guard !said.isEmpty, picked == nil else { return }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let made = await likely(said)
            if !Task.isCancelled, picked == nil { guess = made; guessed = said }
        }
    }

    private func exact(_ said: String) -> [CastEntry] { matches(said).filter { $0.person.name.caseInsensitiveCompare(said) == .orderedSame } }

    /// What this most likely is: what it is already, or a guess from the words.
    private func likely(_ said: String) async -> MapKind {
        if let there = exact(said).first { return there.person.kind }
        let words = words
        return await Task.detached { guessKind(said, words: words) }.value
    }

    /// Keeps what was typed. Pressed before the guess had caught up with the typing, it waits for it.
    private func submit(_ said: String) {
        guard !said.isEmpty, !saving else { return }
        saving = true
        Task {
            let kind: MapKind = if let picked { picked } else if guessed == said { guess } else { await likely(said) }
            let words = words, common = kind == .idea || kind == .person ? false : await Task.detached { isCommonWord(said, in: words) }.value
            saving = false
            // One of this name and kind is there already.
            if let there = exact(said).first(where: { $0.person.kind == kind }) { pick(there) } else { new(said, kind, common: common) }
        }
    }

    private func choice(_ kind: MapKind, _ now: MapKind) -> some View {
        let on = kind == now
        return Button { picked = kind } label: {
            HStack(spacing: 10) {
                Image(systemName: kind == .place ? "mappin" : kind.icon).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(kind == .idea ? Theme.ground : Color.primary.opacity(0.75)).frame(width: 30, height: 30)
                    .background(kind == .idea ? Theme.ink : Theme.field, in: KindShape(kind: kind))
                Text(kind.title).font(.system(size: 15.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(height: 50).frame(maxWidth: .infinity)
            .background(on ? Theme.card : Theme.field, in: .rect(cornerRadius: 14))
            .overlay { if on { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.ink, lineWidth: 2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func hint(_ kind: MapKind) -> String {
        switch kind {
        case .person, .place, .thing: "Gleeman finds every time it was said so far."
        case .idea: "An idea holds the moments you give it."
        }
    }

    /// The ones with a name, or a spelling of one, that starts this way; the exact name first.
    private func matches(_ said: String) -> [CastEntry] {
        func starts(_ s: String) -> Bool {
            s.lowercased().hasPrefix(said.lowercased()) || s.split(separator: " ").contains { $0.lowercased().hasPrefix(said.lowercased()) }
        }
        let found = members.filter { m in starts(m.person.name) || m.spellings.contains { starts($0.spelling) } }
        return found.filter { $0.person.name.caseInsensitiveCompare(said) == .orderedSame } + found.filter { $0.person.name.caseInsensitiveCompare(said) != .orderedSame }
    }

    private func pick(_ member: CastEntry) {
        let p = member.person
        if p.kind == .idea { return new(p.name, .idea) }
        if let s = member.spellings.first?.spelling ?? p.spellings.max(by: { $0.value < $1.value })?.key { done(.name(s, nil)) }
    }

    private func new(_ said: String, _ kind: MapKind, common: Bool = false) {
        guard mark != nil, kind == .idea else { return done(kind == .idea ? .idea(said) : .name(said, kind, common: common, made: members.first { $0.person.spellings[said] != nil }?.person.madeKind)) }
        // Back to the mark's ideas, with this one among them.
        keep(.idea(said))
        Task {
            await CastLoad.settled(book.id)
            await look()
            name = ""
            picked = nil
            guessed = ""
            typing = false
        }
    }

    private func toggle(_ name: String) {
        guard mark != nil else { return done(.idea(name)) }
        if under.remove(name) != nil {
            if let idea = ideas.first(where: { $0.person.name == name })?.ideaID { keep(.out(idea)) }
        } else {
            under.insert(name)
            keep(.idea(name))
        }
    }

    private func done(_ kept: MapKeep) {
        keep(kept)
        dismiss()
    }

    /// Reads the story and the words, and finds the names, off the main actor.
    private func look() async {
        let records = await Comeback.records(model, book), folder = model.library.home(for: book.id), place = place, mark = mark
        let marks = (try? await model.marks.marks(for: book.id)) ?? []
        // A mark may be from further on than the place, when listening again: its ideas are still its own.
        let load = await CastLoad.load(MapDoor(book, in: model.library), listened: records.listened, place: max(place + 0.01, records.place), reached: records.place, marks: marks, showCast: true, passages: false)
        let memory = WordsFromAudio.shared.held(book.id), reach = mark.map { $0.end - $0.start + 0.5 } ?? 30, at = mark.map { $0.end + 0.01 } ?? place
        let found = await Task.detached { () -> (heard: [JustHeard], words: [TimedWord]) in
            guard let words = memory?.words ?? HeardWords.recent(folder.appending(path: HeardWords.fileName))?.words else { return ([], []) }
            let people = load.story.applying(load.edits, words: words, memo: load.uses).people
            return (justHeard(words, people: people, shown: Dictionary(load.members.map { ($0.person.id, $0.person.name) }, uniquingKeysWith: { a, _ in a }),
                              listened: records.listened, place: at, within: reach), words.filter { $0.start < place })
        }.value
        members = load.members
        if let mark { under = Set(load.edits.ideas.filter { $0.moments.contains { $0.mark == mark.id } }.map(\.name)) }
        words = found.words
        heard = found.heard
        await model.log.write("names just heard", ["found": String(found.heard.count), "new": String(found.heard.filter { !$0.known }.count)])
    }
}

extension CastEntry {
    /// An idea's own id.
    var ideaID: UUID? { person.kind == .idea ? person.spellings.keys.first.flatMap { UUID(uuidString: String($0.dropFirst(5))) } : nil }
}
