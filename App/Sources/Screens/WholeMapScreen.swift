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
    /// How far through the book the map is shown, when not at the listener's place.
    var at: Double?
    /// It has been drawn since the book map was opened: it only grows the first time.
    var opened = false

    /// Where the map is shown, when that is before the listener's place: they may have gone back since.
    func back(from place: Double) -> Double? { at.flatMap { $0 < place ? $0 : nil } }

    /// The same map, as it is when first shown.
    func afresh(_ kind: MapKind?, everyone: Bool) -> MapLook { MapLook(kind: kind, everyone: everyone, opened: opened) }
}

/// The whole book so far: the ones heard most and all the listener kept, bigger the more they were heard, with the strongest links of
/// each. The more two are together, the thicker and darker their line. A tap lights someone's links, with how many scenes each is, and fades the rest; a tap on nothing brings everything back.
/// Pinch to zoom, drag to move. The bar under it goes back through the book.
struct WholeMapView: View {
    let book: Book
    let load: CastLoad
    let folder: URL
    let colours: MapColours
    @Binding var look: MapLook
    let centre: (CastEntry, MapGlide) -> Void
    let open: (CastEntry) -> Void

    /// What is drawn, with the members it was made from: their numbers are made afresh at each reading.
    private struct Laid {
        var map: WholeMap
        var spots: [Int: CGPoint]
        var members: [Int: CastEntry]
        /// What VoiceOver says of each.
        var spoken: [Int: String]
        /// The map with everyone, however few show now.
        var every: WholeMap
        var kind: MapKind?
        var everyone: Bool
        /// Which group each belongs to, when each came in, and the most any two in the book are together.
        var groups: [Int: Int]
        var comings: [(id: Int, at: Double)]
        var closest: Double
        /// To know what was worked out for this one.
        let id = UUID()
        /// The order they show in as the map grows.
        var order: [Int: Int]
    }
    private struct Wanted: Equatable { var reading: Int; var kind: MapKind?; var everyone: Bool; var size: CGSize }

    /// What was last worked out, for as long as nothing it was made from changes: moving the map asks for it again at every frame.
    private final class Kept {
        struct Words: Equatable { var laid: UUID; var zoom: CGFloat; var size: CGSize; var picked: Int?; var lit: Set<Int>?; var said: [String] }
        var words: (from: Words, names: [Int: CGRect], spots: [CGPoint?], crossed: Set<Int>)?
        var then: (laid: UUID, at: Double, map: MapEarlier)?
        var fresh: (laid: UUID, when: Date, ids: Set<Int>)?
    }

    @State private var laid: Laid?
    @State private var worked = Kept()
    @GestureState private var pinch: (by: CGFloat, at: CGPoint)?
    @GestureState private var pull: CGSize = .zero
    /// Since these fingers went down there was a pinch: it moves the map, and the drag that comes with it does not.
    @State private var pinched = false
    /// A new layout is taking long enough to say so.
    @State private var working = false
    /// Who was on the map the last time it was open, by their spellings, and when that was.
    @State private var since: (known: Set<String>, when: Date)?
    /// Where the map is on the screen.
    @State private var frame = CGRect.zero
    @Environment(\.accessibilityReduceMotion) private var still

    private static let most: CGFloat = 4

