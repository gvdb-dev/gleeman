import CoreGraphics
import Foundation
import Testing
@testable import GleemanKit

/// The whole map's lines by how much two are together, the map as it was further back, who belongs together, who is new, and its colours.
struct MapGrowthTests {
    private func entry(_ id: Int, _ name: String, at times: [Double], _ kind: MapKind = .person) -> CastEntry {
        var p = Person(id: id, name: name, spellings: [name: times.count], mentions: kind == .idea ? times : [], narrator: false, narrated: [])
        p.kind = kind
        var e = CastEntry(person: p, count: times.count, first: times.first ?? 0, last: times.last ?? 0, often: [], passages: [], spellings: [])
        if kind != .idea { e.times = times }
        return e
    }

    private func join(_ all: inout [CastEntry], _ a: Int, _ b: Int, at times: [Double], _ label: String? = nil, moments: Int? = nil) {
        let i = all.firstIndex { $0.id == a }!, j = all.firstIndex { $0.id == b }!
        var there = CastLinked(id: b, name: all[j].person.name, scenes: times.count, label: label, moments: moments), back = CastLinked(id: a, name: all[i].person.name, scenes: times.count, label: label, moments: moments)
        there.times = times
        back.times = times
        all[i].linked.append(there)
        all[j].linked.append(back)
    }

    private let size = CGSize(width: 400, height: 520)

    // MARK: Lines

    @Test func theClosestPairsStandOutHoweverLongTheBook() {
        // In thirds of a scene, as a line's strength is: 42, 24 and 3 scenes together.
        let (most, some, few) = (mapWeight(14, most: 14), mapWeight(8, most: 14), mapWeight(1, most: 14))
        #expect(most == 1 && abs(some - 4.0 / 7) < 0.001 && few < 0.1)
        // Early on, two scenes together are not drawn as if they were forty.
        #expect(mapWeight(2.0 / 3, most: 2.0 / 3) < 0.2)
        #expect(mapWeight(0, most: 0) == 0 && mapWeight(5, most: 0) == 0)
    }

    @Test func aLineSaysHowManyScenes() {
        var all = [entry(1, "A", at: [1, 2]), entry(2, "B", at: [1, 2])]
        join(&all, 1, 2, at: [10, 20, 30])
        #expect(WholeMap(all, kind: nil, everyone: true).lines.map(\.scenes) == [3])
    }

    // MARK: Further back

    private var three: [CastEntry] {
        var all = [entry(1, "Ada", at: [10, 20, 30, 40, 200, 300, 400, 500, 600]), entry(2, "Ben", at: [20, 200, 300]), entry(3, "Cy", at: [500, 600, 700])]
        join(&all, 1, 2, at: [20, 200, 300])
        join(&all, 1, 3, at: [500, 600])
        return all
    }

    @Test func theMapFurtherBackHoldsOnlyWhoHadComeIn() {
        let map = WholeMap(three, kind: nil, everyone: true)
        let first = map.at(15), second = map.at(100), third = map.at(250), last = map.at(700)
        #expect(first.present == [1] && first.latest == 1 && first.lines.isEmpty)
        // One scene together is not a link yet.
        #expect(second.present == [1, 2] && second.latest == 2 && second.lines.isEmpty)
        #expect(third.present == [1, 2] && third.lines.map(\.scenes) == [2])
        #expect(last.present == [1, 2, 3] && Set(last.lines) == Set(map.lines) && last.latest == 3)
        #expect(map.at(0).present.isEmpty && map.at(0).latest == nil)
        #expect(map.comings.map(\.at) == [10, 20, 500])
    }

    @Test func theyGrowAsTheyAreHeard() {
        let map = WholeMap(three, kind: nil, everyone: true), full = map.nodes.first { $0.id == 1 }!.radius
        #expect(map.at(15).radius[1]! < map.at(250).radius[1]! && map.at(250).radius[1]! < full && map.at(700).radius[1]! == full)
    }

    /// A link the listener named has no scenes to wait for: it is there once both are.
    @Test func aNamedLinkComesWithTheSecondOfThem() {
        var all = [entry(1, "Ada", at: [10]), entry(2, "Ben", at: [50])]
        join(&all, 1, 2, at: [], "sister of")
        let map = WholeMap(all, kind: nil, everyone: true)
        #expect(map.at(40).lines.isEmpty && map.at(60).lines.count == 1)
    }

