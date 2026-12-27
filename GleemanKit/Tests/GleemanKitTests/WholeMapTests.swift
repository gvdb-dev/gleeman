import CoreGraphics
import Foundation
import Testing
@testable import GleemanKit

/// The map of the whole book so far: who shows, which links are drawn, and where everything goes.
struct WholeMapTests {
    private func entry(_ id: Int, _ name: String, _ count: Int, _ kind: MapKind = .person, kept: Bool = false) -> CastEntry {
        var p = Person(id: id, name: name, spellings: [name: count], mentions: [], narrator: false, narrated: [])
        p.kind = kind
        if kept { p.kept = [CastKept(at: 1, spelling: name)] }
        return CastEntry(person: p, count: count, first: 0, last: 0, often: [], passages: [], spellings: [])
    }

    /// Links both ways, as the book map has them.
    private func join(_ all: inout [CastEntry], _ a: Int, _ b: Int, _ n: Int, _ label: String? = nil, moments: Int? = nil) {
        let i = all.firstIndex { $0.id == a }!, j = all.firstIndex { $0.id == b }!
        all[i].linked.append(CastLinked(id: b, name: all[j].person.name, scenes: n, label: label, mine: label != nil, moments: moments))
        all[j].linked.append(CastLinked(id: a, name: all[i].person.name, scenes: n, label: label.map { "other side of " + $0 }, moments: moments))
    }

    /// A book of `n`, the first heard most, each linked to some before it.
    private func book(_ n: Int, seed: UInt64 = 7) -> [CastEntry] {
        var random = MapRandom(seed: seed), all = (0..<n).map { entry($0, "Person \($0)", max(1, 300 / ($0 + 1))) }
        for i in 1..<n { for j in Set((0..<3).map { _ in Int(random.next() % UInt64(i)) }).sorted() { join(&all, j, i, 2 + Int(random.next() % 9)) } }
        return all
    }

    private let size = CGSize(width: 400, height: 520)

    // MARK: Who shows

    @Test func theOnesHeardMostShowAndAllThatWasKept() {
        var all = book(40)
        all.append(entry(90, "The harbour", 1, .place, kept: true))
        all.append(entry(91, "Hale", 1, kept: true))
        all.append(entry(-1, "Debt", 1, .idea))
        let map = WholeMap(all, kind: nil, everyone: false)
        let ids = Set(map.nodes.map(\.id))
        #expect(map.nodes.count == 16 && map.total == 43 && ids.isSuperset(of: [90, 91, -1]) && ids.isSuperset(of: 0..<13))
    }

    /// Someone the app found who is linked to no one is in the list, not adrift on the map.
    @Test func thoseLinkedToNobodyAreLeftToTheList() {
        var all = [entry(1, "A", 9), entry(2, "B", 8), entry(3, "Adrift", 30)]
        join(&all, 1, 2, 4)
        #expect(WholeMap(all, kind: nil, everyone: false).nodes.map(\.id) == [1, 2])
        let map = WholeMap(all, kind: nil, everyone: true)
        #expect(map.nodes.map(\.id) == [1, 2] && map.total == 3)
        #expect(WholeMap([], kind: nil, everyone: false).nodes.isEmpty)
    }

    @Test func oneKindOnItsOwn() {
        var all = book(5)
        all += [entry(-1, "Debt", 3, .idea), entry(-2, "Loss", 2, .idea)]
        join(&all, -1, -2, 2, moments: 3)
        join(&all, -1, 0, 2, moments: 3)
        let map = WholeMap(all, kind: .idea, everyone: false)
        #expect(map.nodes.map(\.id) == [-1, -2] && map.lines.count == 1 && map.total == 2)
    }

    // MARK: Which links