    var body: some View {
        let kinds = MapKind.allCases.filter { k in load.members.contains { $0.person.kind == k } }, kind = look.kind.flatMap { kinds.contains($0) ? $0 : nil }
        let at = look.back(from: load.place), then = at.flatMap(earlier)
        // Further back, one who had not come in is not picked.
        let picked = look.picked.flatMap { key in laid?.map.nodes.lazy.compactMap { laid?.members[$0.id] }.first { $0.person.spellings[key] != nil } }.flatMap { p in then?.present.contains(p.id) ?? true ? p : nil }
        VStack(spacing: 0) {
            if kinds.count > 1 {
                KindFilter(kinds: kinds, chosen: Binding { kind } set: { new in
                    look = look.afresh(new, everyone: look.everyone)
                }).padding(.top, 4)
            }
            GeometryReader { geo in
                ZStack {
                    if let laid {
                        if laid.map.nodes.isEmpty {
                            Text("No links between them yet. They are all in the list.").font(.system(size: 15)).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center).padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            drawn(laid, picked, then, in: geo.size)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height).clipped()
                .task(id: Wanted(reading: load.reading, kind: kind, everyone: look.everyone, size: geo.size)) { await lay(kind, in: geo.size) }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .padding(.top, 10)
            time(then).padding(.horizontal, 22)
            panel(picked, then)
        }
        .sensoryFeedback(.selection, trigger: look.picked)
        .sensoryFeedback(trigger: then?.present) { before, now in before != nil && now != nil && before != now ? .selection : nil }
        .onChange(of: load.place, initial: true) { if look.back(from: load.place) == nil { look.at = nil } }
        .task(id: load.reading) {
            let seen = await MapPlaces.shared.opened(with: load.members, from: load.isSent ? "sent" : load.isMade ? "mac" : "phone", folder: folder)
            if !Task.isCancelled { since = seen }
        }
    }

    private func earlier(_ at: Double) -> MapEarlier? {
        guard let laid else { return nil }
        if let last = worked.then, last.laid == laid.id, last.at == at { return last.map }
        let map = laid.map.at(at)
        worked.then = (laid.id, at, map)
        return map
    }

    /// Who is new since the map was last open, among those it was drawn with.
    private func fresh(_ laid: Laid) -> Set<Int> {
        guard let since else { return [] }
        if let last = worked.fresh, last.laid == laid.id, last.when == since.when { return last.ids }
        let ids = mapFresh(Array(laid.members.values), known: since.known, own: Set(load.edits.lines.compactMap(\.to)))
        worked.fresh = (laid.id, since.when, ids)
        return ids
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
        let made = Laid(map: map, spots: spots, members: members, spoken: spoken(map, members), every: every, kind: kind, everyone: everyone, groups: load.groups, comings: map.comings, closest: load.closest,
                        order: Dictionary(map.nodes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }))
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

    private func drawn(_ laid: Laid, _ picked: CastEntry?, _ then: MapEarlier?, in size: CGSize) -> some View {
        let (zoom, pan) = view(in: size), map = laid.map
        let points = laid.spots.mapValues { CGPoint(x: $0.x * size.width * zoom, y: $0.y * size.height * zoom) }
        let now = then?.lines ?? map.lines, present = then?.present
        let lit = picked.map { p in Set([p.id] + now.filter { $0.joins(p.id) }.map { $0.other(p.id) }) }
        // Every line there will be, so the names stay where they are as the book goes by.
        let lines = map.lines.filter { l in l.strong || picked.map { l.joins($0.id) } == true }
        let said = words(now, picked, points, map)
        let ends = said.map { (from: points[$0.line.a]!, to: points[$0.line.b]!, width: WholeMap.width($0.word) + ($0.line.word(from: picked?.id) == nil ? 2 : 16)) }
        let all = CGRect(x: 0, y: 0, width: size.width * zoom, height: size.height * zoom), signs = map.signs(at: points)
        let runs = lines.compactMap { l in points[l.a].flatMap { a in points[l.b].map { (from: a, to: $0) } } }
        let asked = Kept.Words(laid: laid.id, zoom: zoom, size: size, picked: picked?.id, lit: lit, said: said.map { "\($0.line.a) \($0.line.b) \($0.word)" })
        if worked.words?.from != asked {
            // In a crowd the words make way for the names of the ones heard most, and the other names for the words; else the words for all.
            let before = map.crowded && lit == nil && !ends.isEmpty
                ? mapWordSpots(ends, clear: signs + map.named(at: points, in: all, first: []).filter { name in map.nodes.prefix(10).contains { $0.id == name.key } }.values) : nil
            let taken = zip(before ?? [], ends).map { CGRect(x: $0.x - $1.width / 2, y: $0.y - 11, width: $1.width, height: 22) }
            let names = map.named(at: points, in: all, always: picked?.id, first: lit ?? [], clear: taken, lines: runs), spots = before ?? mapWordSpots(ends, clear: signs + names.values)
            // A number with no room of its own stays off: a name says more.
            let clear: [CGPoint?] = zip(spots, zip(said, ends)).map { spot, word in
                let box = CGRect(x: spot.x - word.1.width / 2, y: spot.y - 9, width: word.1.width, height: 18).insetBy(dx: 3, dy: 3)
                return word.0.line.word(from: picked?.id) != nil || !(names.values.contains(where: box.intersects) || signs.contains { $0.contains(spot) }) ? spot : nil
            }
            worked.words = (asked, names, clear, Set(names.filter { name in runs.contains { mapCrosses($0.from, $0.to, name.value) } }.keys))
        }
        let names = worked.words?.names ?? [:], spots = worked.words?.spots ?? [], crossed = worked.words?.crossed ?? []
        // For VoiceOver, what the numbers on the lines say.
        let shared = picked.map { p in Dictionary(now.filter { $0.joins(p.id) && $0.scenes > 0 }.map { l in (l.other(p.id), "\(howMany(l, laid.members)) with \(p.person.name)") }, uniquingKeysWith: { a, _ in a }) } ?? [:]
        let fresh = then == nil ? fresh(laid) : []
        return ZStack(alignment: .topLeading) {
            if !map.crowded {
                MapGround(groups: grounds(laid, points, present), points: points, reach: 24, colours: colours, pan: pan).opacity(look.opened && picked == nil ? 1 : 0)
                    .animation(.easeOut(duration: 0.45).delay(still ? 0 : 0.35), value: look.opened).animation(.easeOut(duration: 0.25), value: present)
            }
            if map.crowded {
                MapLines(lines: lines.isEmpty ? [] : now.filter { l in l.strong || picked.map { l.joins($0.id) } == true }, points: points, picked: picked?.id, groups: laid.groups, colours: colours, closest: laid.closest, pan: pan)
                    .opacity(look.opened ? 1 : 0).animation(.easeOut(duration: 0.5), value: look.opened)
            } else {
                drawnLines(lines, now, laid, picked, points).offset(pan)
            }
            ForEach(map.nodes) { node in
                if let p = points[node.id] {
                    let here = present?.contains(node.id) ?? true, shown = here && look.opened
                    sign(node, radius: then?.radius[node.id] ?? node.radius, group: laid.groups[node.id], picked: picked?.id == node.id, faded: lit.map { !$0.contains(node.id) } ?? false, fresh: fresh.contains(node.id))
                        .scaleEffect(shown || still ? 1 : 0.3).opacity(shown ? 1 : 0).animation(coming(node.id, laid), value: shown)
                        .position(p).offset(pan)
                        .accessibilityElement(children: .ignore).accessibilityAddTraits(picked?.id == node.id ? [.isButton, .isSelected] : .isButton)
                        .accessibilityLabel((then == nil ? laid.spoken[node.id] ?? node.name : node.name) + (shared[node.id].map { ". \($0)" } ?? "") + (fresh.contains(node.id) ? ". New" : "")).accessibilityAction { pick(laid.members[node.id]) }
                        .accessibilityActions {
                            if let entry = laid.members[node.id] {
                                if !entry.linked.isEmpty { Button("Put in the middle") { centre(entry, glide(laid)) } }
                                Button("Open") { open(entry) }
                            }
                        }
                        .accessibilityHidden(!here)
                }
            }
            ForEach(map.nodes) { node in
                if let box = names[node.id] {
                    let shown = present?.contains(node.id) ?? true && look.opened
                    Text(node.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                        .foregroundStyle(lit.map { !$0.contains(node.id) } ?? false ? Color.primary.opacity(0.28) : .primary)
                        .padding(.horizontal, 2)
                        // Lifted off a line only where one had to run through it.
                        .background(Theme.ground.opacity(crossed.contains(node.id) ? 0.8 : 0), in: .rect(cornerRadius: 4))
                        // Beside its sign it is kept to that side of its room.
                        .frame(width: box.width, height: box.height, alignment: points[node.id].map { box.minX > $0.x ? .leading : box.maxX < $0.x ? .trailing : .center } ?? .center).opacity(shown ? 1 : 0).animation(coming(node.id, laid), value: shown)
                        .position(x: box.midX, y: box.midY).offset(pan)
                        .transition(.opacity)
                }
            }
            .accessibilityHidden(true)
            ForEach(Array(zip(said, spots).enumerated()), id: \.offset) { _, word in
                let named = word.0.line.word(from: picked?.id) != nil
                Text(word.0.word).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1).padding(.horizontal, named ? 8 : 6).frame(maxWidth: 130).frame(height: named ? 22 : 19).fixedSize()
                    .background(Theme.ground, in: .capsule).overlay(Capsule().stroke(named ? .primary : colours.line(laid.groups[word.0.line.a]))).position(word.1 ?? .zero).offset(pan)
                    .opacity(look.opened && word.1 != nil ? 1 : 0).animation(.easeOut(duration: 0.3).delay(still ? 0 : 0.4), value: look.opened)
            }
            .accessibilityHidden(true)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(.rect)
        .onTapGesture { at in
            // The nearest sign within reach of a finger.
            let here = CGPoint(x: at.x - pan.width, y: at.y - pan.height)
            let near = map.nodes.filter { present?.contains($0.id) ?? true }.compactMap { n in points[n.id].map { (id: n.id, gap: hypot($0.x - here.x, $0.y - here.y) - n.radius) } }.min { $0.gap < $1.gap }
            pick(near.flatMap { $0.gap < 16 ? laid.members[$0.id] : nil })
        }
        .highPriorityGesture(moving(in: size))
        .simultaneousGesture(pinching(in: size))
        .onChange(of: pinch == nil && pull == .zero) { _, idle in if idle { pinched = false } }
        .onAppear { look.opened = true }
    }

    /// The words on the lines: what the listener named, and with someone picked how many scenes each of their links is, the strongest eight.
    private func words(_ lines: [MapLine], _ picked: CastEntry?, _ points: [Int: CGPoint], _ map: WholeMap) -> [(line: MapLine, word: String)] {
        // Asked of every line at every frame, so where they are is looked up only for those with a word.
        let mine = lines.filter { l in (picked.map { l.joins($0.id) } ?? (l.label != nil && l.strong)) && points[l.a] != nil && points[l.b] != nil }
        guard let picked else { return mine.map { ($0, $0.word(from: nil) ?? "") } }
        let radius = Dictionary(map.nodes.map { ($0.id, $0.radius) }, uniquingKeysWith: { a, _ in a })
        let counted = mine.filter { l in
            let a = points[l.a]!, b = points[l.b]!
            // A line too short to hold it goes without.
            return l.word(from: picked.id) == nil && l.scenes > 0 && hypot(a.x - b.x, a.y - b.y) - (radius[l.a] ?? 0) - (radius[l.b] ?? 0) > 26
        }.sorted { $0.strength > $1.strength }.prefix(8)
        return mine.compactMap { l in l.word(from: picked.id).map { (l, $0) } } + counted.map { ($0, "\($0.scenes)") }
    }

    /// One after another, those heard most first, as the map grows; at once as the book goes by.
    private func coming(_ id: Int, _ laid: Laid) -> Animation {
        if still { return .easeOut(duration: 0.25) }
        guard look.at == nil else { return .spring(duration: 0.35, bounce: 0.3) }
        return .spring(duration: 0.45, bounce: 0.25).delay(Double(laid.order[id] ?? 0) / Double(max(1, laid.order.count)) * 0.45)
    }

    /// Each line a shape of its own, so it can grow from the one heard more and slide with its ends.
    private func drawnLines(_ lines: [MapLine], _ now: [MapLine], _ laid: Laid, _ picked: CastEntry?, _ points: [Int: CGPoint]) -> some View {
        let there = Dictionary(now.map { ([$0.a, $0.b], $0) }, uniquingKeysWith: { a, _ in a })
        // Those lit, and those with words, over the rest.
        let sorted = lines.sorted { a, b in
            func top(_ l: MapLine) -> Bool { picked.map { l.joins($0.id) } ?? (l.label != nil) }
            return top(a) != top(b) ? top(b) : (a.a, a.b) < (b.a, b.b)
        }
        return ForEach(sorted, id: \.ends) { line in
            let l = there[line.ends] ?? line, shown = there[line.ends] != nil && look.opened, first = laid.order[l.a] ?? 0 <= laid.order[l.b] ?? 0 ? l.a : l.b
            if let from = points[first], let to = points[l.other(first)] {
                let drawn = LineLook(l.strength, most: laid.closest), on = picked.map { l.joins($0.id) }
                LinkLine(from: from, to: to).trim(from: 0, to: shown || still ? 1 : 0)
                    .stroke(l.label != nil && on != false ? Theme.ink : colours.line(laid.groups[l.a] == laid.groups[l.b] ? laid.groups[l.a] : nil),
                            style: StrokeStyle(lineWidth: l.label != nil ? max(2, drawn.width) : drawn.width, lineCap: .round))
                    .opacity(!shown ? 0 : on == false ? 0.1 : l.label != nil ? 1 : drawn.opacity)
                    .animation(coming(l.other(first), laid), value: shown)
            }
        }
        .accessibilityHidden(true)
    }

    /// The groups to lay a ground under: more than one of them, and each of three or more.
    private func grounds(_ laid: Laid, _ points: [Int: CGPoint], _ present: Set<Int>?) -> [(group: Int, lines: [MapLine])] {
        let all = Dictionary(grouping: laid.groups, by: \.value).filter { $0.value.count > 2 && $0.key < 4 }
        guard laid.groups.values.contains(where: { $0 > 0 }) else { return [] }
        return all.keys.sorted().map { g in
            (g, laid.map.lines.filter { $0.strong && laid.groups[$0.a] == g && laid.groups[$0.b] == g && present?.contains($0.a) ?? true && present?.contains($0.b) ?? true })
        }
    }

    /// Where everyone is on the screen now, for the map round one to begin from. None in a crowd.
    private func glide(_ laid: Laid) -> MapGlide {
        let (zoom, pan) = view(in: frame.size)
        guard !laid.map.crowded else { return MapGlide(points: [:], sizes: [:]) }
        let present = look.back(from: load.place).flatMap(earlier)?.present
        let points = laid.spots.filter { present?.contains($0.key) ?? true }.mapValues { CGPoint(x: frame.minX + $0.x * frame.width * zoom + pan.width, y: frame.minY + $0.y * frame.height * zoom + pan.height) }
        return MapGlide(points: points.filter { frame.contains($0.value) }, sizes: Dictionary(laid.map.nodes.map { ($0.id, $0.radius * 2) }, uniquingKeysWith: { a, _ in a }))
    }

    private func pick(_ entry: CastEntry?) {
        let key = entry.flatMap { p in p.person.spellings.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
        // Lit already, by whichever spelling.
        let lit = look.picked.map { entry?.person.spellings[$0] != nil } ?? false
        withAnimation(still ? nil : .easeOut(duration: 0.2)) { look.picked = lit ? nil : key }
    }

    private func sign(_ node: MapNode, radius: Double, group: Int?, picked: Bool, faded: Bool, fresh: Bool) -> some View {
        let size = radius * 2, idea = node.kind == .idea, letters = initials(node.name)
        return ZStack {
            // Too small for letters: a dot.
            Color.clear
            if node.kind != .person { Image(systemName: node.kind == .place ? "mappin" : node.kind.icon).font(.system(size: size * 0.36, weight: .semibold)) }
            else if radius >= 11 { Text(letters).font(.system(size: size * 0.3, weight: .semibold)) }
        }
        .foregroundStyle(picked ? Theme.markInk : idea ? Theme.ground : .primary).frame(width: size, height: size)
        .background(picked ? Theme.mark : idea ? Theme.ink : colours.fill(group), in: KindShape(kind: node.kind))
        .opacity(faded ? 0.3 : 1)
        .background(Theme.ground, in: KindShape(kind: node.kind)).background(KindShape(kind: node.kind).stroke(Theme.ground, lineWidth: 5))
        // New since the map was last open.
        .overlay { if fresh, !faded { KindShape(kind: node.kind).stroke(colours.line(group), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [1.5, 4.5])).padding(-3) } }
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

    /// The bar that goes back through the book, where there is something to see on it.
    @ViewBuilder private func time(_ then: MapEarlier?) -> some View {
        if let laid, laid.comings.count > 2, load.place > 60 {
            let place = load.place, at = look.back(from: place), here = at ?? place
            MapTime(comings: laid.comings.map(\.at), place: place, now: at, tint: colours.line(0),
                    spoken: "\(castPlaceWords(here, in: book)), \((then?.present ?? Set(laid.order.keys)).count) on the map\(then?.latest.flatMap { laid.members[$0]?.person.name }.map { ". \($0) came in last" } ?? "")") { look.at = $0 }
        } else {
            Color.clear.frame(height: 40)
        }
    }

    /// "Most with Harriet Smith, 42 scenes", where one stands out.
    private func most(_ picked: CastEntry, _ lines: [MapLine], _ members: [Int: CastEntry]) -> String? {
        let mine = lines.filter { $0.joins(picked.id) }.sorted { $0.strength > $1.strength }
        guard mine.count > 1, mine[0].strength > mine[1].strength, let name = members[mine[0].other(picked.id)]?.person.name else { return nil }
        return "Most with \(name), \(howMany(mine[0], members))"
    }

    /// "42 scenes", or of an idea "3 moments".
    private func howMany(_ l: MapLine, _ members: [Int: CastEntry]) -> String {
        let idea = members[l.a]?.person.kind == .idea || members[l.b]?.person.kind == .idea
        return idea ? l.scenes == 1 ? "1 moment" : "\(l.scenes) moments" : scenes(l.scenes)
    }

    @ViewBuilder private func panel(_ picked: CastEntry?, _ then: MapEarlier?) -> some View {
        if let picked, let laid {
            // Those it is linked to that are in the list only have no line here.
            let n = picked.linked.count, here = (then?.lines ?? laid.map.lines).count { $0.joins(picked.id) }
            let links = then != nil ? (here == 0 ? "No links by then" : here == 1 ? "1 link by then" : "\(here) links by then")
                : "\(countWords(picked)) · \(n == 0 ? "no links so far" : here < n ? "\(here) of \(n) links shown" : n == 1 ? "1 link so far" : "\(n) links so far")"
            row(picked.person.name, (then == nil ? earlierWords(picked, in: book) : nil) ?? most(picked, then?.lines ?? laid.map.lines, laid.members) ?? links) {
                KindMark(name: picked.person.name, kind: picked.person.kind)
            } buttons: {
                if n > 0 { capsule("Put in the middle") { centre(picked, glide(laid)) } }
                capsule("Open \(picked.person.kind == .person ? shortName(picked.person.name) : picked.person.inline)") { open(picked) }
            }
        } else if let laid, let then, let at = look.back(from: load.place) {
            let last = then.latest.flatMap { laid.members[$0] }, count = "\(then.present.count) of \(laid.map.nodes.count) on the map"
            row(last.map { "\($0.person.name) comes in" } ?? "Nobody yet", last.flatMap { l in laid.comings.first { $0.id == l.id } }.map { "\(castPlace($0.at, in: book, joiner: " · ")) · \(count)" } ?? castPlace(at, in: book, joiner: " · ")) {
                if let last { KindMark(name: last.person.name, kind: last.person.kind) } else { sign }
            } buttons: {
                capsule("Back to your place") { look.at = nil }
            }
        } else if let laid {
            let shown = laid.map.nodes.count, total = laid.map.total, everyone = laid.members.values.allSatisfy { $0.person.kind == .person } || laid.kind == .person ? "Everyone" : "All", left = total - shown
            let more = !laid.everyone && laid.every.nodes.count > shown, count = left == 0 ? "\(total)" : "\(shown) of \(total)", fresh = fresh(laid), new = laid.every.nodes.filter { fresh.contains($0.id) }
            if let since, !new.isEmpty {
                row("\(new.count) new \(sinceWords(since.when))", namesInWords(new.map(\.name))) { sign } buttons: {
                    if more { capsule("Show \(everyone.lowercased())") { change(true) } } else if laid.everyone { capsule("Show fewer") { change(false) } }
                }
            } else {
                row(more ? "\(shown) of \(total) shown" : "\(everyone): \(count) \(laid.map.allLinked ? "linked so far" : "shown")",
                    more ? (laid.map.hasKept ? "The ones heard most, and all that you kept" : "The ones heard most")
                        : left == 0 ? "Bigger is heard more, thicker is more together" : left == 1 ? "The other one is in the list" : "The other \(left) are in the list") {
                    sign
                } buttons: {
                    if more { capsule("Show \(everyone.lowercased())") { change(true) } } else if laid.everyone { capsule("Show fewer") { change(false) } }
                }
            }
        } else {
            // Its room, so the map is laid for the size it will have.
            row(" ", " ") { Color.clear.frame(width: 38, height: 38) } buttons: {}.accessibilityHidden(true)
        }
    }

    private var sign: some View {
        Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 16, weight: .semibold)).frame(width: 38, height: 38)
            .background(colours.fill(0), in: .circle).accessibilityHidden(true)
    }

    private func change(_ everyone: Bool) { look = look.afresh(look.kind, everyone: everyone) }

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

/// The ground under each group: a soft shape round its links.
private struct MapGround: View, @MainActor Animatable {
    let groups: [(group: Int, lines: [MapLine])]
    let points: [Int: CGPoint]
    let reach: CGFloat
    let colours: MapColours
    var pan: CGSize

    var animatableData: CGSize.AnimatableData {
        get { pan.animatableData }
        set { pan.animatableData = newValue }
    }

    var body: some View {
        Canvas { context, _ in
            // Moved inside: a canvas draws nothing past its own edge, and the map goes on there when zoomed.
            context.translateBy(x: pan.width, y: pan.height)
            for (group, lines) in groups {
                var path = Path()
                for l in lines {
                    guard let a = points[l.a], let b = points[l.b] else { continue }
                    path.move(to: a)
                    path.addLine(to: b)
                }
                // Drawn whole, then made faint, so it is as faint where it crosses itself.
                context.drawLayer { layer in
                    layer.opacity = 0.5
                    layer.addFilter(.blur(radius: 5))
                    layer.drawLayer { $0.stroke(path, with: .color(colours.fill(group)), style: StrokeStyle(lineWidth: reach * 3.4, lineCap: .round, lineJoin: .round)) }
                }
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// The links of a crowd, drawn together: too many to be a shape each. They slide with the signs when the map settles back.
private struct MapLines: View, @MainActor Animatable {
    let lines: [MapLine]
    let points: [Int: CGPoint]
    let picked: Int?
    let groups: [Int: Int]
    let colours: MapColours
    let closest: Double
    var pan: CGSize

    var animatableData: CGSize.AnimatableData {
        get { pan.animatableData }
        set { pan.animatableData = newValue }
    }

    var body: some View {
        Canvas { context, _ in
            context.translateBy(x: pan.width, y: pan.height)
            func draw(_ l: MapLine, lit: Bool) {
                guard let a = points[l.a], let b = points[l.b] else { return }
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                let look = LineLook(l.strength, most: closest, thin: true), group = groups[l.a] == groups[l.b] ? groups[l.a] : nil
                context.stroke(path, with: .color(lit && l.label != nil ? Theme.ink : colours.line(group).opacity(picked != nil && !lit ? 0.1 : look.opacity)), style: StrokeStyle(lineWidth: look.width, lineCap: .round))
            }
            // Those lit, and those with words, over the rest.
            for l in lines where picked.map({ !l.joins($0) }) ?? (l.label == nil) { draw(l, lit: false) }
            for l in lines where picked.map({ l.joins($0) }) ?? (l.label != nil) { draw(l, lit: true) }
        }
        .accessibilityHidden(true)
    }
}
