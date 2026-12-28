import Foundation

/// What Where Was I? and the comeback card show someone coming back to a book. Everything in it was listened to, before the place.
public struct CatchUp: Equatable, Sendable {
    /// The book's own last sentence before the place, or its last two when the last is short. Word for word.
    public var lastLines: [String]
    /// The people most named in the last session, at most 3. Empty with Cast off.
    public var lastPeople: [String]
    /// Short reminders of the latest storylines, in book order.
    public var cues: [Cue]
    /// Who is new, who is back and who met, in the last session. Empty with Cast off.
    public var changed: [Change]
    /// Beside `changed`: for someone new or back, a spelling of theirs to find them in Cast by; nil for two who met.
    public var changedPeople: [String?]
    /// The stretch to play again before going on, nil when there is none.
    public var replay: ClosedRange<Double>?
    /// The last two whole sentences heard before the place, word for word, for "You are here".
    public var hereLines: [String]
    /// From the start of the scene the place is in to the place, within the stretch the place was heard in: "Replay from the
    /// start of this scene". Without a story, from the start of `hereLines`. Nil when there is nothing heard to play.
    public var sceneReplay: ClosedRange<Double>?

    public init(lastLines: [String], lastPeople: [String], cues: [Cue], changed: [Change], replay: ClosedRange<Double>?,
                hereLines: [String] = [], sceneReplay: ClosedRange<Double>? = nil) {
        self.lastLines = lastLines
        self.lastPeople = lastPeople
        self.cues = cues
        self.changed = changed
        self.changedPeople = Array(repeating: nil, count: changed.count)
        self.replay = replay
        self.hereLines = hereLines
        self.sceneReplay = sceneReplay
    }
}

/// The last scene of one storyline: its last heard line, and the people named often enough lately to be worth naming.
public struct Cue: Equatable, Sendable {
    /// The scene as heard: cut at the place, with only the people heard in it and its last heard line.
    public var scene: Scene
    public var names: [String]
    public var line: String
    /// What to play for the cue: its line as heard, inside the one listened stretch that holds its start, and before the place.
    public var range: ClosedRange<Double>

    public init(scene: Scene, names: [String], line: String, range: ClosedRange<Double>? = nil) {
        self.scene = scene
        self.names = names
        self.line = line
        self.range = range ?? scene.lastLineStart...max(scene.lastLineStart, scene.end)
    }
}

/// Something that changed in the last session.
public enum Change: Equatable, Sendable {
    /// First named in the last session.
    case new(String)
    /// Named in the last session after this many whole chapters without.
    case back(String, chapters: Int)
    /// Two people who first share a scene in the last session.
    case together(String, String)
}

public enum CatchUpRule {
    /// The card shows after this long away.
    public static let cardAway = 86_400.0
    /// A last line with fewer words than this takes the one before it too.
    static let shortLine = 6
    static let mostPeople = 3
    /// Cues look back over this many seconds listened.
    static let cueSpan = 5_400.0
    static let mostCues = 7
    /// With fewer scenes than this in the span there are no cues.
    static let fewestScenes = 3
    /// A cue names only people named this often in the span.
    static let fewestNamings = 4
    /// Back means this many whole chapters or more without a mention.
    static let backChapters = 3
    /// A scene joins a storyline this close to it, by cosine.
    static let together = 0.5
}

/// How much to play again, in book seconds, after being away this long: a minute after a day or less, two after a week,
/// three after a month or more, growing on a log scale between them.
public func replayLength(away: Double) -> Double {
    let days = away / 86_400
    if days <= 1 { return 60 }
    if days < 7 { return 60 + 60 * log(days) / log(7) }
    if days < 30 { return 120 + 60 * log(days / 7) / log(30.0 / 7) }
    return 180
}

/// Whether to show the comeback card: away a day or more, with at least one word heard before the place.
public func showsCard(away: Double, words: [TimedWord], place: Double, listened: Listened) -> Bool {
    guard away >= CatchUpRule.cardAway else { return false }
    let heard = Heard(stretches: listened.upTo(place), place: place)
    return words.contains { heard.has($0.start) }
}