    @Test func anIdeaComesAtItsFirstMoment() {
        var all = [entry(1, "Ada", at: [10]), entry(-1, "Debt", at: [100, 200], .idea)]
        join(&all, 1, -1, at: [100], moments: 2)
        let map = WholeMap(all, kind: nil, everyone: true)
        #expect(map.at(50).present == [1] && map.at(150).present == [1, -1] && map.at(150).lines.count == 1)
    }

    /// Named, it does not wait for a second scene either, though they share several.
    @Test func aNamedLinkIsThereBeforeTheirSecondScene() {
        var all = [entry(1, "Ada", at: [10]), entry(2, "Ben", at: [50])]
        join(&all, 1, 2, at: [60, 90, 120], "sister of")
        #expect(WholeMap(all, kind: nil, everyone: true).at(70).lines.map(\.scenes) == [1])
    }

    /// Kept with nothing said of when: it did not come in at the start of the book.
    @Test func anIdeaWithNoMomentsHasNoPlaceInTheBook() {
        let map = WholeMap(three + [entry(-1, "Debt", at: [], .idea)], kind: nil, everyone: true)
        #expect(map.nodes.contains { $0.id == -1 } && map.comings.map(\.id) == [1, 2, 3])
        #expect(map.at(0).present.isEmpty && map.at(15).latest == 1)
    }

    /// Two ideas share as many moments as the one with fewer: never more further back than now.
    @Test func twoIdeasNeverShareMoreFurtherBack() {
        var all = [entry(-1, "Debt", at: [10, 11, 12, 100], .idea), entry(-2, "Work", at: [11], .idea)]
        join(&all, -1, -2, at: [10, 11, 12, 100], moments: 4)
        for i in all.indices { all[i].linked[0].scenes = 1 }
        let map = WholeMap(all, kind: nil, everyone: true)
        #expect(map.lines.map(\.scenes) == [1] && map.at(50).lines.map(\.scenes) == [1])
    }

    /// From one coming in to the next and back lands on them, not a hair before.
    @Test func steppingThroughTheBookMissesNobody() {
        var random = MapRandom(seed: 5)
        let times = (0..<200).map { _ in Double(random.next() % 40_000_000) / 1000 }.sorted(), place = 40_000.7
        var now: Double? = 0, met: [Double] = []
        while let here = now { if here > 0 { met.append(here) }; now = mapStep(times, from: here, place: place, on: true) }
        #expect(met == Array(Set(times)).sorted())
        #expect(mapStep(times, from: nil, place: place, on: false) == times.last && mapStep(times, from: times[0], place: place, on: false) == 0)
    }

    /// The times two were together come from the book itself.
    @Test func theTimesTogetherAreTheScenesTheyShare() {
        let people = [Person(id: 0, name: "Ada", spellings: ["Ada": 3], mentions: [10, 110, 210], narrator: false, narrated: []),
                      Person(id: 1, name: "Ben", spellings: ["Ben": 3], mentions: [20, 120, 220], narrator: false, narrated: [])]
        let scenes = [0.0, 100, 200].map { Scene(start: $0, end: $0 + 90, people: [0, 1], lastLine: "", lastLineStart: $0) }
        let story = Story(people: people, scenes: scenes, links: [], kind: .on, madeFrom: 0, music: false)
        var listened = Listened()
        listened.add(from: 0, to: 300)
        let all = castEntries(story, listened: listened, place: 300, edits: CastEdits(), words: nil)
        #expect(all.count == 2 && all.allSatisfy { $0.linked.first?.times == [20, 120, 220] })
    }

    // MARK: Who belongs together

    @Test func twoCirclesJoinedByOneLinkAreTwoGroups() {
        var all = (1...6).map { entry($0, "P\($0)", at: Array(repeating: Double($0), count: 20 - $0)) }
        for (a, b) in [(1, 2), (2, 3), (1, 3), (4, 5), (5, 6), (4, 6)] { join(&all, a, b, at: [1, 2, 3, 4, 5, 6, 7, 8]) }
        join(&all, 3, 4, at: [1, 2])
        let g = WholeMap(all, kind: nil, everyone: true).groups
        #expect(g[1] == 0 && g[2] == 0 && g[3] == 0 && g[4] == 1 && g[5] == 1 && g[6] == 1)
    }

    @Test func oneAloneBelongsToNoGroup() {
        var all = three
        all.append(entry(-1, "Debt", at: [5], .idea))
        let g = WholeMap(all, kind: nil, everyone: true).groups
        #expect(g[-1] == nil && g[1] == 0 && g[2] == 0 && g[3] == 0)
        #expect(WholeMap([], kind: nil, everyone: true).groups.isEmpty)
    }

