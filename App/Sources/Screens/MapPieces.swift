import GleemanKit
import SwiftUI

extension MapKind {
    /// The order a link is read in: a person first, an idea last.
    var rank: Int { self == .person ? 0 : self == .idea ? 2 : 1 }

    var icon: String {
        switch self {
        case .person: "person.fill.badge.plus"
        case .place: "mappin.circle.fill"
        case .thing: "shippingbox"
        case .idea: "lightbulb.fill"
        }
    }

    var title: String {
        switch self { case .person: "Person"; case .place: "Place"; case .thing: "Thing"; case .idea: "Idea" }
    }

    var many: String {
        switch self { case .person: "People"; case .place: "Places"; case .thing: "Things"; case .idea: "Ideas" }
    }
}

/// The outline of each kind: people round, places square, things on their corner, ideas with one sharp corner.
struct KindShape: Shape {
    let kind: MapKind

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        switch kind {
        case .person: return Path(ellipseIn: rect)
        case .place: return Path(roundedRect: rect, cornerRadius: side * 0.26, style: .continuous)
        case .thing:
            let small = side * 0.76, box = CGRect(x: rect.midX - small / 2, y: rect.midY - small / 2, width: small, height: small)
            return Path(roundedRect: box, cornerRadius: side * 0.16, style: .continuous)
                .applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: .pi / 4).translatedBy(x: -rect.midX, y: -rect.midY))
        case .idea: return IdeaShape(radius: side * 0.28).path(in: rect)
        }
    }
}

/// Rounded, with a sharp corner at the lower left.
struct IdeaShape: Shape {
    var radius: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: min(3, radius), bottomTrailingRadius: radius, topTrailingRadius: radius, style: .continuous).path(in: rect)
    }
}

/// The sign of someone or something in a list: initials for a person, and the kind's own shape and sign for the rest.
struct KindMark: View {
    let name: String
    let kind: MapKind

    var body: some View {
        if kind == .person {
            Avatar(name: name)
        } else {
            Image(systemName: kind == .place ? "mappin" : kind.icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(kind == .idea ? Theme.ground : .secondary).frame(width: 38, height: 38)
                .background(kind == .idea ? Theme.ink : Theme.field, in: KindShape(kind: kind))
                .accessibilityLabel(kind.title)
        }
    }
}

/// An idea's name, dark, as it is under a mark and where ideas are picked.
struct IdeaChip: View {
    let name: String
    var on = true
    var small = false

    var body: some View {
        Text(name).font(.system(size: small ? 13.5 : 15, weight: .semibold)).lineLimit(1).frame(maxWidth: 260).fixedSize()
            .padding(.horizontal, small ? 11 : 14).frame(height: small ? 30 : 38)
            .foregroundStyle(on ? Theme.ground : Color.primary).background(on ? Theme.ink : Theme.field, in: IdeaShape(radius: 12))
            .contentShape(.rect)
    }
}

/// All, then the kinds there are.
struct KindFilter: View {
    let kinds: [MapKind]
    @Binding var chosen: MapKind?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                chip("All", nil)
                ForEach(kinds, id: \.self) { chip($0.many, $0) }
            }
            .padding(.horizontal, 22)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, _ kind: MapKind?) -> some View {
        let on = chosen == kind
        return Button { chosen = kind } label: {
            Text(title).font(.system(size: 14.5, weight: .semibold)).padding(.horizontal, 14).frame(height: 34)
                .background(on ? Theme.ink : Theme.field, in: .capsule).foregroundStyle(on ? Theme.ground : Color.primary).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The map's sign with a plus: keep something for the book map.
struct KeepSign: View {
    var body: some View {
        Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 21, weight: .semibold))
            .overlay(alignment: .bottomTrailing) { Image(systemName: "plus").font(.system(size: 11, weight: .heavy)).offset(x: 7, y: 5) }
            .offset(x: -2, y: -1)
    }
}

extension Person {
    /// The name inside a sentence: "the harbour".
    var inline: String { kind != .person && name.hasPrefix("The ") ? "the " + name.dropFirst(4) : name }
}

/// "5 moments", "31 times".
/// "“The stranger” until Chapter 7 · 41 times", for someone the book has since named.
func earlierWords(_ entry: CastEntry, in book: Book) -> String? {
    guard let earlier = entry.earlier else { return nil }
    let until = book.chapters.count > 1 ? book.chapters[chapterIndex(at: earlier.until, in: book.chapters)].title : Words.clock(earlier.until)
    return "\u{201C}\(earlier.name)\u{201D} until \(until) · \(countWords(entry))"
}

func countWords(_ entry: CastEntry) -> String {
    let n = entry.count
    return entry.person.kind == .idea ? (n == 1 ? "1 moment" : "\(n) moments") : (n == 1 ? "1 time" : "\(n) times")
}