/// What to show someone coming back to a book at `place`. The story is made from every heard word, some of them made on the
/// charger for stretches not yet played, so words, mentions, scenes and links all count only where listened, before the place.
/// The last session is the newest played stretch in the log, the open one first.
/// The listener's cast edits are made first; every name is the one they typed, or else is made from the spellings heard.
public func catchUp(story: Story?, words: [TimedWord], listened: Listened, place: Double, log: PlayLog, chapters: [Chapter],
                    away: Double, castOn: Bool, edits: CastEdits = CastEdits()) -> CatchUp {
    let story = story?.applying(edits, words: words).peopleOnly
    let heard = Heard(stretches: listened.upTo(place), place: place)
    let sentences = heard.sentences(words)
    let replay = heard.replay(length: replayLength(away: away))
    let here = hereLines(sentences)
    let sceneStart = story?.scenes.last { $0.start < place }?.start ?? here.first?.start
    let sceneReplay = sceneStart.flatMap { heard.from($0) }
    guard let story else {
        return CatchUp(lastLines: lastLines(sentences), lastPeople: [], cues: [], changed: [], replay: replay,
                       hereLines: here.map(\.text), sceneReplay: sceneReplay)
    }

    // A mention counts where its name was heard, not only its line's start.
    let book = CastBook(words: words.isEmpty ? nil : words, listened: listened, place: place)
    let mentions = Dictionary(story.people.map { ($0.id, book.mentions($0).map(\.t).sorted()) }, uniquingKeysWith: { a, _ in a })
    let names = heardNames(story.people, book: book)
    let lastPlayed = log.open.flatMap { $0.kind == .played ? $0 : nil } ?? log.visits.last { $0.kind == .played }
    let session = lastPlayed.map { min($0.from, $0.to)...max($0.from, $0.to) }

    var lastPeople: [String] = [], changed: [Change] = [], changedPeople: [String?] = []
    if castOn, let session {
        lastPeople = story.people
            .map { (person: $0, count: mentions[$0.id, default: []].filter(session.contains).count) }
            .filter { $0.count > 0 }
            .sorted { ($0.count, -$0.person.id) > ($1.count, -$1.person.id) }
            .prefix(CatchUpRule.mostPeople).compactMap { names[$0.person.id] }
        let made = changes(story: story, mentions: mentions, names: names, session: session, chapters: chapters, heard: heard)
        changed = made.map(\.change)
        changedPeople = made.map(\.spelling)
    }
    let cues = cues(story: story, mentions: mentions, names: names, castOn: castOn, sentences: sentences, heard: heard)
    var made = CatchUp(lastLines: lastLines(sentences), lastPeople: lastPeople, cues: cues, changed: changed, replay: replay,
                       hereLines: here.map(\.text), sceneReplay: sceneReplay)
    made.changedPeople = changedPeople
    return made
}

/// The stretches listened to before the place: what every story screen counts.
struct Heard: Sendable {
    let stretches: [ClosedRange<Double>]
    let place: Double

    func listened(_ t: Double) -> Bool { stretch(of: t) != nil }
    /// Which stretch holds `t`, by halving: they are in order and apart.
    func stretch(of t: Double) -> Int? {
        var low = 0, high = stretches.count - 1
        while low <= high {
            let mid = (low + high) / 2
            if stretches[mid].upperBound < t { low = mid + 1 } else if stretches[mid].lowerBound > t { high = mid - 1 } else { return mid }
        }
        return nil
    }
    func has(_ t: Double) -> Bool { t < place && listened(t) }

    /// The heard words as sentences, split in each stretch on its own so no sentence joins words across a gap.
    func sentences(_ words: [TimedWord]) -> [(text: String, start: Double, end: Double)] {
        var out: [(text: String, start: Double, end: Double)] = [], group: [TimedWord] = [], stretch: Int?
        for word in words.filter({ has($0.start) }).sorted(by: { $0.start < $1.start }) {
            let i = self.stretch(of: word.start)
            if i != stretch { out += Sentences.split(group); group = []; stretch = i }
            group.append(word)
        }
        return out + Sentences.split(group)
    }

    /// The heard words as lines (`StoryNames.lines`), made in each stretch on its own so no line joins words across a gap.
    func lines(_ words: [TimedWord]) -> [StoryNames.Line] {
        var out: [StoryNames.Line] = [], group: [TimedWord] = [], stretch: Int?
        for word in words.filter({ has($0.start) }).sorted(by: { $0.start < $1.start }) {
            let i = self.stretch(of: word.start)
            if i != stretch { out += StoryNames.lines(group); group = []; stretch = i }
            group.append(word)
        }
        return out + StoryNames.lines(group)
    }

    /// Where the last `seconds` listened before the place begin.
    func start(ofLast seconds: Double) -> Double {
        var left = seconds
        for stretch in stretches.reversed() {
            let length = stretch.upperBound - stretch.lowerBound
            if length >= left { return stretch.upperBound - left }
            left -= length
        }
        return -.infinity
    }