    /// Whoever else shows, each keeps their colour: the groups are those of the map as it opens, and the rest go with whoever they are most with.
    @Test func theGroupsAreTheSameHoweverManyShow() {
        var all = (1...40).map { entry($0, "P\($0)", at: Array(repeating: Double($0), count: 60 - $0)) }
        for (a, b) in [(1, 2), (2, 3), (1, 3), (4, 5), (5, 6), (4, 6)] { join(&all, a, b, at: [1, 2, 3, 4, 5, 6, 7, 8]) }
        for i in 7...39 { join(&all, i % 2 == 0 ? 1 : 4, i, at: [1, 2]) }
        let g = mapGroups(all, place: 1000, known: []), few = WholeMap(all, kind: nil, everyone: false).groups
        #expect(few.count < 39 && few.allSatisfy { g[$0.key] == $0.value })
        #expect(g[38] == g[1] && g[39] == g[4] && g[1] != g[4] && g[40] == nil)
        #expect((0..<20).allSatisfy { _ in mapGroups(all, place: 1000, known: []) == g })
    }

    @Test(.timeLimit(.minutes(1))) func aLongCastIsGroupedQuickly() {
        var random = MapRandom(seed: 3), all = (0..<300).map { entry($0, "P\($0)", at: Array(repeating: 1, count: max(1, 300 - $0))) }
        for i in 1..<300 { for j in Set((0..<6).map { _ in Int(random.next() % UInt64(i)) }) { join(&all, j, i, at: Array(repeating: 1, count: 2 + Int(random.next() % 9))) } }
        let map = WholeMap(all, kind: nil, everyone: true), clock = ContinuousClock()
        #expect(clock.measure { _ = map.groups } < .seconds(2))
    }

    /// A map someone sends can be a long chain that ends in a crowd: each is looked at once, not at every step along it.
    @Test(.timeLimit(.minutes(1))) func aLongChainIsColouredQuickly() {
        let crowd = 300, chain = 1500
        var all = (0..<(crowd + chain)).map { entry($0, "P\($0)", at: Array(repeating: 1, count: $0 < 40 ? 100 : 1)) }
        let start = crowd + chain - 1
        all[start].times = Array(repeating: 1, count: 500)
        for i in 40..<crowd { for j in (i + 1)..<min(crowd, i + 80) { all[i].linked.append(CastLinked(id: j, name: "P\(j)", scenes: 2)); all[j].linked.append(CastLinked(id: i, name: "P\(i)", scenes: 2)) } }
        for i in (crowd - 1)..<start { all[i].linked.append(CastLinked(id: i + 1, name: "P\(i + 1)", scenes: 2)); all[i + 1].linked.append(CastLinked(id: i, name: "P\(i)", scenes: 2)) }
        var groups: [Int: Int] = [:]
        let clock = ContinuousClock(), took = clock.measure { groups = mapGroups(all, place: 1000, known: []) }
        #expect(groups[start] != nil && groups[60] == groups[start])
        #expect(took < .seconds(2), "\(took)")
    }

    /// What is done again at each step of the bar and of a pinch, with the most a map can hold.
    @Test(.timeLimit(.minutes(1))) func aFrameOfTheLargestMapIsQuick() {
        var random = MapRandom(seed: 3), all = (0..<300).map { entry($0, "Person \($0)", at: (0..<max(1, 3000 / ($0 + 1))).map(Double.init)) }
        for i in 1..<300 { for j in Set((0..<6).map { _ in Int(random.next() % UInt64(i)) }) { join(&all, j, i, at: Array(repeating: 1, count: 2 + Int(random.next() % 9))) } }
        let map = WholeMap(all, kind: nil, everyone: true), clock = ContinuousClock()
        let on = Dictionary(uniqueKeysWithValues: map.nodes.map { ($0.id, CGPoint(x: Double(random.next() % 1200), y: Double(random.next() % 1560))) })
        let lines = map.lines.filter(\.strong).map { (from: on[$0.a]!, to: on[$0.b]!) }
        let at = clock.measure { for t in 0..<10 { _ = map.at(Double(t * 20)) } } / 10
        let names = clock.measure { for _ in 0..<10 { _ = map.named(at: on, in: CGRect(x: 0, y: 0, width: 1200, height: 1560), first: [], lines: lines) } } / 10
        // About 1 and 40 ms on a Mac with nothing else to do, unoptimised.
        #expect(at < .milliseconds(200) && names < .milliseconds(600))
    }

    // MARK: Names clear of lines

