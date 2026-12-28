import CoreGraphics
import Foundation

/// A person's initials: "C" for Clark, "MQ" for Mara Quint, "S" for The stranger. "We" for Mr. Weston: with a title and one name,
/// the title says little and one letter less.
public func initials(_ name: String) -> String {
    let all = withoutThe(name).split(separator: " "), words = all.drop(while: isTitle)
    if words.isEmpty { return all.first?.first.map { String($0).uppercased() } ?? "" }
    if words.count == 1, all.count > 1, let only = words.first { return only.prefix(1).uppercased() + only.dropFirst().prefix(1).lowercased() }
    return [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first.map { String($0).uppercased() } }.joined()
}

/// Said before a name, and no part of it.
private let titles = Spelling.titles.union(["mr", "mrs", "miss", "ms", "sir", "lady", "lord", "dame", "madame", "monsieur", "mademoiselle", "madam", "frau", "senor", "senora",
                                            "professor", "prof", "reverend", "rev", "capt", "col", "gen", "lt", "sgt", "uncle", "aunt"])

private func isTitle(_ word: Substring) -> Bool { titles.contains(word.lowercased().filter { $0 != "." }) }

/// "A" and "An" are left out only before a word that is no name: An Nguyen is called An.
private func withoutThe(_ name: String) -> String {
    let bare = CastEdits.withoutArticle(name)
    return name.lowercased().hasPrefix("the ") || bare.first?.isLowercase == true ? bare : name
}

/// "Mara" for Mara Quint, and "The stranger" whole.
public func shortName(_ name: String) -> String {
    guard withoutThe(name) == name else { return name }
    let words = name.split(separator: " "), titled = words.prefix(while: isTitle).count
    return words.isEmpty ? name : words.prefix(titled + 1).joined(separator: " ")
}

/// One on the whole map.
public struct MapNode: Sendable, Identifiable, Equatable {
    public var id: Int
    public var name: String
    public var kind: MapKind
    /// Bigger the more it was heard.
    public var radius: Double
    /// The spellings its place is kept by, the most said first.
    var keys: [String]
    /// When it was heard, in order. Empty for an idea with no moment.
    var times: [Double] = []
}

/// A link between two on the map.
public struct MapLine: Sendable, Hashable {
    public var a: Int
    public var b: Int
    /// Scenes shared, three to one moment of an idea's.
    public var strength: Double
    /// Scenes shared, or moments of an idea's.
    public var scenes = 0
    /// When they were together, in order.
    var times: [Double] = []
    /// What the listener said they are, read from the side it was said of.
    public var label: String?
    /// The same, read from each end.
    var labels: [Int: String] = [:]
    /// Among the two strongest of either, or named: drawn without a tap.
    public var strong = false

    /// The word on it, read from this one's side where they are at an end of it.
    public func word(from id: Int?) -> String? { id.flatMap { labels[$0] } ?? label }

    /// The two it joins, to know it by.
    public var ends: [Int] { [a, b] }
    public func joins(_ id: Int) -> Bool { a == id || b == id }
    public func other(_ id: Int) -> Int { a == id ? b : a }
}

/// The links between these, each once, the two strongest of each one marked.
public func mapLines(among entries: [CastEntry]) -> [MapLine] {
    let ids = Set(entries.map(\.id))
    var out: [MapLine] = [], at: [[Int]: Int] = [:]
    for e in entries {
        for o in e.linked where ids.contains(o.id) && o.id != e.id {
            let pair = [min(e.id, o.id), max(e.id, o.id)]
            if let i = at[pair] {
                if o.mine, o.label != nil { out[i].label = o.label } else if out[i].label == nil { out[i].label = o.label }
                out[i].labels[e.id] = o.label
            } else {
                at[pair] = out.count
                out.append(MapLine(a: pair[0], b: pair[1], strength: Double(o.scenes) / (o.moments == nil ? 3 : 1), scenes: o.scenes, times: o.times, label: o.label, labels: o.label.map { [e.id: $0] } ?? [:]))
            }
        }
    }
    var of: [Int: [Int]] = [:]
    for i in out.indices {
        of[out[i].a, default: []].append(i)
        of[out[i].b, default: []].append(i)
        if out[i].label != nil { out[i].strong = true }
    }
    for e in entries {
        // In a fixed order where they are as strong, so the same book always draws the same.
        for i in (of[e.id] ?? []).sorted(by: { (out[$0].strength, out[$1].other(e.id)) > (out[$1].strength, out[$0].other(e.id)) }).prefix(2) { out[i].strong = true }
    }
    return out
}

