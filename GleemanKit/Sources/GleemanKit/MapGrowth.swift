import CoreGraphics
import Foundation

/// How strong a line is drawn, 0 to 1: how much two are together beside the closest pair on the map. Until some pair has shared a dozen
/// scenes nothing is drawn at its strongest.
public func mapWeight(_ strength: Double, most: Double) -> Double {
    most > 0 ? min(1, max(0, strength / most)) * min(1, most / 4) : 0
}

/// Whether a line between two points runs through a box.
public func mapCrosses(_ a: CGPoint, _ b: CGPoint, _ box: CGRect) -> Bool {
    let (left, right, top, bottom) = (box.minX, box.maxX, box.minY, box.maxY)
    // Asked of every name and line of a large map: most are nowhere near.
    if max(a.x, b.x) <= left || min(a.x, b.x) >= right || max(a.y, b.y) <= top || min(a.y, b.y) >= bottom { return false }
    var from = 0.0, to = 1.0
    func cut(_ start: Double, _ by: Double, _ low: Double, _ high: Double) {
        guard abs(by) >= 0.0001 else { return }
        let one = (low - start) / by, two = (high - start) / by
        from = max(from, min(one, two))
        to = min(to, max(one, two))
    }
    cut(a.x, b.x - a.x, left, right)
    cut(a.y, b.y - a.y, top, bottom)
    return from < to
}

/// The whole map as it was further back.
public struct MapEarlier: Sendable {
    /// Who had come in.
    public var present: Set<Int>
    /// The links there were, as strong as they were.
    public var lines: [MapLine]
    /// How big each was.
    public var radius: [Int: Double]
    /// The last to have come in.
    public var latest: Int?
}

extension WholeMap {
    /// When each came in, the first first.
    public var comings: [(id: Int, at: Double)] {
        nodes.compactMap { n in n.times.first.map { (n.id, $0) } }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// Who was on it at `t`, and what they shared by then. Only what this map holds: nothing of what is further on.
    public func at(_ t: Double) -> MapEarlier {
        func heard(_ times: [Double]) -> Int {
            var lo = 0, hi = times.count
            while lo < hi { let mid = (lo + hi) / 2; if times[mid] <= t { lo = mid + 1 } else { hi = mid } }
            return lo
        }
        var present = Set<Int>(), radius: [Int: Double] = [:]
        for n in nodes {
            let count = heard(n.times)
            guard count > 0 else { continue }
            present.insert(n.id)
            radius[n.id] = count == n.times.count ? n.radius : min(n.radius, least) + max(0, n.radius - least) * (Double(count) / Double(n.times.count)).squareRoot()
        }
        let there = lines.compactMap { l -> MapLine? in
            guard present.contains(l.a), present.contains(l.b) else { return nil }
            let count = heard(l.times)
            // From the second scene, as on the map itself; one the listener named, or an idea's only moment, needs no second.
            guard l.label != nil || count >= min(2, l.times.count) else { return nil }
            guard count < l.times.count else { return l }
            var now = l
            // Two ideas share no more moments than the one with fewer has.
            now.scenes = min(count, l.scenes)
            now.strength = l.strength * Double(count) / Double(l.times.count)
            return now
        }
        return MapEarlier(present: present, lines: there, radius: radius, latest: nodes.compactMap { n in n.times.first.flatMap { $0 <= t ? (at: $0, id: n.id) : nil } }.max { ($0.at, $0.id) < ($1.at, $1.id) }?.id)
    }

    /// Those who belong together, by the links drawn: the group each is in, the one with whoever was heard most first. Nobody without a link is in one.
    public var groups: [Int: Int] {
        // Each on their own, then the two groups joined that gain most by it, while any do.
        let drawn = lines.filter(\.strong), all = drawn.reduce(0) { $0 + max($1.strength, 0.3) }
        guard all > 0 else { return [:] }
        var between: [Int: [Int: Double]] = [:], share: [Int: Double] = [:], of: [Int: Int] = [:]
        for l in drawn {
            let w = max(l.strength, 0.3) / (2 * all)
            between[l.a, default: [:]][l.b, default: 0] += w
            between[l.b, default: [:]][l.a, default: 0] += w
            share[l.a, default: 0] += w
            share[l.b, default: 0] += w
            (of[l.a], of[l.b]) = (l.a, l.b)
        }
        while true {
            var best = (gain: 0.000001, a: 0, b: 0), found = false
            // In a fixed order, so the same book always has the same colours.
            for a in between.keys.sorted() {
                for (b, w) in between[a]! where a < b {
                    let gain = 2 * (w - share[a]! * share[b]!)
                    if gain > best.gain || found && gain == best.gain && (a, b) < (best.a, best.b) { (best, found) = ((gain, a, b), true) }
                }
            }
            guard found else { break }
            let (a, b) = (best.a, best.b)
            for (c, w) in between.removeValue(forKey: b)! {
                between[c]?[b] = nil
                guard c != a else { continue }
                between[a]![c, default: 0] += w
                between[c]![a, default: 0] += w
            }
            share[a]! += share.removeValue(forKey: b)!
            for (id, g) in of where g == b { of[id] = a }
        }
        // Two on their own go with the group they are linked to most.
        for pair in Dictionary(grouping: of.keys, by: { of[$0]! }).filter({ $0.value.count == 2 }).keys.sorted() {
            guard of.values.count(where: { $0 == pair }) == 2, let to = between[pair]?.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { continue }
            for (id, g) in of where g == pair { of[id] = to }
            for (c, w) in between.removeValue(forKey: pair)! {
                between[c]?[pair] = nil
                if c != to {
                    between[to]?[c, default: 0] += w
                    between[c]?[to, default: 0] += w
                }
            }
        }
        // The nodes are in order of how much they were heard.
        var place: [Int: Int] = [:], out: [Int: Int] = [:]
        for n in nodes {
            guard let g = of[n.id] else { continue }
            if place[g] == nil { place[g] = place.count }
            out[n.id] = place[g]
        }
        return out
    }
}

/// "since yesterday", "since Friday", "since 1 December".
public func sinceWords(_ then: Date, now: Date = .now, locale: Locale = Locale(languageCode: .english, languageRegion: Locale.current.region), calendar: Calendar = .current) -> String {
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: then), to: calendar.startOfDay(for: now)).day ?? 0
    if days < 1 { return "since earlier today" }
    if days == 1 { return "since yesterday" }
    let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    return "since \(then.formatted(days < 7 ? style.weekday(.wide) : style.day().month(.wide)))"
}

