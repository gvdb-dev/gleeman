import GleemanKit
import SwiftUI

/// How the listener left the whole map, kept while the book map is open, so coming back from someone's page finds it as it was.
struct MapLook: Equatable {
    var kind: MapKind?
    var everyone = false
    /// Who is tapped, by a spelling of theirs.
    var picked: String?
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
}

/// The whole book so far: the ones heard most and all the listener kept, bigger the more they were heard, with the strongest links of
/// each. A tap lights someone's links and fades the rest; a tap on nothing brings everything back. Pinch to zoom, drag to move.
struct WholeMapView: View {
    let load: CastLoad
    let folder: URL
    @Binding var look: MapLook
    let centre: (CastEntry) -> Void
    let open: (CastEntry) -> Void

    /// What is drawn, with the members it was made from: their numbers are made afresh at each reading.
    private struct Laid {
        var map: WholeMap
        var spots: [Int: CGPoint]
        var members: [Int: CastEntry]
        /// What VoiceOver says of each.
        var spoken: [Int: String]
        /// How many there are with everyone, however few show now.
        var all: Int
        var kind: MapKind?
        var everyone: Bool
    }
    private struct Wanted: Equatable { var reading: Int; var kind: MapKind?; var everyone: Bool; var size: CGSize }

    @State private var laid: Laid?
    @GestureState private var pinch: (by: CGFloat, at: CGPoint)?
    @GestureState private var pull: CGSize = .zero
    /// Since these fingers went down there was a pinch: it moves the map, and the drag that comes with it does not.
    @State private var pinched = false
    /// A new layout is taking long enough to say so.
    @State private var working = false
    @Environment(\.accessibilityReduceMotion) private var still

    private static let most: CGFloat = 4