/// The whole book so far on one map: the ones heard most and all the listener kept, or everyone linked to someone.
public struct WholeMap: Sendable {
    public private(set) var nodes: [MapNode] = []
    public private(set) var lines: [MapLine] = []
    /// So many that the least heard are dots, and names wait for room.
    public private(set) var crowded = false
    /// How many there are of what was asked for, shown or not.
    public private(set) var total = 0
    /// The smallest a sign is drawn.
    private(set) var least = 0.0

    /// Whether any of them were kept by the listener, and whether every one shown has a link.
    public private(set) var hasKept = false, allLinked = true

    /// How many show before the listener asks for everyone, and how many of the people heard most show however much was kept.
    private static let few = 16, people = 8

    /// More than this is one grey field, and takes minutes to lay out. The list has them all.
    static let most = 300

    /// How much of the map one sign with its name needs: with less for each, they are drawn small.
    private static let room = 7700.0

    /// `place` is how far the listener is: what they kept further on is not among what they kept here. `known` are the names they kept
    /// in another part of a book taken apart.
    public init(_ entries: [CastEntry], kind: MapKind?, everyone: Bool, place: Double = .infinity, known: Set<String> = [], size: CGSize = CGSize(width: 400, height: 520)) {
        let all = entries.filter { kind == nil || $0.person.kind == kind }, ids = Set(all.map(\.id))
        total = all.count
        func own(_ e: CastEntry) -> Bool { e.person.kind != .person || e.person.kept.contains { $0.at <= place + 1 } || !known.isDisjoint(with: e.person.spellings.keys) }
        let found = all.filter { e in !own(e) && e.linked.contains { ids.contains($0.id) } }.sorted { ($0.count, $1.id) > ($1.count, $0.id) }
        var kept = all.filter(own)
        if kept.count > Self.most {
            // The listener's own first, then the ones heard most.
            func theirs(_ e: CastEntry) -> Int { e.person.kept.isEmpty ? 0 : 1 }
            kept = Array(kept.sorted { (theirs($0), $0.count, $1.id) > (theirs($1), $1.count, $0.id) }.prefix(Self.most))
        }
        func linked(_ some: [CastEntry]) -> [CastEntry] {
            var shown = kept + some
            // Linked only to someone who does not show: in the list, with the rest.
            while true {
                let here = Set(shown.map(\.id)), left = shown.filter { e in own(e) || e.linked.contains { here.contains($0.id) } }
                if left.count == shown.count { return shown }
                shown = left
            }
        }
        var shown = linked(everyone ? Array(found.prefix(Self.most - kept.count)) : Array(found.prefix(max(Self.people, Self.few - kept.count))))
        // The ones heard most linked only to those heard little: everyone, rather than nobody.
        if shown.isEmpty { shown = linked(Array(found.prefix(Self.most))) }
        shown.sort { ($0.count, $1.id) > ($1.count, $0.id) }
        lines = mapLines(among: shown)
        let joined = Set(lines.flatMap { [$0.a, $0.b] })
        hasKept = !kept.isEmpty
        allLinked = shown.allSatisfy { joined.contains($0.id) }
        let most = Double(max(1, shown.filter { $0.person.kind != .idea }.map(\.count).max() ?? 1)), mostIdea = Double(max(1, shown.filter { $0.person.kind == .idea }.map(\.count).max() ?? 1))
        // Many are drawn small, the least heard as dots.
        let small = shown.count > max(Self.few, min(24, Int(size.width * size.height / Self.room)))
        crowded = small
        let (least, range) = small ? (6.0, 15.0) : (15.0, 12.0)
        self.least = least
        nodes = shown.map { e in
            let idea = e.person.kind == .idea, share = (Double(e.count) / (idea ? mostIdea : most)).squareRoot()
            let r = least + range * min(1, share)
            return MapNode(id: e.id, name: e.person.name, kind: e.person.kind, radius: e.person.kind == .person ? r : max(small ? 12 : idea ? 15 : 13, r * (idea ? 0.85 : 1)), keys: CastEdits.ordered(e.person), times: !e.times.isEmpty ? e.times : idea ? e.person.mentions.sorted() : [e.first])
        }
    }

