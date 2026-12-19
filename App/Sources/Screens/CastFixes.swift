import GleemanKit
import SwiftUI

/// Fix…: one place for every correction, and the list that undoes them.
struct FixSheet: View {
    enum Act { case rename, merge, split, link, hide, undo(CastFix) }
    let member: CastEntry
    let load: CastLoad
    let folder: URL
    /// No one else in Cast to join or link to.
    let alone: Bool
    let act: (Act) -> Void
    @State private var fixes: [CastFixLine] = []

    var body: some View {
        let name = member.person.name
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Fix \(name)").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                Text("Kept with this book. Every fix can be undone.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 6)
                row("Wrong name", "Type the right one") { act(.rename) }
                row("The same as someone else", "Join \(name) with another person in Cast", enabled: !alone) { act(.merge) }
                row("Two people in one", member.spellings.count < 2 ? "Only one spelling was heard. Hold a line to move it" : "Pick the spellings that are someone else",
                    enabled: member.spellings.count >= 2) { act(.split) }
                row("Link to someone", "Family, friend, works for, or your own words", enabled: !alone) { act(.link) }
                row("Not a person", "Takes \(name) out of Cast and the map", red: true) { act(.hide) }
                if !fixes.isEmpty {
                    castHeading("Your fixes").padding(.top, 20)
                    ForEach(fixes) { line in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(line.text).font(.system(size: 15.5, weight: .semibold)).lineLimit(2)
                                if let when = line.when { Text(day(when)).font(.system(size: 12.5)).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 8)
                            smallPill("Undo") { act(.undo(line.fix)) }
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .background(Theme.ground)
        .presentationDetents([.fraction(0.72), .large])
        .task(id: load.edits) { fixes = await load.fixes(of: member.person, folder: folder) }
    }

    private func day(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "Today" : Calendar.current.isDateInYesterday(d) ? "Yesterday" : d.formatted(.dateTime.day().month(.wide))
    }

    private func row(_ title: String, _ sub: String, enabled: Bool = true, red: Bool = false, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(red ? Color.red : Color.primary)
                    Text(sub).font(.system(size: 13.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
            Divider()
        }
    }
}

/// The listener's own line about someone.
struct NoteSheet: View {
    let name: String
    @State var note: String
    let save: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("About \(name)").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
            TextField("Who they are, in your words", text: $note, axis: .vertical).font(.system(size: 16)).lineLimit(3...8).focused($focused)
                .padding(14).background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair)).padding(.top, 12)
            pill("Save", enabled: true) { save(note) }.padding(.top, 14)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.ground)
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }
}

/// Picks someone in Cast, or, where `typed`, a new name.
struct PersonPicker: View {
    let title: String
    let sub: String
    let people: [CastEntry]
    let typed: Bool
    let pick: (CastEntry?, String?) -> Void
    @State private var name = ""

    var body: some View {
        let said = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = said.isEmpty ? people : people.filter { $0.person.name.localizedCaseInsensitiveContains(said) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2)
                TextField(typed ? "Find, or type a new name" : "Find", text: $name).font(.system(size: 16)).autocorrectionDisabled().textInputAutocapitalization(.words)
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair)).padding(.vertical, 12)
                if typed, !said.isEmpty, !people.contains(where: { $0.person.name.caseInsensitiveCompare(said) == .orderedSame }) {
                    pill("Someone new: \(said)", enabled: true) { pick(nil, said) }.padding(.bottom, 10)
                }
                ForEach(shown, id: \.person.id) { member in
                    Button { pick(member, nil) } label: {
                        HStack(spacing: 12) {
                            Avatar(name: member.person.name)
                            Text(member.person.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(member.count == 1 ? "1 time" : "\(member.count) times").font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.vertical, 8).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.ground)
    }
}

/// Names a link: what one person is to another. Gleeman only knows who is together; this part is the listener's.
struct LinkSheet: View {
    let model: Model
    let book: Book
    let a: CastEntry
    let b: CastEntry
    /// The kind picked, or their own words; neither takes the link away.
    let save: (CastTieKind?, String) -> Void
    @State private var kind: CastTieKind?
    @State private var word = ""

    var body: some View {
        let x = a.person.name, y = b.person.name, link = a.linked.first { $0.id == b.person.id }
        // The other side of a link named from the other page shows too, so it can be seen and kept.
        let offered = CastTieKind.offered + (link?.kind.map { CastTieKind.offered.contains($0) ? [] : [$0] } ?? [])
        let own = word.trimmingCharacters(in: .whitespacesAndNewlines), n = link?.scenes ?? 0
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(x) and \(y)").font(.system(size: 22, weight: .bold)).tracking(-0.4).padding(.top, 26)
                Text("\(n > 0 ? "Together in \(scenes(n)). " : "")What is \(x) to \(y)?").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 12)
                Flow(line: 8, gap: 8) {
                    ForEach(offered, id: \.self) { k in
                        Button { kind = kind == k ? nil : k; word = "" } label: {
                            Text(k.title).font(.system(size: 15, weight: .semibold)).padding(.horizontal, 15).frame(height: 38)
                                .background(kind == k ? Color.primary : Theme.field, in: .capsule).foregroundStyle(kind == k ? Theme.ground : Color.primary)
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(kind == k ? .isSelected : [])
                    }
                }
                TextField("Or in your own words", text: $word).font(.system(size: 16)).textInputAutocapitalization(.never)
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hair)).padding(.top, 12)
                    .onChange(of: word) { if !word.isEmpty { kind = nil } }
                if let together = link?.together {
                    PassageRow(model: model, book: book, meta: "First together · \(castPlace(together.at, in: book, joiner: " · "))", passage: together, done: {}).padding(.top, 8)
                }
                pill("Save link", enabled: kind != nil || !own.isEmpty) { save(kind, own) }.padding(.top, 12)
                if link?.label != nil {
                    Button { save(nil, "") } label: {
                        Text("Remove link").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain).foregroundStyle(.red).padding(.top, 4)
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.ground)
        .presentationDetents([.fraction(0.62), .large])
        .onAppear {
            kind = link?.kind
            if link?.kind == nil { word = link?.label ?? "" }
        }
    }
}