    /// From `start` to the place, within the one stretch the place sits in.
    func from(_ start: Double) -> ClosedRange<Double>? {
        guard let stretch = stretches.last(where: { $0.contains(place) }) else { return nil }
        let from = max(stretch.lowerBound, start)
        return from < place ? from...place : nil
    }

    /// Up to `length` seconds before the place, within the one stretch the place sits in.
    func replay(length: Double) -> ClosedRange<Double>? {
        guard let stretch = stretches.last(where: { $0.contains(place) }) else { return nil }
        let from = max(stretch.lowerBound, max(0, place - length))
        return from < place ? from...place : nil
    }
}

private func wordCount(_ text: String) -> Int { text.split(separator: " ").count }

/// A sentence that ends as a sentence does, not one cut off by the place or a gap.
private func complete(_ text: String) -> Bool { text.split(separator: " ").last.map { Sentences.ends(String($0)) } ?? false }

private func lastLines(_ sentences: [(text: String, start: Double, end: Double)]) -> [String] {
    let whole = sentences.filter { complete($0.text) }
    let pool = whole.isEmpty ? sentences : whole
    guard let last = pool.last else { return [] }
    if wordCount(last.text) < CatchUpRule.shortLine, pool.count >= 2 { return [pool[pool.count - 2].text, last.text] }
    return [last.text]
}

/// The last two sentences heard, whole ones where there are any.
private func hereLines(_ sentences: [(text: String, start: Double, end: Double)]) -> [(text: String, start: Double, end: Double)] {
    let whole = sentences.filter { complete($0.text) }
    return Array((whole.isEmpty ? sentences : whole).suffix(2))
}

private func changes(story: Story, mentions: [Int: [Double]], names: [Int: String], session: ClosedRange<Double>,
                     chapters: [Chapter], heard: Heard) -> [(change: Change, spelling: String?)] {
    let starts = chapters.map(\.start).sorted()
    /// Whole chapters that begin after `from` and end by `to`.
    func wholeChapters(after from: Double, by to: Double) -> Int {
        starts.indices.dropLast().filter { starts[$0] > from && starts[$0 + 1] <= to }.count
    }
    var new: [(Double, Change, String?)] = [], back: [(Double, Change, String?)] = [], together: [(Double, Change, String?)] = []
    for person in story.people {
        let times = mentions[person.id, default: []]
        guard let first = times.first(where: session.contains) else { continue }
        let name = names[person.id] ?? person.name, spelling = CastEdits.ordered(person).first
        if let before = times.last(where: { $0 < session.lowerBound }) {
            let gap = wholeChapters(after: before, by: session.lowerBound)
            if gap >= CatchUpRule.backChapters { back.append((first, .back(name, chapters: gap), spelling)) }
        } else {
            new.append((first, .new(name), spelling))
        }
    }
    let ends = Dictionary(story.scenes.map { ($0.start, min($0.end, heard.place)) }, uniquingKeysWith: { a, _ in a })
    /// Whether this person is named in the heard part of the scene that starts at `start`.
    func named(_ id: Int, inSceneAt start: Double) -> Bool {
        guard let end = ends[start], let times = mentions[id] else { return false }
        return Story.first(times, from: start, to: end) != nil
    }
    for link in story.links {
        // The first shared scene is the first heard one in which both were heard named.
        let shared = link.scenes.sorted().first { heard.has($0) && named(link.a, inSceneAt: $0) && named(link.b, inSceneAt: $0) }
        guard let first = shared, session.contains(first), let a = names[link.a], let b = names[link.b] else { continue }
        together.append((first, .together(a, b), nil))
    }
    return [new, back, together].flatMap { $0.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) } }
}

/// The part of `range` that may be played again: inside the first listened stretch it reaches into, and before the place.
/// Nil when none of it was listened to before the place. Nothing unheard is ever played, even across a gap.
public func heardRange(_ range: ClosedRange<Double>, stretches: [ClosedRange<Double>], place: Double) -> ClosedRange<Double>? {
    let before = stretches.compactMap { $0.lowerBound < place ? $0.lowerBound...min($0.upperBound, place) : nil }
    guard let stretch = before.first(where: { $0.overlaps(range) }) else { return nil }
    let from = max(range.lowerBound, stretch.lowerBound), to = min(range.upperBound, stretch.upperBound)
    return from < to ? from...to : nil
}

