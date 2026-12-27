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
    /// The colour each has, and the most any two in the book are together, as on the whole map.
    let groups: [Int: Int]
    let closest: Double
    let colours: MapColours
    /// Where everyone was on the whole map, when it was opened from there. Taken once.
    @Binding var glide: MapGlide?
    /// Which way round each ring is, once drawn.
    @Binding var turned: [String: Bool]
    let centre: (Int) -> Void
    let open: (Int) -> Void
    let link: (Int) -> Void

    @State private var picked: Int?
    /// The one kind shown round the middle, or all.
    @State private var filter: MapKind?
    /// Those round the middle in the order that puts linked ones side by side, and the links between them.
    @State private var kept: (middle: Int?, ids: [Int], lines: [MapLine], turned: Bool) = (nil, [], [], false)
    /// What it began from, and whether everyone has gone to their places.
    @State private var from: MapGlide?
    @State private var arrived = false
    /// Who is being dragged, and how far from their place.
    @GestureState(resetTransaction: Transaction(animation: UIAccessibility.isReduceMotionEnabled ? nil : .spring(duration: 0.55, bounce: 0.35)))
    private var dragging: (id: Int, pull: CGSize)?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let kinds = MapKind.allCases.filter { k in member.linked.contains { $0.what == k } }, only = filter.flatMap { kinds.contains($0) ? $0 : nil }
        let around = Array(member.linked.filter { only == nil || $0.what == only }.prefix(8)), chosen = around.first { $0.id == picked } ?? around.first
        // Made at once when others show, not after: a place that changed on the way would send them off the map.
        let ring = Set(kept.ids) == Set(around.map(\.id)) && kept.middle == member.person.id ? kept : ring(around)
        VStack(spacing: 0) {
            if kinds.count > 1 { KindFilter(kinds: kinds, chosen: $filter).padding(.top, 4) }
            GeometryReader { geo in
                let scale = mapRingScale(half: geo.size.height / 2), big = 76 * scale, small = 58 * scale
                let origin = geo.frame(in: .global).origin, home = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2), start = (from ?? glide).map { g in g.points.mapValues { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) } } ?? [:]
                let began = began(around, start, home), spots = arrived || still ? places(ring.ids, in: geo.size, scale) : began, middle = moved(member.person.id, arrived || still ? home : start[member.person.id] ?? home)
                let said = around.filter { $0.label != nil }
                let words = mapWordSpots(said.map { (middle, moved($0.id, spots[$0.id] ?? middle), WholeMap.width($0.label ?? "") + 16) }, clear: [CGRect(x: middle.x - big / 2, y: middle.y - big / 2, width: big, height: big)]
                    + around.map { let p = spots[$0.id] ?? middle; return CGRect(x: p.x - small / 2, y: p.y - small / 2, width: small, height: small) })
                ZStack {
                    // The rest of the whole map goes as these find their places.
                    ForEach(left(start, around), id: \.id) { other in
                        Circle().fill(colours.fill(groups[other.id])).frame(width: other.size, height: other.size).position(other.at).opacity(arrived ? 0 : 1)
                    }
                    .accessibilityHidden(true)
                    ForEach(ring.lines, id: \.self) { line in
                        if let a = spots[line.a], let b = spots[line.b] {
                            LinkLine(from: moved(line.a, a), to: moved(line.b, b)).stroke(colours.line(group(line.a)).opacity(0.2), style: StrokeStyle(lineWidth: min(2.8, LineLook(line.strength, most: closest).width), lineCap: .round)).opacity(arrived ? 1 : 0).animation(settling, value: arrived)
                        }
                    }
                    ForEach(around) { other in
                        let end = moved(other.id, spots[other.id] ?? middle)
                        let line = LineLook(Double(other.scenes) / (other.moments == nil ? 3 : 1), most: closest)
                        LinkLine(from: middle, to: end)
                            .stroke(other.label == nil ? colours.line(group(other.id)).opacity(line.opacity) : Theme.ink, style: StrokeStyle(lineWidth: other.label == nil ? line.width : max(2, line.width), lineCap: .round))
                            .opacity(arrived || start[other.id] != nil && !still ? 1 : 0)
                    }
                    ForEach(Array(zip(said, words)), id: \.0.id) { other, spot in
                        if let label = other.label {
                            Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1).padding(.horizontal, 8).frame(maxWidth: 130).frame(height: 22).fixedSize()
                                .background(Theme.ground, in: .capsule).overlay(Capsule().stroke(.primary))
                                .position(spot).opacity(arrived ? 1 : 0)
                                .allowsHitTesting(false)
                        }
                    }
                    // One list, with the one in the middle, so one put there goes there and the one before it goes out to the ring.
                    ForEach(around.map { Sign(id: $0.id, name: $0.name, kind: $0.what, link: $0) } + [Sign(id: member.person.id, name: member.person.name, kind: member.person.kind)]) { one in
                        let spot = one.link == nil ? middle : moved(one.id, spots[one.id] ?? middle), size = one.link == nil ? big : small, was = (from ?? glide)?.sizes[one.id], on = chosen?.id == one.id
                        node(one.name, one.kind, size: size, fill: one.link == nil ? colours.line(group(one.id) ?? 0) : on ? Theme.mark : one.kind == .idea ? Theme.ink : colours.fill(group(one.id)),
                             ink: one.link == nil || one.kind == .idea && !on ? Theme.ground : on ? Theme.markInk : .primary, above: one.link == nil ? nil : (spots[one.id] ?? middle).y < home.y - 1, named: arrived)
                            .scaleEffect(arrived || still ? 1 : (was ?? size * 0.4) / size)
                            .opacity(arrived || start[one.id] != nil && !still ? 1 : 0)
                            .position(spot)
                            .zIndex(one.link == nil ? 1 : 0)
                            .gesture(drag(one.id))
                            .onTapGesture { if one.link != nil { if on { centre(one.id) } else { picked = one.id } } }
                            .accessibilityElement(children: .ignore).accessibilityAddTraits(one.link == nil ? [] : .isButton)
                            .accessibilityLabel(spoken(one))
                            .accessibilityActions { if one.link != nil { Button("Put in the middle") { centre(one.id) } } }
                    }
                }
            }
            .padding(.vertical, 18)
            if let chosen { panel(chosen) }
        }
        .sensoryFeedback(.selection, trigger: picked) { _, now in now != nil }
        .sensoryFeedback(.selection, trigger: member.person.id)
        .onAppear {
            from = glide
            glide = nil
            withAnimation(still ? .easeOut(duration: 0.25) : .spring(duration: 0.6, bounce: 0.18)) { arrived = true }
        }
        .onChange(of: member.person.id) { picked = nil }
        .onChange(of: [member.person.id] + around.map(\.id), initial: true) {
            kept = ring
            if ring.ids.count > 2, turned[member.person.name] == nil { turned[member.person.name] = ring.turned }
        }
    }

    /// One on the map: in the middle, or linked to it.
    private struct Sign: Identifiable {
        var id: Int
        var name: String
        var kind: MapKind
        var link: CastLinked?
    }

    private func spoken(_ one: Sign) -> String {
        guard let other = one.link else { return "\(one.name), in the middle" }
        return [other.name, other.what == .person ? "" : other.what.title, other.phrase, other.moments == nil && !other.saysHowOften ? scenes(other.scenes) : ""].filter { !$0.isEmpty }.joined(separator: ". ")
    }

    /// The colour they have on the whole map; the book's own where nobody has one.
    private func group(_ id: Int) -> Int? { groups.isEmpty ? 0 : groups[id] }

    /// Names, and the thin lines at the edge, come when those they belong to are nearly there.
    private var settling: Animation { .easeOut(duration: 0.25).delay(still ? 0 : 0.25) }

    /// The ring, or the ring the other way round, whichever leaves more of them on the side they come from.
    private func facing(_ ids: [Int]) -> (ids: [Int], turned: Bool) {
        guard let first = ids.first else { return (ids, false) }
        if let known = turned[member.person.name] { return (known ? [first] + ids.dropFirst().reversed() : ids, known) }
        guard let points = (from ?? glide)?.points, let home = points[member.person.id] else { return (ids, false) }
        let back = [first] + ids.dropFirst().reversed(), places = castMapPlaces(ids.count)
        func near(_ ring: [Int]) -> Double { zip(ring, places).reduce(0) { sum, one in sum + (points[one.0].map { p in one.1.x * (p.x - home.x) + one.1.y * (p.y - home.y) } ?? 0) } }
        return near(back) > near(ids) ? (back, true) : (ids, false)
    }

    /// Where each begins: where they were on the whole map, or in the middle.
    private func began(_ around: [CastLinked], _ start: [Int: CGPoint], _ home: CGPoint) -> [Int: CGPoint] {
        Dictionary(around.map { ($0.id, start[$0.id] ?? start[member.person.id] ?? home) }, uniquingKeysWith: { a, _ in a })
    }

    /// Those on the whole map with no place here.
    private func left(_ start: [Int: CGPoint], _ around: [CastLinked]) -> [(id: Int, at: CGPoint, size: CGFloat)] {
        let here = Set(around.map(\.id) + [member.person.id])
        return start.filter { !here.contains($0.key) }.map { ($0.key, $0.value, (from ?? glide)?.sizes[$0.key] ?? 30) }.sorted { $0.id < $1.id }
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

    private func node(_ name: String, _ kind: MapKind, size: CGFloat, fill: Color, ink: Color, above: Bool?, named: Bool) -> some View {
        let letters = initials(name)
        let sign = kind == .person ? Text(letters).font(.system(size: size * 0.28, weight: .semibold))
            : Text(Image(systemName: kind == .place ? "mappin" : kind.icon)).font(.system(size: size * 0.34, weight: .semibold))
        return sign.foregroundStyle(ink).frame(width: size, height: size)
            .background(fill, in: KindShape(kind: kind)).background(KindShape(kind: kind).stroke(Theme.ground, lineWidth: 8))
            .overlay {
                if let above {
                    Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85).frame(width: 122).offset(y: (above ? -1 : 1) * (size / 2 + 12))
                        .opacity(named ? 1 : 0).animation(settling, value: named)
                }
            }
            .contentShape(.circle)
    }

    private func ring(_ around: [CastLinked]) -> (middle: Int?, ids: [Int], lines: [MapLine], turned: Bool) {
        let ids = Set(around.map(\.id)), lines = mapLines(among: members.filter { ids.contains($0.id) }).filter(\.strong)
        let faced = facing(mapRing(around.map(\.id), links: lines.map { ($0.a, $0.b) }))
        return (member.person.id, faced.ids, lines, faced.turned)
    }

    private func places(_ ids: [Int], in size: CGSize, _ scale: CGFloat) -> [Int: CGPoint] {
        Dictionary(zip(ids, castMapPlaces(ids.count)).map { id, s in
            (id, CGPoint(x: size.width / 2 + s.x * (size.width / 2 - 62), y: size.height / 2 + s.y * (size.height / 2 - 23 - 29 * scale)))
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
struct LinkLine: Shape {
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
