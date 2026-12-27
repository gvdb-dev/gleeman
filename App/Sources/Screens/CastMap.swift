import GleemanKit
import SwiftUI

/// The map: one in the middle and up to eight linked to it around, each in the shape of its kind. A thicker line is more together; a
/// dark line with words is a link the listener named, and the thin ones join those at the edge. A tap shows the two together, a second puts that one in the middle, and any can
/// be dragged: the lines follow and everything settles back.
struct CastMap: View {
    let model: Model
    let book: Book
    let member: CastEntry
    /// Everyone, for the links between those round the middle.
    let members: [CastEntry]
    let centre: (Int) -> Void
    let open: (Int) -> Void
    let link: (Int) -> Void

    @State private var picked: Int?
    /// The one kind shown round the middle, or all.
    @State private var filter: MapKind?
    /// Those round the middle in the order that puts linked ones side by side, and the links between them.
    @State private var ring: (ids: [Int], lines: [MapLine]) = ([], [])
    /// Who is being dragged, and how far from their place.
    @GestureState(resetTransaction: Transaction(animation: UIAccessibility.isReduceMotionEnabled ? nil : .spring(duration: 0.55, bounce: 0.35)))
    private var dragging: (id: Int, pull: CGSize)?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let kinds = MapKind.allCases.filter { k in member.linked.contains { $0.what == k } }, only = filter.flatMap { kinds.contains($0) ? $0 : nil }
        let around = Array(member.linked.filter { only == nil || $0.what == only }.prefix(8)), chosen = around.first { $0.id == picked } ?? around.first
        VStack(spacing: 0) {
            if kinds.count > 1 { KindFilter(kinds: kinds, chosen: $filter).padding(.top, 4) }
            GeometryReader { geo in
                let spots = places(around, in: geo.size), middle = moved(member.person.id, CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                let said = around.filter { $0.label != nil }
                let words = mapWordSpots(said.map { (middle, moved($0.id, spots[$0.id] ?? middle), WholeMap.width($0.label ?? "") + 16) }, clear: [CGRect(x: middle.x - 38, y: middle.y - 38, width: 76, height: 76)]
                    + around.map { let p = spots[$0.id] ?? middle; return CGRect(x: p.x - 29, y: p.y - 29, width: 58, height: 58) })
                ZStack {
                    ForEach(ring.lines, id: \.self) { line in
                        if let a = spots[line.a], let b = spots[line.b] {
                            LinkLine(from: moved(line.a, a), to: moved(line.b, b)).stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1.2 + min(1.6, line.strength / 4), lineCap: .round))
                        }
                    }
                    ForEach(around) { other in
                        let end = moved(other.id, spots[other.id] ?? middle)
                        LinkLine(from: middle, to: end)
                            .stroke(other.label == nil ? Color.primary.opacity(0.25) : Color.primary, style: StrokeStyle(lineWidth: 1.2 + min(5, CGFloat(other.scenes) / (other.moments == nil ? 3 : 1)), lineCap: .round))
                    }
                    ForEach(Array(zip(said, words)), id: \.0.id) { other, spot in
                        if let label = other.label {
                            Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1).padding(.horizontal, 8).frame(maxWidth: 130).frame(height: 22).fixedSize()
                                .background(Theme.ground, in: .capsule).overlay(Capsule().stroke(.primary))
                                .position(spot)
                                .allowsHitTesting(false)
                        }
                    }
                    ForEach(around) { other in
                        let spot = spots[other.id] ?? middle
                        node(other.name, other.what, size: 58, fill: chosen?.id == other.id ? Theme.mark : other.what == .idea ? .primary : Theme.node,
                             ink: chosen?.id == other.id ? Theme.markInk : other.what == .idea ? Theme.ground : .primary, above: spot.y < geo.size.height / 2 - 1)
                            .position(moved(other.id, spot))
                            .gesture(drag(other.id))
                            .onTapGesture { if chosen?.id == other.id { centre(other.id) } else { picked = other.id } }
                            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                            .accessibilityLabel([other.name, other.what == .person ? "" : other.what.title, other.phrase, other.moments == nil && !other.saysHowOften ? scenes(other.scenes) : ""].filter { !$0.isEmpty }.joined(separator: ". "))
                            .accessibilityAction(named: "Put in the middle") { centre(other.id) }
                    }
                    node(member.person.name, member.person.kind, size: 76, fill: .primary, ink: Theme.ground, above: nil)
                        .position(middle)
                        .gesture(drag(member.person.id))
                        .accessibilityLabel("\(member.person.name), in the middle")
                }
            }
            .padding(.vertical, 18)
            if let chosen { panel(chosen) }
        }
        .onChange(of: member.person.id) { picked = nil }
        .onChange(of: [member.person.id] + around.map(\.id), initial: true) {
            let ids = Set(around.map(\.id)), lines = mapLines(among: members.filter { ids.contains($0.id) }).filter(\.strong)
            ring = (mapRing(around.map(\.id), links: lines.map { ($0.a, $0.b) }), lines)
        }
    }

    // MARK: The two together

    private func panel(_ other: CastLinked) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            castHeading("\(member.person.name) and \(other.name)")
            HStack(spacing: 12) {
                KindMark(name: other.name, kind: other.what)
                VStack(alignment: .leading, spacing: 1) {
                    Text(other.phrase.isEmpty ? other.name : other.phrase).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                    Text(under(other))
                        .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            Divider()
            Flow(line: 8, gap: 8) {
                if !model.isGone(book.id), let range = other.together?.range {
                    let previously = model.previously
                    let on = previously.book == book.id && previously.range == range && (previously.playing || previously.preparing)
                    capsule(on ? "Stop" : other.moments == nil ? "First scene" : "First moment", icon: on ? "stop.fill" : "play.fill") { on ? previously.stop() : model.hear(book, range) }
                }
                capsule(other.label == nil ? "Name link" : "Change link") { link(other.id) }
                capsule("Open \(short(other))") { open(other.id) }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 22).padding(.bottom, 24)
    }

    private func under(_ other: CastLinked) -> String {
        if other.moments != nil {
            let first = other.together.map { "irst at \(castPlace($0.at, in: book, joiner: " · "))" }
            return [!other.isYours ? nil : "You said", first.map { (!other.isYours ? "F" : "f") + $0 }].compactMap(\.self).joined(separator: " · ")
        }
        // "Together twice" is said already: where the first was says more.
        if other.saysHowOften { return other.together.map { "First at \(castPlace($0.at, in: book, joiner: " · "))" } ?? "" }
        return [!other.isYours ? nil : "You said", other.scenes > 0 ? "\(!other.isYours ? "Together" : "together") in \(scenes(other.scenes))" : nil].compactMap(\.self).joined(separator: " · ")
    }

    /// A person's first name, "the harbour", or the name.
    private func short(_ other: CastLinked) -> String {
        if other.what == .person { return shortName(other.name) }
        return other.name.hasPrefix("The ") ? "the " + other.name.dropFirst(4) : other.name
    }

    // MARK: Pieces

    private func node(_ name: String, _ kind: MapKind, size: CGFloat, fill: Color, ink: Color, above: Bool?) -> some View {
        let letters = initials(name)
        let sign = kind == .person ? Text(letters).font(.system(size: size * 0.28, weight: .semibold))
            : Text(Image(systemName: kind == .place ? "mappin" : kind.icon)).font(.system(size: size * 0.34, weight: .semibold))
        return sign.foregroundStyle(ink).frame(width: size, height: size)
            .background(fill, in: KindShape(kind: kind)).background(KindShape(kind: kind).stroke(Theme.ground, lineWidth: 8))
            .overlay {
                if let above {
                    Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1).frame(width: 112).offset(y: (above ? -1 : 1) * (size / 2 + 12))
                }
            }
            .contentShape(.circle)
    }

    private func places(_ around: [CastLinked], in size: CGSize) -> [Int: CGPoint] {
        let spots = castMapPlaces(around.count)
        let ids = around.map(\.id), order = Set(ring.ids) == Set(ids) ? ring.ids : ids
        return Dictionary(zip(order, spots).map { id, s in
            (id, CGPoint(x: size.width / 2 + s.x * (size.width / 2 - 62), y: size.height / 2 + s.y * (size.height / 2 - 52)))
        }, uniquingKeysWith: { a, _ in a })
    }

    /// Where someone shows: with the finger while dragged, and leaning a little after whoever is.
    private func moved(_ id: Int, _ p: CGPoint) -> CGPoint {
        guard let dragging else { return p }
        let share: CGFloat = dragging.id == id ? 1 : still ? 0 : 0.12
        return CGPoint(x: p.x + dragging.pull.width * share, y: p.y + dragging.pull.height * share)
    }

    private func drag(_ id: Int) -> some Gesture {
        DragGesture(minimumDistance: 6).updating($dragging) { value, state, _ in state = (id, value.translation) }
    }
}

/// A line whose ends move with whatever they join.
private struct LinkLine: Shape {
    var from: CGPoint
    var to: CGPoint
    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set { from.animatableData = newValue.first; to.animatableData = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: from)
        p.addLine(to: to)
        return p
    }
}
