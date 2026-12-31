import GleemanKit
import SwiftUI

/// Sends a book's map by hand: what was seen so far, and what else the listener says.
struct SendMapSheet: View {
    let model: Model
    let book: Book
    let load: CastLoad
    @State private var ready: MapToSend?
    @State private var file: URL?
    @State private var failed = false
    @State private var names = true
    @State private var notes = false

    private struct Choice: Equatable { var ready: Bool, names: Bool, notes: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            sheetTop("Send this map", "\(book.title) \u{00B7} up to \(castPlaceWords(load.place, in: book))")
            VStack(spacing: 0) {
                words("What you have seen so far", seen).padding(.vertical, 12)
                Divider()
                choice("Your names and links", ready?.counts.namesWords, $names)
                Divider()
                choice("Your notes and ideas", ready?.counts(names: names).notesWords, $notes)
            }
            .padding(.horizontal, 15).background(Theme.card, in: .rect(cornerRadius: 16)).padding(.top, 14)
            Text(failed ? "The map could not be made. Check there is room on the iPhone, then try again."
                 : "It opens in Gleeman with the same recording of the book, and only as far as they have listened.")
                .font(.system(size: 13.5)).foregroundStyle(.secondary).lineSpacing(2).padding(.top, 14)
            if let file {
                ShareLink(item: file) { sheetPill("Send\u{2026}") }.buttonStyle(.plain).padding(.top, 16)
            } else {
                sheetPill("Send\u{2026}").opacity(0.4).padding(.top, 16).accessibilityHidden(true)
            }
        }
        .sheetFits()
        .task { await prepare() }
        .task(id: Choice(ready: ready != nil, names: names, notes: notes)) { await make() }
    }

    private var seen: String {
        // What is only there because they kept it goes with their names.
        let home = ready.map { r in !(names && r.counts.namesWords != nil) } ?? false
        let seen = load.members.filter { m in m.person.kind != .idea && !(home && ready?.isTyped(m.person) == true) }, end = "Nothing from further on goes with it."
        guard let words = mapWords(seen.map(\.person.kind)) else { return "Nobody and no places yet. \(end)" }
        return "\(words)\(seen.contains { $0.linked.contains { $0.what != .idea } } ? ", with how they are linked" : ""). \(end)"
    }

    private func words(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(sub).font(.system(size: 13.5)).foregroundStyle(.secondary).lineSpacing(1.5).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choice(_ title: String, _ count: String?, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: count == nil ? .constant(false) : on) { words(title, count ?? (ready == nil ? " " : "None yet")) }
            .tint(Color.primary.opacity(0.85)).disabled(count == nil).padding(.vertical, 11)
    }

    private func prepare() async {
        let door = MapDoor(model.books.first { $0.id == book.id } ?? book, in: model.library), load = load
        await CastLoad.settled(book.id)
        await WordsFromAudio.shared.flush(model, book.id)
        ready = await Task.detached {
            door.going(listened: load.listened, place: load.place, words: HeardWords.recent(door.folder.appending(path: HeardWords.fileName))?.words,
                       people: load.state == .shown, edits: CastEdits.read(door.map))
        }.value
        failed = ready == nil
        await model.log.write("map to send", ["ready": String(ready != nil)])
    }

    /// Makes the file again for each choice, so what is sent is what the switches say.
    private func make() async {
        file = nil
        guard let ready else { return }
        let names = names, notes = notes
        let data = await Task.detached { try? ready.data(names: names, notes: notes) }.value
        guard !Task.isCancelled else { return }
        file = data.flatMap { model.write($0, as: MapDoor.fileName(for: book.title)) }
        failed = file == nil
        if failed { await model.log.write("map to send failed", ["made": String(data != nil)]) }
    }
}

/// A map someone sent, opened: for a book that is here, or for a recording that is not.
enum OpenedMap: Identifiable {
    case here(Book, SentMap), none(SentMap)
    var id: UUID { switch self { case .here(_, let map), .none(let map): map.id } }
}

struct OpenedMapSheet: View {
    let model: Model
    let opened: OpenedMap
    @Environment(\.dismiss) private var dismiss
    @State private var using = false
    /// Book maps were off when it opened. Kept, so the words do not change under the press.
    @State private var off = !Settings.bookMaps

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch opened {
            case .here(let book, let map):
                sheetTop("A map for this book", "Someone sent you a map of \(book.title)")
                VStack(alignment: .leading, spacing: 0) {
                    line("It opens as you listen", "People, places and links show once you reach them. It does not say who is still to come.")
                    Divider()
                    line("What is yours stays", "Your own names, notes and links come before theirs.")
                }
                .padding(.horizontal, 15).background(Theme.card, in: .rect(cornerRadius: 16)).padding(.top, 14)
                if MapDoor(book, in: model.library).hasSent {
                    Text("It takes the place of the map you were sent before.").font(.system(size: 13.5)).foregroundStyle(.secondary).padding(.top, 14)
                }
                if off {
                    Text("Book maps are off. Using this one turns them on for every book.").font(.system(size: 13.5)).foregroundStyle(.secondary).padding(.top, 14)
                }
                Button {
                    using = true
                    model.setBookMaps(true)
                    Task { await model.use(map, for: book); dismiss() }
                } label: { sheetPill(off ? "Turn on and use this map" : "Use this map") }
                    .buttonStyle(.plain).disabled(using).padding(.top, 16)
                Button { dismiss() } label: {
                    Text("Not now").font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 46).contentShape(.rect)
                }
                .buttonStyle(.plain)
            case .none(let map):
                sheetTop("This map is for a book you do not have", about(map))
                Text("A map belongs to one recording. Add that one to Gleeman, then open the map again.").font(.system(size: 15)).lineSpacing(2)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.field, in: .rect(cornerRadius: 16)).padding(.top, 14)
                Button { dismiss() } label: { sheetPill("OK") }.buttonStyle(.plain).padding(.top, 16)
            }
        }
        .sheetFits()
    }

    /// "The Salt Ledger by M. R. Halloran, 11 h 20 min".
    private func about(_ map: SentMap) -> String {
        let name = map.title.isEmpty ? "A book with no title" : map.title
        return "\(name)\(map.author.isEmpty ? "" : " by \(map.author)")\(map.seconds.map { ", \(Words.length($0))" } ?? "")"
    }

    private func line(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(sub).font(.system(size: 13.5)).foregroundStyle(.secondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
    }
}

private func sheetTop(_ title: String, _ sub: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.system(size: 22, weight: .bold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
        Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
    }
    .fixedSize(horizontal: false, vertical: true).padding(.top, 28)
}

private func sheetPill(_ title: String) -> some View {
    Text(title).font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 50).background(Theme.ink, in: .capsule).foregroundStyle(Theme.ground).contentShape(.capsule)
}

/// A sheet only as tall as what it says.
private struct SheetFits: ViewModifier {
    @State private var height: CGFloat = 420

    func body(content: Content) -> some View {
        ScrollView {
            content.padding(.horizontal, 22).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.ground)
        .presentationDetents([.height(height)]).presentationDragIndicator(.visible)
    }
}

private extension View {
    func sheetFits() -> some View { modifier(SheetFits()) }
}