/// "A", "A and B", "A, B and C", "A, B and 4 more".
public func namesInWords(_ names: [String]) -> String {
    switch names.count {
    case 0: ""
    case 1: names[0]
    case 2: "\(names[0]) and \(names[1])"
    case 3: "\(names[0]), \(names[1]) and \(names[2])"
    default: "\(names[0]), \(names[1]) and \(names.count - 2) more"
    }
}

/// A colour's hue, and how much of it there is, 0 to 1.
private func hue(_ c: (red: Double, green: Double, blue: Double)) -> (hue: Double, much: Double) {
    let high = max(c.red, c.green, c.blue), low = min(c.red, c.green, c.blue), range = high - low
    guard high > 0, range > 0.001 else { return (0, 0) }
    let h = high == c.red ? (c.green - c.blue) / range : high == c.green ? 2 + (c.blue - c.red) / range : 4 + (c.red - c.green) / range
    return ((h / 6 + 1).truncatingRemainder(dividingBy: 1), range / high)
}

private func apart(_ a: Double, _ b: Double) -> Double { let d = abs(a - b); return min(d, 1 - d) }

/// The colour a cover has most of that is not its first: the average of its largest patch of another hue. Nil where there is next to none.
public func mapSecond(_ pixels: [(red: Double, green: Double, blue: Double)], tone: (red: Double, green: Double, blue: Double)) -> (red: Double, green: Double, blue: Double)? {
    let first = hue(tone)
    var patches = [(n: Int, red: Double, green: Double, blue: Double)](repeating: (0, 0, 0, 0), count: 12)
    for p in pixels {
        let h = hue(p)
        // Too grey or too dark to be seen as a colour.
        guard h.much > 0.2, max(p.red, p.green, p.blue) > 0.25, first.much < 0.05 || apart(h.hue, first.hue) > 0.12 else { continue }
        let i = Int((h.hue * 12).rounded()) % 12
        patches[i] = (patches[i].n + 1, patches[i].red + p.red, patches[i].green + p.green, patches[i].blue + p.blue)
    }
    guard let most = patches.max(by: { $0.n < $1.n }), most.n > 0, Double(most.n) >= Double(pixels.count) * 0.015 else { return nil }
    let n = Double(most.n)
    return (most.red / n, most.green / n, most.blue / n)
}