    @Test func aNameGoesWhereNoLineCrossesIt() {
        var all = [entry(1, "Ada", at: [1, 2]), entry(2, "Ben", at: [1])]
        join(&all, 1, 2, at: [1, 2])
        let map = WholeMap(all, kind: nil, everyone: true), on = [1: CGPoint(x: 200, y: 200), 2: CGPoint(x: 200, y: 400)], bounds = CGRect(origin: .zero, size: size)
        let line = [(from: on[1]!, to: on[2]!)], names = map.named(at: on, in: bounds, first: [], lines: line)
        // Under Ada the line to Ben would run through it.
        #expect(names.count == 2 && names[1]!.maxY < 200 && names[2]!.minY > 400)
        // With no room anywhere else it stays under: a name is never lost for a line.
        let walls = [CGRect(x: 0, y: 0, width: 400, height: 178), CGRect(x: 0, y: 178, width: 170, height: 40), CGRect(x: 230, y: 178, width: 170, height: 40)]
        #expect(map.named(at: on, in: bounds, first: [], clear: walls, lines: line)[1]?.minY ?? 0 > 200)
    }

    @Test func movedNamesStayOffEachOther() {
        var random = MapRandom(seed: 9), all = (0..<16).map { entry($0, "Person \($0)", at: Array(repeating: 1, count: 40 - $0)) }
        for i in 1..<16 { for j in Set((0..<2).map { _ in Int(random.next() % UInt64(i)) }) { join(&all, j, i, at: [1, 2, 3]) } }
        let map = WholeMap(all, kind: nil, everyone: true), on = map.spots(in: size).mapValues { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }, bounds = CGRect(origin: .zero, size: size)
        let lines = map.lines.filter(\.strong).map { (from: on[$0.a]!, to: on[$0.b]!) }
        let plain = map.named(at: on, in: bounds, first: []), clear = map.named(at: on, in: bounds, first: [], lines: lines), boxes = Array(clear.values)
        #expect(clear.count == plain.count)
        for (i, a) in boxes.enumerated() {
            #expect(bounds.contains(a) && !boxes[..<i].contains { $0.intersects(a) })
        }
        func crossed(_ names: [Int: CGRect]) -> Int { names.values.count { box in lines.contains { mapCrosses($0.from, $0.to, box) } } }
        #expect(crossed(clear) < crossed(plain))
    }

    // MARK: Who is new