    var body: some View {
        let kinds = MapKind.allCases.filter { k in load.members.contains { $0.person.kind == k } }, kind = look.kind.flatMap { kinds.contains($0) ? $0 : nil }
        let picked = look.picked.flatMap { key in laid?.map.nodes.lazy.compactMap { laid?.members[$0.id] }.first { $0.person.spellings[key] != nil } }
        VStack(spacing: 0) {
            if kinds.count > 1 {
                KindFilter(kinds: kinds, chosen: Binding { kind } set: { new in
                    look = MapLook(kind: new, everyone: look.everyone)
                }).padding(.top, 4)
            }
            GeometryReader { geo in
                ZStack {
                    if let laid {
                        if laid.map.nodes.isEmpty {
                            Text("No links between them yet. They are all in the list.").font(.system(size: 15)).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center).padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            drawn(laid, picked, in: geo.size)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height).clipped()
                .task(id: Wanted(reading: load.reading, kind: kind, everyone: look.everyone, size: geo.size)) { await lay(kind, in: geo.size) }
            }
            .padding(.vertical, 10)
            panel(picked)
        }
    }

    private func lay(_ kind: MapKind?, in size: CGSize) async {
        let slow = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { working = true }
        }
        // One asked for since then says so for itself.
        defer { slow.cancel(); if !Task.isCancelled { working = false } }
        let everyone = look.everyone, known = Set(load.edits.known)
        let every = WholeMap(load.members, kind: kind, everyone: true, place: load.place, known: known, size: size)
        let map = everyone ? every : WholeMap(load.members, kind: kind, everyone: false, place: load.place, known: known, size: size)
        let members = Dictionary(load.members.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard let spots = await MapPlaces.shared.lay(map, in: size, folder: folder, key: "\(kind?.rawValue ?? "all")\(everyone ? " everyone" : "")"), !Task.isCancelled else { return }
        let made = Laid(map: map, spots: spots, members: members, spoken: spoken(map, members), all: every.nodes.count, kind: kind, everyone: everyone)
        withAnimation(still || laid == nil ? nil : .spring(duration: 0.5)) { laid = made }
    }

    private func spoken(_ map: WholeMap, _ members: [Int: CastEntry]) -> [Int: String] {
        let names = Dictionary(map.nodes.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var near: [Int: [String]] = [:]
        for l in map.lines.sorted(by: { $0.strength > $1.strength }) {
            near[l.a, default: []].append(names[l.b] ?? "")
            near[l.b, default: []].append(names[l.a] ?? "")
        }
        return members.filter { names[$0.key] != nil }.mapValues { entry in
            let to = near[entry.id] ?? [], some = to.prefix(3).joined(separator: ", ") + (to.count > 3 ? " and \(to.count - 3) more" : "")
            return [entry.person.name, entry.person.kind == .person ? "" : entry.person.kind.title, countWords(entry), to.isEmpty ? "" : "Linked to \(some)"].filter { !$0.isEmpty }.joined(separator: ". ")
        }
    }

    // MARK: The map

    private func drawn(_ laid: Laid, _ picked: CastEntry?, in size: CGSize) -> some View {
        let (zoom, pan) = view(in: size), map = laid.map
        let points = laid.spots.mapValues { CGPoint(x: $0.x * size.width * zoom, y: $0.y * size.height * zoom) }
        let lit = picked.map { p in Set([p.id] + map.lines.filter { $0.joins(p.id) }.map { $0.other(p.id) }) }
        let lines = map.lines.filter { l in l.strong || picked.map { l.joins($0.id) } == true }
        let said = lines.filter { l in l.label != nil && (picked.map { l.joins($0.id) } ?? true) && points[l.a] != nil && points[l.b] != nil }
        let ends = said.map { (from: points[$0.a]!, to: points[$0.b]!, width: WholeMap.width($0.word(from: picked?.id) ?? "") + 16) }
        let all = CGRect(x: 0, y: 0, width: size.width * zoom, height: size.height * zoom), signs = map.signs(at: points)
        // In a crowd the words make way for the names of the ones heard most, and the other names for the words; else the words for all.
        let before = map.crowded && lit == nil && !ends.isEmpty
            ? mapWordSpots(ends, clear: signs + map.named(at: points, in: all, first: []).filter { name in map.nodes.prefix(10).contains { $0.id == name.key } }.values) : nil
        let taken = zip(before ?? [], ends).map { CGRect(x: $0.x - $1.width / 2, y: $0.y - 11, width: $1.width, height: 22) }
        let names = map.named(at: points, in: all, always: picked?.id, first: lit ?? [], clear: taken), words = before ?? mapWordSpots(ends, clear: signs + names.values)
        return ZStack(alignment: .topLeading) {
            MapLines(lines: lines, points: points, picked: picked?.id, thin: map.crowded, pan: pan)
            ForEach(map.nodes) { node in
                if let p = points[node.id] {
                    sign(node, picked: picked?.id == node.id, faded: lit.map { !$0.contains(node.id) } ?? false)
                        .position(p).offset(pan)
                        .accessibilityElement(children: .ignore).accessibilityAddTraits(picked?.id == node.id ? [.isButton, .isSelected] : .isButton)
                        .accessibilityLabel(laid.spoken[node.id] ?? node.name).accessibilityAction { pick(laid.members[node.id]) }
                        .accessibilityActions {
                            if let entry = laid.members[node.id] {
                                if !entry.linked.isEmpty { Button("Put in the middle") { centre(entry) } }
                                Button("Open") { open(entry) }
                            }
                        }
                }
            }
            ForEach(map.nodes) { node in
                if let box = names[node.id] {
                    Text(node.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                        .foregroundStyle(lit.map { !$0.contains(node.id) } ?? false ? Color.primary.opacity(0.28) : .primary)
                        .padding(.horizontal, 2).background(Theme.ground.opacity(0.72), in: .rect(cornerRadius: 4))
                        .frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY).offset(pan)
                        .transition(.opacity)
                }
            }
            ForEach(Array(zip(said, words).enumerated()), id: \.offset) { _, word in
                Text(word.0.word(from: picked?.id) ?? "").font(.system(size: 12, weight: .semibold)).lineLimit(1).padding(.horizontal, 8).frame(maxWidth: 130).frame(height: 22).fixedSize()
                    .background(Theme.ground, in: .capsule).overlay(Capsule().stroke(.primary)).position(word.1).offset(pan)
            }
            .accessibilityHidden(true)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(.rect)
        .onTapGesture { at in
            // The nearest sign within reach of a finger.
            let here = CGPoint(x: at.x - pan.width, y: at.y - pan.height)
            let near = map.nodes.compactMap { n in points[n.id].map { (id: n.id, gap: hypot($0.x - here.x, $0.y - here.y) - n.radius) } }.min { $0.gap < $1.gap }
            pick(near.flatMap { $0.gap < 16 ? laid.members[$0.id] : nil })
        }
        .highPriorityGesture(moving(in: size))
        .simultaneousGesture(pinching(in: size))
        .onChange(of: pinch == nil && pull == .zero) { _, idle in if idle { pinched = false } }
    }

    private func pick(_ entry: CastEntry?) {
        let key = entry.flatMap { p in p.person.spellings.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
        // Lit already, by whichever spelling.
        let lit = look.picked.map { entry?.person.spellings[$0] != nil } ?? false
        withAnimation(still ? nil : .easeOut(duration: 0.2)) { look.picked = lit ? nil : key }
    }

    private func sign(_ node: MapNode, picked: Bool, faded: Bool) -> some View {
        let size = node.radius * 2, idea = node.kind == .idea, words = node.name.split(separator: " ")
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first.map { String($0).uppercased() } }.joined()
        return ZStack {
            // Too small for letters: a dot.
            Color.clear
            if node.kind != .person { Image(systemName: node.kind == .place ? "mappin" : node.kind.icon).font(.system(size: size * 0.36, weight: .semibold)) }
            else if node.radius >= 11 { Text(letters).font(.system(size: size * 0.3, weight: .semibold)) }
        }
        .foregroundStyle(picked ? Theme.markInk : idea ? Theme.ground : .primary).frame(width: size, height: size)
        .background(picked ? Theme.mark : idea ? Theme.ink : Theme.node, in: KindShape(kind: node.kind))
        .opacity(faded ? 0.3 : 1)
        .background(Theme.ground, in: KindShape(kind: node.kind)).background(KindShape(kind: node.kind).stroke(Theme.ground, lineWidth: 5))
    }

    // MARK: Zooming and moving

    /// How it shows now, with the fingers on it.
    private func view(in size: CGSize) -> (CGFloat, CGSize) {
        var (zoom, pan) = (look.zoom, look.pan)
        if let pinch { (zoom, pan) = zoomed(pinch.by, at: pinch.at) }
        return (zoom, pinched ? pan : CGSize(width: pan.width + pull.width, height: pan.height + pull.height))
    }

    /// Zoomed about the point between the fingers.
    private func zoomed(_ by: CGFloat, at: CGPoint) -> (CGFloat, CGSize) {
        let zoom = min(Self.most, max(1, look.zoom * by)), f = zoom / look.zoom
        return (zoom, CGSize(width: at.x - (at.x - look.pan.width) * f, height: at.y - (at.y - look.pan.height) * f))
    }

    /// So no side of the map comes away from the edge.
    private func kept(_ pan: CGSize, _ zoom: CGFloat, in size: CGSize) -> CGSize {
        CGSize(width: min(0, max(size.width * (1 - zoom), pan.width)), height: min(0, max(size.height * (1 - zoom), pan.height)))
    }

    private func moving(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 6).updating($pull) { value, state, _ in state = value.translation }
            .onEnded { value in
                guard !pinched else { return }
                look.pan = CGSize(width: look.pan.width + value.translation.width, height: look.pan.height + value.translation.height)
                withAnimation(still ? nil : .spring(duration: 0.4)) { look.pan = kept(look.pan, look.zoom, in: size) }
            }
    }

    private func pinching(in size: CGSize) -> some Gesture {
        MagnifyGesture().updating($pinch) { value, state, _ in state = (value.magnification, value.startLocation) }
            .onChanged { _ in
                guard !pinched else { return }
                // What was dragged before the second finger came down stays.
                look.pan = CGSize(width: look.pan.width + pull.width, height: look.pan.height + pull.height)
                pinched = true
            }
            .onEnded { value in
                let (zoom, pan) = zoomed(value.magnification, at: value.startLocation)
                (look.zoom, look.pan) = (zoom, pan)
                withAnimation(still ? nil : .spring(duration: 0.4)) { look.pan = kept(pan, zoom, in: size) }
            }
    }

    // MARK: Under the map

    @ViewBuilder private func panel(_ picked: CastEntry?) -> some View {
        if let picked, let laid {
            // Those it is linked to that are in the list only have no line here.
            let n = picked.linked.count, here = laid.map.lines.count { $0.joins(picked.id) }
            row(picked.person.name, "\(countWords(picked)) · \(n == 0 ? "no links so far" : here < n ? "\(here) of \(n) links shown" : n == 1 ? "1 link so far" : "\(n) links so far")") {
                KindMark(name: picked.person.name, kind: picked.person.kind)
            } buttons: {
                if n > 0 { capsule("Put in the middle") { centre(picked) } }
                capsule("Open \(picked.person.kind == .person ? picked.person.name.split(separator: " ").first.map(String.init) ?? picked.person.name : picked.person.inline)") { open(picked) }
            }
        } else if let laid {
            let shown = laid.map.nodes.count, total = laid.map.total, everyone = laid.kind == nil || laid.kind == .person ? "Everyone" : "All", left = total - shown
            let more = !laid.everyone && laid.all > shown, count = left == 0 ? "\(total)" : "\(shown) of \(total)"
            row(more ? "\(shown) of \(total) shown" : "\(everyone): \(count) \(laid.map.allLinked ? "linked so far" : "shown")",
                more ? (laid.map.hasKept ? "The ones heard most, and all that you kept" : "The ones heard most")
                    : left == 0 ? "Bigger means heard more" : left == 1 ? "The other one is in the list" : "The other \(left) are in the list") {
                Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 16, weight: .semibold)).frame(width: 38, height: 38)
                    .background(Theme.node, in: .circle).accessibilityHidden(true)
            } buttons: {
                if more { capsule("Show \(everyone.lowercased())") { change(true) } } else if laid.everyone { capsule("Show fewer") { change(false) } }
            }
        } else {
            // Its room, so the map is laid for the size it will have.
            row(" ", " ") { Color.clear.frame(width: 38, height: 38) } buttons: {}.accessibilityHidden(true)
        }
    }