/// The colours of a book's map, for up to four groups: each a hue and how much of it, 0 to 1. The first two are the cover's own; the rest, and the second
/// where it has only one, are quiet neighbours of them. A cover without colour gives none.
public func mapHues(tone: (red: Double, green: Double, blue: Double), second: (red: Double, green: Double, blue: Double)?) -> [(hue: Double, much: Double)] {
    let first = hue(tone)
    var out = [first]
    if let second { out.append(hue(second)) }
    for step in [0.14, -0.14, 0.28, -0.28, 0.42] where out.count < 4 {
        let next = (first.hue + step + 1).truncatingRemainder(dividingBy: 1)
        if out.allSatisfy({ apart($0.hue, next) > 0.08 }) { out.append((next, first.much * 0.55)) }
    }
    while out.count < 4 { out.append((first.hue, first.much * 0.3)) }
    return out
}

/// Along the bar from one coming in to the next, or back: exactly where they came in. Nil at the listener's place.
public func mapStep(_ comings: [Double], from now: Double?, place: Double, on: Bool) -> Double? {
    if on { return now.flatMap { n in comings.first { $0 > n && $0 < place } } }
    return comings.last { $0 < now ?? place } ?? 0
}

/// Which group each belongs to, whoever shows: those of the map as it opens, and everyone else in that of whoever they are most with.
public func mapGroups(_ entries: [CastEntry], place: Double, known: Set<String>) -> [Int: Int] {
    var out = WholeMap(entries, kind: nil, everyone: false, place: place, known: known).groups
    let strength = { (o: CastLinked) in Double(o.scenes) / (o.moments == nil ? 3 : 1) }
    // Those linked to them first, then those linked to these, a step at a time. Each step looks only at who is linked to the last, as a map someone sent can be a very long chain.
    let left = entries.filter { out[$0.id] == nil && !$0.linked.isEmpty }
    var near: [Int: [Int]] = [:], last = Array(out.keys)
    for (i, e) in left.enumerated() { for o in e.linked { near[o.id, default: []].append(i) } }
    while !last.isEmpty, !Task.isCancelled {
        let found = Set(last.flatMap { near[$0] ?? [] }).compactMap { i -> (Int, Int)? in
            guard out[left[i].id] == nil else { return nil }
            return left[i].linked.filter { out[$0.id] != nil }.max { (strength($0), $1.id) < (strength($1), $0.id) }.map { (left[i].id, out[$0.id]!) }
        }
        for (id, g) in found { out[id] = g }
        last = found.map(\.0)
    }
    return out
}

/// The most any two in the book are together, which every line on its maps is drawn beside.
public func mapClosest(_ entries: [CastEntry]) -> Double {
    entries.reduce(0) { most, e in e.linked.reduce(most) { max($0, Double($1.scenes) / ($1.moments == nil ? 3 : 1)) } }
}

/// Those not on the map before, when these were the spellings of everyone who was: each spelling belongs to whoever is called by it most,
/// and one with none of them is new. By name and not by place, as the words of a book are not made in order. What the listener keeps by
/// hand, or typed as in `own`, is no news to them.
public func mapFresh(_ entries: [CastEntry], known: Set<String>, own: Set<String> = []) -> Set<Int> {
    var most: [String: (count: Int, id: Int)] = [:]
    for e in entries.sorted(by: { $0.id < $1.id }) where e.person.kind != .idea {
        for (spelling, n) in e.person.spellings where known.contains(spelling) && n > most[spelling]?.count ?? -1 { most[spelling] = (n, e.id) }
    }
    let met = Set(most.values.map(\.id))
    return Set(entries.filter { $0.person.kind != .idea && $0.person.kept.isEmpty && !met.contains($0.id) && own.isDisjoint(with: $0.person.spellings.keys) }.map(\.id))
}

/// How large the signs round one in the middle are drawn, 1 as they are meant: smaller where half the height is so little that the one at
/// the top would hide its own line. Never too small for a finger.
public func mapRingScale(half: Double) -> Double {
    // The middle is 38 from its centre to its edge, the others 29, and a name takes 23: 18 is left for the line.
    min(1, max(44.0 / 58, (half - 23 - 18) / (38 + 29 + 29)))
}