    // MARK: Where everything goes

    /// How many points less on each other are worth moving for.
    fileprivate static let better = 6.0

    /// Where each was, to be kept: by spelling, as shares of the width and height.
    public func saved(_ spots: [Int: CGPoint]) -> [String: CGPoint] {
        Dictionary(nodes.compactMap { n in n.keys.first.flatMap { k in spots[n.id].map { (k, $0) } } }, uniquingKeysWith: { a, _ in a })
    }

    /// Where each goes, as shares of the width and height: linked ones near each other, none on another, few lines crossing.
    /// With `before`, everything stays about where it was and only what is new finds a place.
    public func spots(in size: CGSize, before: [String: CGPoint] = [:]) -> [Int: CGPoint] {
        guard !nodes.isEmpty, size.width > 80, size.height > 80 else { return [:] }
        // One alone is in the middle.
        if nodes.count == 1 { return [nodes[0].id: CGPoint(x: 0.5, y: 0.5)] }
        let old = nodes.map { n in n.keys.lazy.compactMap { before[$0] }.first }
        var layout = MapLayout(self, in: size)
        let known = old.compactMap(\.self).count
        if known == nodes.count {
            // Nobody new: nothing moves, unless they have grown onto each other or the map is another size.
            layout.start(from: old)
            let was = layout.over(), moved = layout.part()
            // Not everything asked for always fits: what was settled for stays, unless it gets better.
            if moved < 4 || layout.over() > was - Self.better { return Dictionary(zip(nodes, old).map { ($0.id, $1!) }, uniquingKeysWith: { a, _ in a }) }
            layout.finish()
        } else if known * 2 >= nodes.count {
            layout.start(from: old)
            layout.settle(gently: true)
            layout.finish()
        } else {
            var random = MapRandom(seed: 41), best: (score: Double, layout: MapLayout)?
            for _ in 0..<(nodes.count <= 20 ? 48 : nodes.count <= 45 ? 16 : 5) {
                if Task.isCancelled { return [:] }
                layout.scatter(&random)
                layout.settle(gently: false)
                let score = layout.score()
                if best.map({ score < $0.score }) ?? true { best = (score, layout) }
                if score == 0 { break }
            }
            guard let best else { return [:] }
            layout = best.layout
            layout.finish()
        }
        if Task.isCancelled { return [:] }
        return Dictionary(nodes.indices.map { (nodes[$0].id, CGPoint(x: layout.x[$0] / size.width, y: layout.y[$0] / size.height)) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Names

    /// About how wide a name is under its node.
    public static func width(_ name: String) -> Double { min(116, Double(name.count) * 7.1 + 12) }

    /// The boxes the signs take up at these points.
    public func signs(at points: [Int: CGPoint]) -> [CGRect] {
        nodes.compactMap { n in points[n.id].map { CGRect(x: $0.x - n.radius, y: $0.y - n.radius, width: n.radius * 2, height: n.radius * 2) } }
    }

    /// The names that can be read with everything at these points, and where each goes: under its sign, inside `bounds`. `always`
    /// shows, then those in `first`, then the ones heard most, none over another's name or sign, or over what is in `clear`.
    /// A name one of `lines` would run through goes over its sign or beside it, where it is clear of everything there.
    public func named(at points: [Int: CGPoint], in bounds: CGRect, always: Int? = nil, first: Set<Int>, clear: [CGRect] = [], lines: [(from: CGPoint, to: CGPoint)] = []) -> [Int: CGRect] {
        var out: [Int: CGRect] = [:], taken = clear
        let signs = nodes.compactMap { n in points[n.id].map { (n.id, CGRect(x: $0.x - n.radius + 2, y: $0.y - n.radius + 2, width: n.radius * 2 - 4, height: n.radius * 2 - 4)) } }
        func rank(_ n: MapNode) -> Int { n.id == always ? 0 : first.contains(n.id) ? 1 : 2 }
        for n in (0...2).flatMap({ r in nodes.filter { rank($0) == r } }) {
            guard let p = points[n.id] else { continue }
            let w = Self.width(n.name), x = max(bounds.minX + 2, min(p.x - w / 2, bounds.maxX - w - 2))
            let box = CGRect(x: x, y: p.y + n.radius + 3, width: w, height: 16)
            guard n.id == always || (!taken.contains(where: box.intersects) && !signs.contains { $0.0 != n.id && $0.1.intersects(box) }) else { continue }
            out[n.id] = box
            taken.append(box)
        }
        for n in nodes {
            guard !lines.isEmpty, let p = points[n.id], let under = out[n.id], lines.contains(where: { mapCrosses($0.from, $0.to, under) }) else { continue }
            let w = under.width, r = n.radius + 3
            let others = [CGRect(x: under.minX, y: p.y - r - 16, width: w, height: 16), CGRect(x: p.x + r, y: p.y - 8, width: w, height: 16), CGRect(x: p.x - r - w, y: p.y - 8, width: w, height: 16)]
            if let free = others.first(where: { box in
                bounds.contains(box) && !clear.contains(where: box.intersects) && !signs.contains { $0.0 != n.id && $0.1.intersects(box) }
                    && !out.contains { $0.key != n.id && $0.value.intersects(box) } && !lines.contains { mapCrosses($0.from, $0.to, box) }
            }) { out[n.id] = free }
        }
        return out
    }
}

/// Where everyone was on a book's maps, kept beside the book so each opens looking as it did. One at a time, so two maps laid at
/// once do not lose each other's places.
public actor MapPlaces {
    public static let fileName = "map-places.json", seenName = "map-seen.json"
    public static let shared = MapPlaces()

    public init() {}

    /// Where each goes on the map kept under `key`. Nil, with nothing kept, when it was stopped.
    public func lay(_ map: WholeMap, in size: CGSize, folder: URL, key: String) -> [Int: CGPoint]? {
        guard !Task.isCancelled else { return nil }
        let url = folder.appending(path: Self.fileName)
        var all = (try? JSONDecoder().decode([String: [String: CGPoint]].self, from: Data(contentsOf: url))) ?? [:]
        let before = all[key] ?? [:], spots = map.spots(in: size, before: before)
        guard !Task.isCancelled else { return nil }
        // Those not showing now keep their place for when they are back.
        let now = before.merging(map.saved(spots)) { _, new in new }
        if now != before {
            all[key] = now
            try? JSONEncoder().encode(all).write(to: url, options: .atomic)
        }
        return spots
    }

    private struct Seen: Codable {
        /// Every spelling of everyone ever on it, and when it was last open.
        var names: Set<String>, at: Date
        /// Whose map it was: another one spells its people its own way.
        var source: String?
        var before: Set<String>?, beforeAt: Date?
    }

    /// The map was opened with these on it. Who was on it the last time, by their spellings, and when that was; nil the first time, and
    /// with nobody on it yet, or when another map took its place. Opened again within three hours it is still the same time.
    public func opened(with entries: [CastEntry], from source: String = "phone", now: Date = .now, folder: URL) -> (known: Set<String>, when: Date)? {
        let here = entries.filter { $0.person.kind != .idea }.reduce(into: Set<String>()) { $0.formUnion($1.person.spellings.keys) }
        guard !here.isEmpty else { return nil }
        let url = folder.appending(path: Self.seenName)
        var seen = (try? JSONDecoder().decode(Seen.self, from: Data(contentsOf: url))).flatMap { $0.source == source ? $0 : nil } ?? Seen(names: here, at: now, source: source)
        if now.timeIntervalSince(seen.at) > 3 * 3600 { (seen.before, seen.beforeAt) = (seen.names, seen.at) }
        // Back at the start, those met before are not new.
        seen.names.formUnion(here)
        seen.at = now
        try? JSONEncoder().encode(seen).write(to: url, options: .atomic)
        return seen.before.flatMap { b in seen.beforeAt.map { (b, $0) } }
    }

    /// The book's own text gave some names another spelling: whoever was met by the old one is met by the new.
    public func respelled(_ new: [String: String], folder: URL) {
        let url = folder.appending(path: Self.seenName)
        guard var seen = try? JSONDecoder().decode(Seen.self, from: Data(contentsOf: url)) else { return }
        seen.names.formUnion(seen.names.compactMap { new[$0] })
        seen.before = seen.before.map { b in b.union(b.compactMap { new[$0] }) }
        try? JSONEncoder().encode(seen).write(to: url, options: .atomic)
    }
}

/// The same numbers every time, so a map is drawn the same way twice.
struct MapRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

/// Finds the places: every two as far apart as there are links between them, then pushed until no sign or name is on another.
private struct MapLayout {
    var x: [Double], y: [Double]
    private let n: Int, width: Double, height: Double
    /// Links between every two, at most `far`.
    private var apart: [Double]
    /// `word` is how wide the word on it is, 0 without one.
    private let links: [(a: Int, b: Int, room: Double, word: Double)]
    private let radius: [Double]
    /// Half the width, and the heights above and below the middle, of each with its name.
    private let half: [Double], down: [Double]
    /// Those with no link between them at all count as this far, so groups apart still share the map.
    private static let far = 4.0, none = 2.5
    /// Each of the 300 a map can hold has its two strongest, and this leaves as many again to name.
    private static let most = 1000
    /// How far one link is, made to fit the map.
    private var step = 100.0

    init(_ map: WholeMap, in size: CGSize) {
        n = map.nodes.count
        width = size.width
        height = size.height
        x = Array(repeating: size.width / 2, count: n)
        y = Array(repeating: size.height / 2, count: n)
        let many = map.crowded, w = size.width
        radius = map.nodes.map(\.radius)
        // In a crowd only the ones heard most keep room for a name.
        half = map.nodes.enumerated().map { i, node in many && i >= 12 ? node.radius + 2 : min(w / 2 - 6, max(node.radius, WholeMap.width(node.name) / 2) + 2) }
        down = map.nodes.enumerated().map { i, node in many && i >= 12 ? node.radius + 2 : node.radius + 20 }
        let at = Dictionary(map.nodes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let r = radius
        // A map someone sent can name a link between any two: past what a book has, the strongest place everyone.
        let drawn = map.lines.filter(\.strong), most = drawn.count > Self.most ? Array(drawn.sorted { ($0.strength, $1.a, $1.b) > ($1.strength, $0.a, $0.b) }.prefix(Self.most)) : drawn
        links = most.map { l in
            let a = at[l.a]!, b = at[l.b]!
            // Either way it may be read.
            let word = l.label.map { label in (l.labels.values.map(WholeMap.width).max() ?? WholeMap.width(label)) + 16 } ?? 0
            return (a, b, word == 0 ? 0 : r[a] + r[b] + word + 6, word)
        }
        apart = Array(repeating: Self.far, count: n * n)
        var near = Array(repeating: [Int](), count: n)
        for l in links { near[l.a].append(l.b); near[l.b].append(l.a) }
        for i in 0..<n {
            var now = [i], d = 0.0
            while !now.isEmpty, d < Self.far {
                for j in now { apart[i * n + j] = d }
                d += 1
                now = Array(Set(now.flatMap { near[$0] })).filter { apart[i * n + $0] == Self.far && $0 != i }.sorted()
            }
        }
        // Which group each is in.
        var group = Array(0..<n)
        for start in 0..<n where group[start] == start {
            var now = [start]
            while let i = now.popLast() { for j in near[i] where j != start && group[j] != start { group[j] = start; now.append(j) } }
        }
        for i in 0..<n { for j in 0..<n where group[i] != group[j] { apart[i * n + j] = Self.none } }
    }

    mutating func scatter(_ random: inout MapRandom) {
        step = 100
        for i in 0..<n {
            x[i] = .random(in: 0...width, using: &random)
            y[i] = .random(in: 0...height, using: &random)
        }
    }

    /// From where they were; one that is new starts beside those it is linked to.
    mutating func start(from old: [CGPoint?]) {
        for i in 0..<n { if let p = old[i] { x[i] = p.x * width; y[i] = p.y * height } }
        for i in 0..<n where old[i] == nil {
            let near = links.compactMap { $0.a == i ? $0.b : $0.b == i ? $0.a : nil }.filter { old[$0] != nil }
            guard !near.isEmpty else { x[i] = width / 2 + Double(i); y[i] = height - 30; continue }
            let cx = near.map { x[$0] }.reduce(0, +) / Double(near.count), cy = near.map { y[$0] }.reduce(0, +) / Double(near.count)
            // Out from the middle, where there is room.
            let dx = cx - width / 2, dy = cy - height / 2, far = max(1, hypot(dx, dy))
            x[i] = cx + dx / far * 55 + Double(i % 3)
            y[i] = cy + dy / far * 55 + Double(i % 2)
        }
    }

    mutating func settle(gently: Bool) {
        guard n > 1 else { return }
        if gently {
            step = min(width, height) / 3.1
        } else {
            for _ in 0..<50 { pull(1) }
            fit()
        }
        for round in 0..<(gently ? 12 : 30) {
            if Task.isCancelled { return }
            pull(gently ? 0.06 : 0.5)
            if !gently, round < 24 { stretch() }
            for _ in 0..<3 { push(); inside() }
        }
        part()
    }

    /// Pushes until no two are on each other. How far the one that had to move most has gone.
    @discardableResult mutating func part() -> Double {
        let (wasX, wasY) = (x, y)
        for _ in 0..<240 {
            if Task.isCancelled { break }
            let moved = push()
            inside()
            if !moved { break }
        }
        return (0..<n).map { hypot(x[$0] - wasX[$0], y[$0] - wasY[$0]) }.max() ?? 0
    }

    /// Goes on pushing while it helps, so opened again there is nothing left to do.
    mutating func finish() {
        for _ in 0..<6 {
            if Task.isCancelled { return }
            var next = self
            guard next.part() >= 0.5, next.over() <= over() - WholeMap.better else { return }
            self = next
        }
    }

    /// How far they are on each other, and named links too short for their word, in points.
    func over() -> Double {
        var out = links.reduce(0) { $0 + max(0, short($1) - 0.5) }
        for i in 0..<n {
            for j in 0..<i {
                let (ox, oy) = over(i, j)
                if ox > 0.5, oy > 0.5 { out += min(ox, oy) }
            }
        }
        return out
    }

    /// How far two are on each other, across and down.
    private func over(_ i: Int, _ j: Int) -> (Double, Double) {
        let dy = y[i] - y[j]
        return (half[i] + half[j] - abs(x[i] - x[j]), (dy > 0 ? radius[i] + 3 + down[j] : down[i] + radius[j] + 3) - abs(dy))
    }

    /// How much longer a named link must be for its word: across by its width, up and down by its height and a name's.
    private func short(_ l: (a: Int, b: Int, room: Double, word: Double)) -> Double {
        guard l.word > 0 else { return 0 }
        let dx = x[l.b] - x[l.a], dy = y[l.b] - y[l.a], now = max(0.01, hypot(dx, dy))
        return radius[l.a] + radius[l.b] + 10 + abs(dx) / now * l.word + abs(dy) / now * 44 - now
    }

    /// Each towards being as far from the others as it should be.
    private mutating func pull(_ share: Double) {
        for i in 0..<n {
            var sx = 0.0, sy = 0.0, all = 0.0
            for j in 0..<n where j != i {
                let d = apart[i * n + j], w = 1 / (d * d), dx = x[i] - x[j], dy = y[i] - y[j], now = max(0.01, (dx * dx + dy * dy).squareRoot())
                sx += w * (x[j] + dx / now * d * step)
                sy += w * (y[j] + dy / now * d * step)
                all += w
            }
            x[i] += (sx / all - x[i]) * share
            y[i] += (sy / all - y[i]) * share
        }
    }

    /// The whole shape to the size of the map, and the length of a link with it.
    private mutating func fit() {
        let wide = max(1, x.max()! - x.min()!), tall = max(1, y.max()! - y.min()!)
        let fx = (width - 72) / wide, fy = (height - 76) / tall, left = x.min()!, top = y.min()!
        for i in 0..<n {
            x[i] = 36 + (x[i] - left) * fx
            y[i] = 30 + (y[i] - top) * fy
        }
        step *= min(fx, fy)
    }

    /// Out to the edges, both ways.
    private mutating func stretch() {
        func fill(_ v: inout [Double], _ to: Double, _ pad: Double) {
            let low = v.min()!, range = max(1, v.max()! - low), f = 1 + ((to - 2 * pad) / range - 1) * 0.3, mid = low + range / 2
            for i in v.indices { v[i] = to / 2 + (v[i] - mid) * f }
        }
        fill(&x, width, 36)
        fill(&y, height, 30)
    }

    /// Two on each other go apart, the shorter way. Whether any were.
    @discardableResult private mutating func push() -> Bool {
        var any = false
        for i in 1..<n {
            for j in 0..<i {
                let dx = x[i] - x[j], dy = y[i] - y[j]
                let (ox, oy) = over(i, j)
                guard ox > 0.01, oy > 0.01 else { continue }
                any = true
                if ox < oy {
                    let s = (dx < 0 ? -1 : 1) * (ox / 2 + 0.02)
                    x[i] += s
                    x[j] -= s
                } else {
                    let s = (dy < 0 ? -1 : 1) * (oy / 2 + 0.02)
                    y[i] += s
                    y[j] -= s
                }
            }
        }
        // The ends of a named link, until its word fits between them.
        for l in links where l.word > 0 {
            let dx = x[l.b] - x[l.a], dy = y[l.b] - y[l.a], now = max(0.01, hypot(dx, dy)), ux = dx / now, uy = dy / now
            let short = short(l)
            guard short > 0.5 else { continue }
            any = true
            x[l.a] -= ux * short / 2
            y[l.a] -= uy * short / 2
            x[l.b] += ux * short / 2
            y[l.b] += uy * short / 2
        }
        return any
    }

    private mutating func inside() {
        for i in 0..<n {
            x[i] = min(max(x[i], half[i] + 6), width - half[i] - 6)
            y[i] = min(max(y[i], radius[i] + 4), height - radius[i] - 23)
        }
    }

    /// Lower is better: lines that cross, lines over a sign or a name, signs and names on each other, and named links too short for their word.
    func score() -> Double {
        var out = 0.0
        for (i, l) in links.enumerated() {
            for m in links[..<i] where l.a != m.a && l.a != m.b && l.b != m.a && l.b != m.b && crosses(l.a, l.b, m.a, m.b) { out += 2 }
            for k in 0..<n where k != l.a && k != l.b {
                if gap(x[k], y[k], l.a, l.b) < radius[k] + 5 { out += 6 } else if down[k] > radius[k] + 10, gap(x[k], y[k] + radius[k] + 11, l.a, l.b) < 8 { out += 2 }
            }
            out += max(0, l.room - hypot(x[l.a] - x[l.b], y[l.a] - y[l.b])) * 0.4
        }
        // The words on named links, where they will go.
        let said = links.filter { $0.word > 0 }
        if !said.isEmpty {
            var boxes: [CGRect] = []
            for i in 0..<n {
                let r = radius[i]
                boxes.append(CGRect(x: x[i] - r, y: y[i] - r, width: r * 2, height: r * 2))
                if down[i] > r + 10 { boxes.append(CGRect(x: x[i] - half[i] + 2, y: y[i] + r + 3, width: half[i] * 2 - 4, height: 16)) }
            }
            let ends = said.map { l in (from: CGPoint(x: x[l.a], y: y[l.a]), to: CGPoint(x: x[l.b], y: y[l.b]), width: l.word) }
            let spots = mapWordSpots(ends, clear: boxes)
            for (l, p) in zip(said, spots) {
                let box = CGRect(x: p.x - l.word / 2, y: p.y - 11, width: l.word, height: 22)
                for other in boxes where other.intersects(box) { out += 10 + other.intersection(box).width * 0.2 }
            }
        }
        for i in 0..<n {
            for j in 0..<i {
                let dy = y[i] - y[j]
                if half[i] + half[j] - abs(x[i] - x[j]) > 1, (dy > 0 ? radius[i] + 3 + down[j] : down[i] + radius[j] + 3) - abs(dy) > 1 { out += 14 }
            }
        }
        return out
    }

    private func side(_ a: Int, _ b: Int, _ c: Int) -> Double { (x[b] - x[a]) * (y[c] - y[a]) - (y[b] - y[a]) * (x[c] - x[a]) }
    private func crosses(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> Bool { side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0 }

    /// How far a point is from the line between two.
    private func gap(_ px: Double, _ py: Double, _ a: Int, _ b: Int) -> Double {
        let dx = x[b] - x[a], dy = y[b] - y[a], t = min(1, max(0, ((px - x[a]) * dx + (py - y[a]) * dy) / max(0.001, dx * dx + dy * dy)))
        return hypot(px - x[a] - t * dx, py - y[a] - t * dy)
    }
}

/// The order round the middle that puts linked ones side by side and keeps lines from crossing. The first stays first, at the top.
public func mapRing(_ ids: [Int], links: [(a: Int, b: Int)]) -> [Int] {
    guard ids.count > 3, !links.isEmpty else { return ids }
    let n = ids.count
    func cost(_ ring: [Int]) -> Int {
        let at = Dictionary(ring.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let spans = links.compactMap { l in at[l.a].flatMap { a in at[l.b].map { (min(a, $0), max(a, $0)) } } }
        var out = 0
        for (i, s) in spans.enumerated() {
            let gap = min(s.1 - s.0, n - s.1 + s.0)
            out += (gap - 1) * (gap - 1) * 2
            for t in spans[..<i] where (s.0 < t.0 && t.0 < s.1 && s.1 < t.1) || (t.0 < s.0 && s.0 < t.1 && t.1 < s.1) { out += 1 }
        }
        return out
    }
    var ring = ids, least = cost(ids), better = true
    while better {
        better = false
        for i in 1..<n {
            for j in 1..<n where j != i {
                // Moved, and swapped: each finds what the other misses.
                var moved = ring
                moved.insert(moved.remove(at: i), at: j)
                var swapped = ring
                swapped.swapAt(i, j)
                for next in [moved, swapped] {
                    let c = cost(next)
                    if c < least { (ring, least, better) = (next, c, true) }
                }
            }
        }
    }
    return ring
}

/// Where the word on each named link goes: along its line, near the middle, off the names and signs in `clear` and off the other words.
public func mapWordSpots(_ links: [(from: CGPoint, to: CGPoint, width: Double)], clear: [CGRect]) -> [CGPoint] {
    var taken: [CGRect] = []
    // Past a few hundred there is no room left for another word.
    return links.prefix(200).map { l in
        var best = (spot: CGPoint.zero, box: CGRect.zero, over: Double.infinity)
        for t in [0.5, 0.56, 0.44, 0.62, 0.38, 0.68, 0.32, 0.74, 0.26] {
            let p = CGPoint(x: l.from.x + (l.to.x - l.from.x) * t, y: l.from.y + (l.to.y - l.from.y) * t), box = CGRect(x: p.x - l.width / 2, y: p.y - 11, width: l.width, height: 22)
            // On another word is worse than on a name.
            func over(_ boxes: [CGRect]) -> Double { boxes.reduce(0) { let i = $1.intersection(box); return i.isNull ? $0 : $0 + i.width * i.height } }
            let now = over(taken) * 4 + over(clear)
            if now < best.over { best = (p, box, now) }
            if now == 0 { break }
        }
        taken.append(best.box)
        return best.spot
    }
}