    private func change(_ everyone: Bool) { look = MapLook(kind: look.kind, everyone: everyone) }

    /// The same height whatever it says, so the map above never moves.
    private func row(_ title: String, _ under: String, @ViewBuilder mark: () -> some View, @ViewBuilder buttons: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                mark()
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                    Text(under).font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
                if working, laid != nil { ProgressView().accessibilityLabel("Drawing the map") }
            }
            .padding(.vertical, 8)
            Divider()
            HStack(spacing: 8) { buttons() }.frame(height: 36).padding(.top, 12)
        }
        .padding(.horizontal, 22).padding(.bottom, 24)
    }
}

/// The links, drawn together. They slide with the signs when the map settles back.
private struct MapLines: View, @MainActor Animatable {
    let lines: [MapLine]
    let points: [Int: CGPoint]
    let picked: Int?
    let thin: Bool
    var pan: CGSize

    var animatableData: CGSize.AnimatableData {
        get { pan.animatableData }
        set { pan.animatableData = newValue }
    }

    var body: some View {
        Canvas { context, _ in
            context.translateBy(x: pan.width, y: pan.height)
            func draw(_ l: MapLine, _ color: Color) {
                guard let a = points[l.a], let b = points[l.b] else { return }
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: (thin ? 0.9 : 1.2) + min(thin ? 2.6 : 4.5, l.strength / 1.5), lineCap: .round))
            }
            // Those lit, and those with words, over the rest.
            for l in lines where picked.map({ !l.joins($0) }) ?? (l.label == nil) { draw(l, .primary.opacity(picked == nil ? 0.24 : 0.08)) }
            for l in lines where picked.map({ l.joins($0) }) ?? (l.label != nil) { draw(l, l.label == nil ? .primary.opacity(0.5) : Theme.ink) }
        }
        .accessibilityHidden(true)
    }
}
