import GleemanKit
import SwiftUI

/// Who was that?: the place is kept at the press and the book plays on. The names just heard, one tap each, or a name typed in.
struct WhoSheet: View {
    let model: Model
    let book: Book
    /// The place at the press.
    let place: Double
    let playing: Bool
    /// Keeps this spelling, for this place.
    let keep: (String, Double) -> Void

    @State private var heard: [JustHeard]?
    @State private var members: [CastEntry] = []
    @State private var typing = false
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Who was that?").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                HStack(spacing: 8) {
                    Image(systemName: "bookmark.fill").font(.system(size: 12))
                    Text("Place kept: \(castPlaceWords(place, in: book)).\(playing ? " The book plays on." : "")").monospacedDigit().lineLimit(2)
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
        .presentationDetents([.fraction(0.6), .large])
        .task { await look() }
    }

    // MARK: The names just heard

    @ViewBuilder private var offered: some View {
        if let heard {
            if !heard.isEmpty {
                castHeading("Just heard").padding(.top, 4)
                ForEach(heard.prefix(4)) { item in
                    Button { choose(item.spelling) } label: {
                        HStack(spacing: 12) {
                            Avatar(name: item.name)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 7) {
                                    Text(item.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                    if !item.known {
                                        Text("not in Cast yet").font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 2)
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
            castHeading(heard.isEmpty ? "Their name" : "Someone else").padding(.top, heard.isEmpty ? 4 : 16)
            Button { typing = true; focused = true } label: {
                Text("Type a name").font(.system(size: 16)).foregroundStyle(.secondary).padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair)).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if heard.isEmpty {
                Text("No names found in the last half minute.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 10)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
        }
    }

    /// The sentence from a word before the name, so the name shows on one line.
    private func snippet(_ item: JustHeard) -> String {
        guard let found = item.text.range(of: item.spelling) else { return item.text }
        let before = item.text[..<found.lowerBound].split(separator: " ")
        guard before.count > 2 else { return item.text }
        return "\u{2026}" + before.suffix(1).joined() + " " + item.text[found.lowerBound...]
    }

    // MARK: Typing one

    private var typed: some View {
        let said = name.trimmingCharacters(in: .whitespacesAndNewlines), found = said.isEmpty ? [] : matches(said)
        let exact = found.contains { $0.person.name.caseInsensitiveCompare(said) == .orderedSame }
        return VStack(alignment: .leading, spacing: 0) {
            TextField("Type a name", text: $name).font(.system(size: 16)).autocorrectionDisabled().textInputAutocapitalization(.words).focused($focused)
                .submitLabel(.done).onSubmit { if !said.isEmpty { exact ? pick(found[0]) : choose(said) } }
                .padding(.horizontal, 14).frame(height: 46)
                .background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary))
            if !found.isEmpty {
                castHeading("In Cast").padding(.top, 16)
                ForEach(found.prefix(4), id: \.person.id) { member in
                    Button { pick(member) } label: {
                        HStack(spacing: 12) {
                            Avatar(name: member.person.name)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(member.person.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                                Text(member.count == 1 ? "1 time" : "\(member.count) times").font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            if !exact {
                pill(said.isEmpty ? "Add to Cast" : "Add \u{201C}\(said)\u{201D} to Cast", enabled: !said.isEmpty) { choose(said) }.padding(.top, 14)
            }
        }
    }

    /// The people with a name, or a spelling of one, that starts this way; the exact name first.
    private func matches(_ said: String) -> [CastEntry] {
        func starts(_ s: String) -> Bool {
            s.lowercased().hasPrefix(said.lowercased()) || s.split(separator: " ").contains { $0.lowercased().hasPrefix(said.lowercased()) }
        }
        let found = members.filter { m in starts(m.person.name) || m.spellings.contains { starts($0.spelling) } }
        return found.filter { $0.person.name.caseInsensitiveCompare(said) == .orderedSame } + found.filter { $0.person.name.caseInsensitiveCompare(said) != .orderedSame }
    }

    private func pick(_ member: CastEntry) {
        let p = member.person
        if let s = member.spellings.first?.spelling ?? p.spellings.max(by: { $0.value < $1.value })?.key { choose(s) }
    }

    /// Kept a moment before the press, so it counts as heard even when the book is paused there.
    private func choose(_ spelling: String) { keep(spelling, max(0, place - 0.5)) }

    /// Reads the story and the words, and finds the names, off the main actor.
    private func look() async {
        let records = await Comeback.records(model, book), folder = model.library.folder(for: book.id), place = place
        let load = await CastLoad.load(folder: folder, listened: records.listened, place: max(place, records.place), showCast: true, passages: false)
        let memory = WordsFromAudio.shared.held(book.id)
        let found = await Task.detached { () -> [JustHeard] in
            guard let words = memory?.words ?? HeardWords.read(folder.appending(path: HeardWords.fileName))?.words else { return [] }
            let people = load.story.applying(load.edits, words: words).people
            return justHeard(words, people: people, shown: Dictionary(load.members.map { ($0.person.id, $0.person.name) }, uniquingKeysWith: { a, _ in a }),
                             listened: records.listened, place: place)
        }.value
        members = load.members
        heard = found
        await model.log.write("names just heard", ["found": String(found.count), "new": String(found.filter { !$0.known }.count)])
    }
}