    /// Each one's two strongest links, and every link the listener named.
    @Test func linksAreThinnedButNamedOnesStay() {
        var all = (1...6).map { entry($0, "P\($0)", 10) }
        for a in 1...5 { for b in (a + 1)...6 { join(&all, a, b, a == 1 ? 20 - b : 20 - a * 2 - b, a == 5 ? "cousin" : nil) } }
        let map = WholeMap(all, kind: nil, everyone: false), drawn = map.lines.filter(\.strong)
        #expect(map.lines.count == 15 && drawn.count < 12)
        for id in 1...6 { #expect(drawn.filter { $0.joins(id) }.count >= 2) }
        #expect(drawn.contains { $0.joins(5) && $0.joins(6) && $0.label == "cousin" })
    }

    /// A moment shared counts for as much as three scenes.
    @Test func anIdeasLinksCompeteFairly() {
        var all = [entry(1, "A", 9), entry(2, "B", 9), entry(3, "C", 9), entry(-1, "Debt", 4, .idea)]
        join(&all, 1, 2, 8)
        join(&all, 1, 3, 7)
        join(&all, 1, -1, 4, moments: 4)
        let line = WholeMap(all, kind: nil, everyone: false).lines.first { $0.joins(-1) }
        #expect(line?.strength == 4 && WholeMap(all, kind: nil, everyone: false).lines.first { $0.joins(2) }?.strength == 8.0 / 3)
    }

    // MARK: Where

    private func clashes(_ map: WholeMap, _ spots: [Int: CGPoint]) -> Int {
        var n = 0
        for (i, a) in map.nodes.enumerated() {
            for b in map.nodes[..<i] {
                let p = spots[a.id]!, q = spots[b.id]!
                if hypot((p.x - q.x) * size.width, (p.y - q.y) * size.height) < a.radius + b.radius { n += 1 }
            }
        }
        return n
    }

    @Test(arguments: [1, 2, 3, 16, 30, 60]) func nothingIsOnTopOfAnythingOrOffTheEdge(n: Int) {
        let all = n == 1 ? [entry(0, "Debt", 1, .idea)] : book(n), map = WholeMap(all, kind: nil, everyone: true), spots = map.spots(in: size)
        #expect(spots.count == n && clashes(map, spots) == 0)
        for node in map.nodes {
            let p = spots[node.id]!
            #expect(p.x * size.width >= node.radius && p.x * size.width <= size.width - node.radius && p.y * size.height >= node.radius && p.y * size.height <= size.height - node.radius)
        }
    }

    /// A long cast fills the middle and does not line up along the walls.
    @Test func aCrowdDoesNotLineTheWalls() {
        let map = WholeMap(book(95), kind: nil, everyone: true), spots = map.spots(in: size)
        let atWall = map.nodes.filter { n in
            let p = spots[n.id]!, x = p.x * size.width, y = p.y * size.height
            return x < n.radius + 8 || x > size.width - n.radius - 8 || y < n.radius + 8 || y > size.height - n.radius - 26
        }
        #expect(clashes(map, spots) == 0 && atWall.count < 25)
    }

    /// Two groups with no link between them share the map, with no great gap between.
    @Test func groupsApartStayNear() {
        var all = (0..<14).map { entry($0, "Person \($0)", 40 - $0) }
        for i in 1..<7 { join(&all, i > 4 ? i - 4 : 0, i, 5); join(&all, i > 4 ? i + 3 : 7, 7 + i, 5) }
        let map = WholeMap(all, kind: nil, everyone: false), spots = map.spots(in: size)
        func gap(_ v: [Double]) -> Double { zip(v.sorted(), v.sorted().dropFirst()).map { $1 - $0 }.max()! }
        #expect(clashes(map, spots) == 0 && gap(spots.values.map { $0.y * size.height }) < 130 && gap(spots.values.map { $0.x * size.width }) < 130)
    }

    @Test func theSameBookIsDrawnTheSameWay() {
        let map = WholeMap(book(16), kind: nil, everyone: false)
        #expect(map.spots(in: size) == map.spots(in: size))
    }

    /// A little more of the book leaves the map nearly as it was.
    @Test func everythingStaysWhereItWas() {
        var all = book(14)
        let first = WholeMap(all, kind: nil, everyone: false), old = first.spots(in: size), before = first.saved(old)
        all.append(entry(50, "New", 6))
        join(&all, 50, 3, 5)
        all[0].count += 12
        let map = WholeMap(all, kind: nil, everyone: false), now = map.spots(in: size, before: before)
        let moves = first.nodes.map { hypot((now[$0.id]!.x - old[$0.id]!.x) * size.width, (now[$0.id]!.y - old[$0.id]!.y) * size.height) }.sorted()
        #expect(now.count == 15 && clashes(map, now) == 0)
        #expect(moves[moves.count / 2] < 25 && moves.last! < 90)
        // Opened again with nothing new, nothing moves at all.
        #expect(first.spots(in: size, before: before) == old)
        // On a smaller map they are about where they were, and still not on each other.
        let small = CGSize(width: 340, height: 430), there = first.spots(in: small, before: before)
        #expect(first.nodes.allSatisfy { a in first.nodes.allSatisfy { b in a.id == b.id || hypot((there[a.id]!.x - there[b.id]!.x) * 340, (there[a.id]!.y - there[b.id]!.y) * 430) >= a.radius + b.radius } })
    }

    /// The same one by another spelling of theirs.
    @Test func placesAreKeptBySpelling() {
        var all = book(4)
        let map = WholeMap(all, kind: nil, everyone: false), spots = map.spots(in: size), saved = map.saved(spots)
        all[1].person.spellings["Their full name"] = 999
        all[1].person.name = "Their full name"
        let again = WholeMap(all, kind: nil, everyone: false)
        #expect(hypot(again.spots(in: size, before: saved)[1]!.x - spots[1]!.x, again.spots(in: size, before: saved)[1]!.y - spots[1]!.y) < 0.12)
    }

    /// Opened again with nothing new, also a long cast is exactly as it was.
    @Test(arguments: [60, 120, 150]) func aLongCastDoesNotDrift(n: Int) {
        let map = WholeMap(book(n), kind: nil, everyone: true), spots = map.spots(in: size)
        #expect(map.spots(in: size, before: map.saved(spots)) == spots)
    }

    /// Kept further on than the place: heard here once, they are not among those kept here.
    @Test func whatWasKeptLaterDoesNotCountBefore() {
        var all = book(40)
        all[39].person.kept = [CastKept(at: 900, spelling: "Person 39")]
        #expect(WholeMap(all, kind: nil, everyone: false, place: 1000).nodes.contains { $0.id == 39 })
        #expect(!WholeMap(all, kind: nil, everyone: false, place: 500).nodes.contains { $0.id == 39 })
    }

    // MARK: From the second review

    /// With someone tapped, the word on a named link reads from their side; with nobody, from the side it was said of.
    @Test func aNamedLinkReadsFromTheOneTapped() {
        var all = [entry(1, "Ada", 9), entry(2, "Ben", 8)]
        join(&all, 1, 2, 4, "parent of")
        let line = WholeMap(all, kind: nil, everyone: false).lines[0]
        #expect(line.word(from: 1) == "parent of" && line.word(from: 2) == "other side of parent of" && line.word(from: nil) == "parent of")
    }

    /// Kept in another part of a book taken apart: kept here too.
    @Test func keptInAnotherPartCountsAsKept() {
        let all = book(40) + [entry(90, "Hale", 1)]
        #expect(!WholeMap(all, kind: nil, everyone: true).nodes.contains { $0.id == 90 })
        #expect(WholeMap(all, kind: nil, everyone: false, known: ["Hale"]).nodes.contains { $0.id == 90 })
    }

    /// The fewer fit at full size, the sooner they are drawn small: no sign is on another on a small phone either.
    @Test(arguments: [(375.0, 330.0), (375, 400), (393, 470), (400, 520)]) func signsFitOnSmallerPhones(wide: Double, tall: Double) {
        let here = CGSize(width: wide, height: tall)
        for n in [16, 18, 20, 22, 24, 25, 40] {
            for seed in 1...4 {
                let map = WholeMap(book(n, seed: UInt64(seed)), kind: nil, everyone: true, size: here), spots = map.spots(in: here)
                var on = 0
                for (i, a) in map.nodes.enumerated() { for b in map.nodes[..<i] where hypot((spots[a.id]!.x - spots[b.id]!.x) * wide, (spots[a.id]!.y - spots[b.id]!.y) * tall) < a.radius + b.radius - 1 { on += 1 } }
                #expect(on == 0, "\(n) at \(wide) by \(tall), seed \(seed)")
            }
        }
        #expect(!WholeMap(book(16), kind: nil, everyone: true, size: here).crowded)
    }

    /// One alone is in the middle, and stays there.
    @Test func oneAloneIsInTheMiddle() {
        let map = WholeMap([entry(1, "The harbour at night", 1, .place, kept: true)], kind: nil, everyone: false), spots = map.spots(in: size)
        #expect(abs(spots[1]!.x - 0.5) < 0.01 && abs(spots[1]!.y - 0.5) < 0.1)
        #expect(map.spots(in: size, before: map.saved(spots)) == spots)
    }

    /// Named links ask for room that is not always there: what was settled for stays.
    @Test(arguments: 1...6) func namedLinksDoNotMakeTheMapMove(seed: Int) {
        for (n, labels, here) in [(60, 20, CGSize(width: 393, height: 470)), (60, 20, CGSize(width: 375, height: 400)), (16, 8, CGSize(width: 375, height: 400))] {
            var random = MapRandom(seed: UInt64(seed)), all = (0..<n).map { entry($0, "Person Name\($0)", max(1, 300 / ($0 + 1))) }, there: Set<[Int]> = []
            for k in 0..<labels {
                let b = 1 + Int(random.next() % UInt64(n - 1)), a = Int(random.next() % UInt64(b))
                if there.insert([a, b]).inserted { join(&all, a, b, 3, ["fears", "lives in", "brother of", "married to", "works for"][k % 5]) }
            }
            for i in 1..<n { for j in Set((0..<3).map { _ in Int(random.next() % UInt64(i)) }).sorted() where there.insert([j, i]).inserted { join(&all, j, i, 2 + Int(random.next() % 9)) } }
            let map = WholeMap(all, kind: nil, everyone: true, size: here), spots = map.spots(in: here)
            #expect(map.spots(in: here, before: map.saved(spots)) == spots, "\(n) at \(here)")
        }
    }

    /// The ones heard most linked only to some heard little: they show, not an empty map.
    @Test func anEmptyMapIsNeverShownWhenThereAreLinks() {
        var all = (0..<40).map { entry($0, "P\($0)", 100 - $0) }
        for i in 0..<20 { join(&all, i, i + 20, 3) }
        #expect(WholeMap(all, kind: nil, everyone: false).nodes.count == 40)
    }

    /// Those not showing this time are where they were when they are back.
    @Test func oneAwayForAWhileComesBackToItsPlace() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), places = MapPlaces()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let whole = WholeMap(book(12), kind: nil, everyone: true), less = WholeMap(book(11), kind: nil, everyone: true)
        let first = await places.lay(whole, in: size, folder: folder, key: "all")
        _ = await places.lay(less, in: size, folder: folder, key: "all")
        let back = await places.lay(whole, in: size, folder: folder, key: "all")
        #expect(hypot((back![11]!.x - first![11]!.x) * 400, (back![11]!.y - first![11]!.y) * 520) < 1)
    }

    @Test func theMapSaysWhatItHolds() {
        var all = book(4)
        #expect(!WholeMap(all, kind: nil, everyone: false).hasKept && WholeMap(all, kind: nil, everyone: false).allLinked)
        all.append(entry(9, "Debt", 1, .idea))
        #expect(WholeMap(all, kind: nil, everyone: false).hasKept && !WholeMap(all, kind: nil, everyone: false).allLinked)
    }

    /// The one tapped always has its name, though it is over another; nobody else's name is ever on a sign.
    @Test func theOneTappedAlwaysHasItsName() {
        let map = WholeMap(book(3), kind: nil, everyone: true)
        let on = [0: CGPoint(x: 200, y: 200), 1: CGPoint(x: 200, y: 232), 2: CGPoint(x: 60, y: 60)], all = CGRect(x: 0, y: 0, width: 400, height: 520)
        #expect(map.named(at: on, in: all, first: [])[0] == nil)
        #expect(map.named(at: on, in: all, always: 0, first: [])[0] != nil)
    }

    /// The ends of a named link are far enough apart for its word.
    @Test func aNamedLinkHasRoomForItsWord() {
        var all = [entry(1, "Ada", 9), entry(2, "Ben", 8), entry(3, "Cy", 7)]
        join(&all, 1, 2, 4, "was once married to")
        join(&all, 2, 3, 4)
        let map = WholeMap(all, kind: nil, everyone: false), old = [1: CGPoint(x: 0.4, y: 0.5), 2: CGPoint(x: 0.52, y: 0.5), 3: CGPoint(x: 0.52, y: 0.8)]
        let spots = map.spots(in: size, before: map.saved(old))
        let gap = hypot((spots[1]!.x - spots[2]!.x) * 400, (spots[1]!.y - spots[2]!.y) * 520)
        #expect(gap > map.nodes[0].radius + map.nodes[1].radius + 40)
    }

    // MARK: Kept places

    /// Two maps of a book laid at once both keep their places; a damaged file is begun again; a stopped layout keeps nothing.
    @Test func placesAreKeptForEachMap() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), places = MapPlaces()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("not a map".utf8).write(to: folder.appending(path: MapPlaces.fileName))
        let few = WholeMap(book(30), kind: nil, everyone: false), all = WholeMap(book(30), kind: nil, everyone: true)
        async let one = places.lay(few, in: size, folder: folder, key: "all"), two = places.lay(all, in: size, folder: folder, key: "all everyone")
        let (a, b) = await (one, two)
        let again = MapPlaces()
        #expect(a != nil && b != nil)
        #expect(await again.lay(few, in: size, folder: folder, key: "all") == a)
        #expect(await again.lay(all, in: size, folder: folder, key: "all everyone") == b)
        let (more, size) = (WholeMap(book(50), kind: nil, everyone: true), size)
        let stopped = Task { while !Task.isCancelled { await Task.yield() }; return await places.lay(more, in: size, folder: folder, key: "stopped") }
        stopped.cancel()
        #expect(await stopped.value == nil)
        #expect(try !String(contentsOf: folder.appending(path: MapPlaces.fileName), encoding: .utf8).contains("stopped"))
    }

    // MARK: Names

    @Test func namesNeverRunIntoEachOther() {
        let map = WholeMap(book(60), kind: nil, everyone: true), spots = map.spots(in: size)
        func at(_ zoom: Double) -> [Int: CGPoint] { spots.mapValues { CGPoint(x: $0.x * size.width * zoom, y: $0.y * size.height * zoom) } }
        for zoom in [1.0, 3.0] {
            let all = CGRect(x: 0, y: 0, width: size.width * zoom, height: size.height * zoom), shown = Array(map.named(at: at(zoom), in: all, first: []))
            for (i, a) in shown.enumerated() {
                // Whole, inside the map, also beside its edge.
                #expect(a.value.minX >= 0 && a.value.maxX <= all.maxX && a.value.maxY <= all.maxY)
                for b in shown[..<i] { #expect(!a.value.intersects(b.value)) }
            }
        }
        let near = map.named(at: at(1), in: CGRect(origin: .zero, size: size), first: [])
        let far = map.named(at: at(3), in: CGRect(x: 0, y: 0, width: size.width * 3, height: size.height * 3), first: [])
        #expect(near.count >= 8 && far.count > near.count)
        // Nor over a word on a link.
        let word = near.values.first!
        #expect(!map.named(at: at(1), in: CGRect(origin: .zero, size: size), first: [], clear: [word]).values.contains { $0.intersects(word) })
        // The one tapped always says who they are, and those linked to them do where there is room.
        let some = Set(map.nodes.suffix(30).map(\.id)), lit = map.named(at: at(1), in: CGRect(origin: .zero, size: size), always: 59, first: some), boxes = Array(lit)
        #expect(lit[59] != nil && lit.keys.filter(some.contains).count > near.keys.filter(some.contains).count)
        for (i, a) in boxes.enumerated() { for b in boxes[..<i] { #expect(!a.value.intersects(b.value)) } }
    }

    // MARK: One in the middle

    /// Those round the middle are placed so linked ones are side by side. The first stays at the top.
    @Test func linkedOnesSitSideBySide() {
        let ring = mapRing([1, 2, 3, 4, 5, 6], links: [(1, 4), (4, 2), (2, 6)])
        #expect(ring.first == 1 && Set(ring) == [1, 2, 3, 4, 5, 6])
        func gap(_ a: Int, _ b: Int) -> Int { let d = abs(ring.firstIndex(of: a)! - ring.firstIndex(of: b)!); return min(d, 6 - d) }
        #expect(gap(1, 4) == 1 && gap(4, 2) == 1 && gap(2, 6) == 1)
        #expect(mapRing([], links: []).isEmpty && mapRing([3], links: []) == [3])
    }

    // MARK: The words on links

    /// The layout leaves room for the words, whoever the link is between.
    @Test(arguments: [UInt64(1), 2, 3, 4, 5, 6]) func theLayoutLeavesRoomForWords(seed: UInt64) {
        var all = book(12, seed: seed)
        join(&all, 2, 9, 1, "fears")
        join(&all, 5, 11, 1, "lives in")
        let map = WholeMap(all, kind: nil, everyone: false), points = map.spots(in: size).mapValues { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let names = map.named(at: points, in: CGRect(origin: .zero, size: size), first: []), said = map.lines.filter { $0.label != nil }
        let spots = mapWordSpots(said.map { (points[$0.a]!, points[$0.b]!, WholeMap.width($0.label!) + 16) }, clear: map.signs(at: points) + names.values)
        for (l, p) in zip(said, spots) {
            let w = WholeMap.width(l.label!) + 16, box = CGRect(x: p.x - w / 2, y: p.y - 11, width: w, height: 22)
            #expect(!names.values.contains { $0.insetBy(dx: 3, dy: 3).intersects(box) } && !map.signs(at: points).contains { $0.insetBy(dx: 4, dy: 4).intersects(box) })
        }
    }

    /// Two named links out of one, close together: their words are kept off each other and off the names.
    @Test func wordsOnLinksDoNotTouch() {
        let from = CGPoint(x: 200, y: 300), links = [(from: from, to: CGPoint(x: 170, y: 100), width: 70.0), (from: from, to: CGPoint(x: 230, y: 100), width: 70.0)]
        let name = CGRect(x: 120, y: 170, width: 80, height: 16), spots = mapWordSpots(links, clear: [name])
        let boxes = spots.map { CGRect(x: $0.x - 35, y: $0.y - 11, width: 70, height: 22) }
        #expect(spots.count == 2 && !boxes[0].intersects(boxes[1]) && boxes.allSatisfy { !$0.intersects(name) })
        // With room, in the middle of its line.
        #expect(mapWordSpots([links[0]], clear: []) == [CGPoint(x: 185, y: 200)])
        #expect(mapWordSpots([], clear: []).isEmpty)
    }

    /// A map someone sends can name a link between almost any two.
    @Test(.timeLimit(.minutes(1))) func veryManyNamedLinksAreLaidInGoodTime() {
        func named(_ each: Int) -> WholeMap {
            var all = (0..<100).map { entry($0, "Person \($0)", 100 - $0) }
            for a in 0..<100 { for b in (a + 1)..<min(100, a + 1 + each) { join(&all, a, b, 1 + (a + b) % 9, "friend") } }
            return WholeMap(all, kind: nil, everyone: true)
        }
        let few = named(10), many = named(99), clock = ContinuousClock()
        #expect(many.lines.filter(\.strong).count == 4950)
        var spots: [Int: CGPoint] = [:]
        let usual = clock.measure { _ = few.spots(in: size) }, took = clock.measure { spots = many.spots(in: size) }
        #expect(spots.count == 100 && took < usual * 4, "\(took) against \(usual)")
    }

    /// On a short screen the signs round the one in the middle are smaller, so the line between them still shows.
    @Test func theRingLeavesRoomForItsLines() {
        for half in stride(from: 100.0, through: 260, by: 5) {
            let s = mapRingScale(half: half), across = half - 23 - 29 * s
            #expect(s <= 1 && 58 * s >= 44)
            if half >= 125 { #expect(across - (38 + 29) * s >= 17.9, "\(half)") }
        }
        #expect(mapRingScale(half: 160) == 1)
    }
}