/// Scenes grouped by who is in them, as indices, from each scene's count of mentions per person (the research's
/// `storylines`). Someone in many scenes counts for little: a count weighs `(1 + ln count) * ln(1 + scenes / scenes they are in)`.
/// In order, each scene joins the group it is closest to, by cosine of the weights against the group's summed counts, if that
/// is 0.5 or more, and otherwise starts a group. Scenes with nobody in them are in no group.
func storylines(_ scenes: [[Int: Int]]) -> [[Int]] {
    var appearances: [Int: Int] = [:]
    for scene in scenes { for id in scene.keys { appearances[id, default: 0] += 1 } }
    func weights(_ counts: [Int: Int]) -> [Int: Double] {
        counts.reduce(into: [:]) { $0[$1.key] = (1 + log(Double($1.value))) * log(1 + Double(scenes.count) / Double(appearances[$1.key] ?? 1)) }
    }
    func closeness(_ a: [Int: Double], _ b: [Int: Double]) -> Double {
        let size = { (v: [Int: Double]) in sqrt(v.values.reduce(0) { $0 + $1 * $1 }) }
        let sizes = size(a) * size(b)
        return sizes > 0 ? a.reduce(0) { $0 + $1.value * (b[$1.key] ?? 0) } / sizes : 0
    }
    var groups: [(members: [Int], counts: [Int: Int])] = []
    for (i, scene) in scenes.enumerated() where !scene.isEmpty {
        let mine = weights(scene), near = groups.map { closeness(mine, weights($0.counts)) }
        if let best = near.indices.max(by: { near[$0] < near[$1] }), near[best] >= CatchUpRule.together {
            groups[best].members.append(i)
            groups[best].counts.merge(scene, uniquingKeysWith: +)
        } else {
            groups.append(([i], scene))
        }
    }
    return groups.map(\.members)
}

private func cues(story: Story, mentions: [Int: [Double]], names: [Int: String], castOn: Bool,
                  sentences: [(text: String, start: Double, end: Double)], heard: Heard) -> [Cue] {
    let from = heard.start(ofLast: CatchUpRule.cueSpan)
    // Each is weighed against every story line before it: more than one every half minute is no book's.
    let kept = Array(story.scenes.filter { heard.has($0.start) && $0.start >= from }.sorted { $0.start < $1.start }.suffix(180))
    // Each scene as heard: cut at the place, with only the people named in what was heard of it.
    let scenes: [Scene] = kept.map { scene in
        var cut = scene
        cut.end = min(scene.end, heard.place)
        cut.people = scene.people.filter { id in mentions[id].map { Story.first($0, from: scene.start, to: cut.end) != nil } ?? false }
        return cut
    }
    guard scenes.count >= CatchUpRule.fewestScenes else { return [] }

    // Storylines: scenes grouped by who is heard in them, as the research did. A scene with nobody in it gives no cue.
    let counts: [[Int: Int]] = scenes.map { scene in
        Dictionary(scene.people.map { id in (id, mentions[id, default: []].filter { $0 >= scene.start && $0 <= scene.end }.count) }, uniquingKeysWith: { a, _ in a })
            .filter { $0.value > 0 }
    }
    let lastOfEach = storylines(counts).compactMap(\.last).sorted()

    let namings = mentions.mapValues { $0.filter { $0 >= from }.count }
    let made: [Cue] = lastOfEach.compactMap { i in
        var scene = scenes[i]
        let original = kept[i]
        // Stretches are merged, so a line inside one stretch was heard word for word, with no gap in it.
        let lineHeard = original.end <= heard.place && heard.stretches.contains { $0.contains(original.lastLineStart) && $0.contains(original.end) }
        var lineEnd = original.end
        if !lineHeard {
            // Its last line was not all heard: use the last whole sentence heard in it, or leave the scene out.
            guard let line = sentences.last(where: { $0.start >= scene.start && $0.start < scene.end && complete($0.text) }) else { return nil }
            scene.lastLine = line.text
            lineEnd = line.end
            scene.lastLineStart = line.start
        }
        guard let range = heardRange(scene.lastLineStart...max(scene.lastLineStart, lineEnd), stretches: heard.stretches, place: heard.place) else { return nil }
        guard castOn else {
            scene.people = []
            return Cue(scene: scene, names: [], line: scene.lastLine, range: range)
        }
        let shown = scene.people.filter { namings[$0, default: 0] >= CatchUpRule.fewestNamings }.compactMap { names[$0] }
        return Cue(scene: scene, names: shown, line: scene.lastLine, range: range)
    }
    return Array(made.suffix(CatchUpRule.mostCues))
}