    private func day(_ d: Int, _ h: Int = 12) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }

    @Test func thoseNotOnTheMapWhenItWasLastOpenAreNew() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let all = three, debt = entry(-1, "Debt", at: [650], .idea)
        // With nobody on it but the listener's own idea it was not seen at all. The first time everyone is new, so nobody is.
        #expect(await MapPlaces().opened(with: [debt], now: day(19), folder: folder) == nil)
        #expect(await MapPlaces().opened(with: [all[0]], now: day(20), folder: folder) == nil)
        let next = await MapPlaces().opened(with: [all[0], all[2]], now: day(21), folder: folder)
        #expect(next?.known == ["Ada"] && next?.when == day(20))
        // Opened again soon after, the same ones are still new.
        #expect(await MapPlaces().opened(with: all, now: day(21, 13), folder: folder)?.known == ["Ada"])
        // Listening again from the start, those met before are not new.
        #expect(await MapPlaces().opened(with: [all[0]], now: day(23), folder: folder)?.known == ["Ada", "Ben", "Cy"])
        #expect(await MapPlaces().opened(with: all, now: day(24), folder: folder)?.known == ["Ada", "Ben", "Cy"])
        // A map from the Mac may spell everyone its own way: it is begun afresh, and nobody met is called new.
        let mac = folder.appending(path: "mac")
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        _ = await MapPlaces().opened(with: all, now: day(20), folder: mac)
        #expect(await MapPlaces().opened(with: [all[0]], from: "mac", now: day(22), folder: mac) == nil)
        #expect(await MapPlaces().opened(with: all, from: "mac", now: day(23), folder: mac)?.known == ["Ada"])
        // The EPUB spells one of them another way.
        await MapPlaces().respelled(["Cy": "Sy", "Other": "Another"], folder: folder)
        #expect(await MapPlaces().opened(with: all, now: day(25), folder: folder)?.known == ["Ada", "Ben", "Cy", "Sy"])
    }

    @Test func newOnesAreThoseItDidNotHave() {
        var all = three
        all.append(entry(-1, "Debt", at: [650], .idea))
        // Ben is heard before Cy: his words may still be made after hers.
        #expect(mapFresh(all, known: ["Ada", "Cy"]) == [2] && mapFresh(all, known: ["Ada", "Ben", "Cy"]).isEmpty)
        // Called something else from now on, she is no other person; his wife, who shares his name now and then, is.
        all[0].person.name = "Mrs. Lovelace"
        all[0].person.spellings = ["Ada": 9, "Mrs. Lovelace": 4]
        all[2].person.spellings = ["Mrs. Benson": 5, "Ben": 1]
        #expect(mapFresh(all, known: ["Ada", "Ben"]) == [3])
        // Most of what she is called now may be a name the map did not have: she was met all the same.
        all[0].person.spellings = ["Ada": 2, "Mrs. Lovelace": 9]
        #expect(mapFresh(all, known: ["Ada", "Ben"]) == [3] && mapFresh(all, known: ["Ada", "Ben"], own: ["Mrs. Benson"]).isEmpty)
        all[2].person.kept = [CastKept(at: 1, spelling: "Mrs. Benson")]
        #expect(mapFresh(all, known: ["Ada", "Ben"]).isEmpty)
    }

    @Test func sinceWhenInWords() {
        #expect(sinceWords(day(20, 9), now: day(20, 15)) == "since earlier today")
        #expect(sinceWords(day(20, 23), now: day(21, 1)) == "since yesterday")
        #expect(sinceWords(day(18), now: day(21), locale: Locale(identifier: "en_GB")) == "since Friday")
        #expect(sinceWords(day(1), now: day(21), locale: Locale(identifier: "en_GB")) == "since 1 December")
    }

    @Test func namesInARow() {
        #expect(namesInWords(["A"]) == "A" && namesInWords(["A", "B"]) == "A and B" && namesInWords(["A", "B", "C"]) == "A, B and C" && namesInWords(["A", "B", "C", "D"]) == "A, B and 2 more")
    }

    // MARK: Colours

    @Test func coloursComeFromTheCover() {
        let teal = (red: 0.05, green: 0.2, blue: 0.2), gold = (red: 0.9, green: 0.7, blue: 0.4), grey = (red: 0.3, green: 0.3, blue: 0.3)
        let two = mapHues(tone: teal, second: gold)
        #expect(two.count == 4 && abs(two[0].hue - 0.5) < 0.01 && abs(two[1].hue - 0.1) < 0.02)
        // The rest are near the cover's own two, and quieter: no colour the cover has nothing of stands out.
        #expect(two[2].much < two[0].much * 0.7 && two[3].much < two[0].much * 0.7)
        let one = mapHues(tone: teal, second: nil)
        for (i, a) in one.enumerated() { for b in one[..<i] { let d = abs(a.hue - b.hue); #expect(min(d, 1 - d) > 0.07) } }
        // A cover in black and white has a map in black and white.
        #expect(mapHues(tone: grey, second: nil).allSatisfy { $0.much < 0.05 })
    }

    /// The second colour is the one there is most of that is not the first; a speck is not a colour of the cover.
    @Test func theSecondColourIsInTheCover() {
        func pixels(_ all: [(Int, (Double, Double, Double))]) -> [(red: Double, green: Double, blue: Double)] { all.flatMap { n, c in Array(repeating: (red: c.0, green: c.1, blue: c.2), count: n) } }
        let teal = (0.1, 0.4, 0.4), gold = (0.9, 0.75, 0.45), red = (0.8, 0.1, 0.1)
        let found = mapSecond(pixels([(900, teal), (60, gold), (4, red)]), tone: (0.05, 0.2, 0.2))
        #expect(found.map { abs($0.red - 0.9) < 0.01 && abs($0.green - 0.75) < 0.01 } == true)
        #expect(mapSecond(pixels([(1000, teal), (4, red)]), tone: (0.05, 0.2, 0.2)) == nil)
        #expect(mapSecond(pixels([(1000, (0.5, 0.5, 0.5))]), tone: (0.1, 0.1, 0.1)) == nil && mapSecond([], tone: (0, 0, 0)) == nil)
    }

    /// Two on their own at the edge of a group are part of it, not a colour more.
    @Test func aPairBelongsWithThoseItIsLinkedTo() {
        var all = (1...7).map { entry($0, "P\($0)", at: Array(repeating: Double($0), count: 20 - $0)) }
        for (a, b) in [(1, 2), (2, 3), (1, 3)] { join(&all, a, b, at: [1, 2, 3, 4, 5]) }
        join(&all, 3, 4, at: [1, 2])
        join(&all, 4, 5, at: Array(repeating: 1, count: 30))
        join(&all, 6, 7, at: [1, 2])
        let g = WholeMap(all, kind: nil, everyone: true).groups
        #expect(g[4] == 0 && g[5] == 0 && g[6] == 1 && g[7] == 1)
    }
}
