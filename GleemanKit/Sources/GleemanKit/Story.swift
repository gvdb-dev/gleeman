import Foundation

/// A stretch of the book between long silences: who is named in it, and its last sentence.
public struct Scene: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    /// The ids of the people named in it, in order.
    public var people: [Int]
    public var lastLine: String
    public var lastLineStart: Double

    public init(start: Double, end: Double, people: [Int], lastLine: String, lastLineStart: Double) {
        self.start = start
        self.end = end
        self.people = people
        self.lastLine = lastLine
        self.lastLineStart = lastLineStart
    }
}

/// Two people named in the same scenes, two or more of them.
public struct Link: Codable, Equatable, Sendable {
    /// The two people's ids, the smaller first.
    public var a: Int
    public var b: Int
    /// The start of each scene they share, in order.
    public var scenes: [Double]

    public init(a: Int, b: Int, scenes: [Double]) {
        self.a = a
        self.b = b
        self.scenes = scenes
    }
}

/// Whether a book shows Cast, by the book rule.
public enum CastShown: String, Codable, Sendable { case on, off, undecided }

/// The book rule (spec "Which books get what"). `firstHour` is person mentions per 1,000 words in the first 3,600 s of words,
/// nil before there is an hour; `recurringAtTwoHours` is how many people come back (see `Story.ruleInputs`), nil before two hours.
public func bookKind(namesPerThousand firstHour: Double?, recurringAtTwoHours: Int?) -> CastShown {
    switch (firstHour, recurringAtTwoHours) {
    case (nil, _): .undecided
    case (let n?, _) where n >= 5: .on
    case (let n?, _) where n < 3: .off
    case (_, nil): .undecided
    case (_, let r?): r >= 2 ? .on : .off
    }
}

/// A book's story so far, made from its heard words: its people, its scenes, who shares them, and whether to show Cast.
/// Kept beside the heard words as `story.json`.
public struct Story: Codable, Equatable, Sendable {
    public static let fileName = "story.json"
    /// A silence this long or longer between two words starts a new scene.
    static let sceneGap = 2.5

    /// How the story was made. A story file from an older way is made again: version 2 keeps the spelling of each mention,
    /// version 3 counts every use of a name and keeps the moment each is said,
    /// version 5 tells a family with one surname apart. Version 4 was never released.
    public static let currentVersion = 5
    public var version: Int
    public var people: [Person]
    public var scenes: [Scene]
    public var links: [Link]
    public var kind: CastShown
    /// How many heard words it was made from.
    public var madeFrom: Int
    /// Music or sound plays under the voice. False until it has been measured.
    public var music: Bool
    /// True once `music` has been measured, which is done once for each book. False in a file from before it was kept.
    public var musicMeasured: Bool
    /// The stretches of the book whose words it was made from, so the words made since can be told apart. Nil in a file from before it was kept.
    public var madeOver: [ClosedRange<Double>]?
    /// It is a map made elsewhere, as far as it was heard (`MapDoor`), with the links that map has told. Not kept in the file.
    public internal(set) var isMade = false
    var madeTies: [MadeTie] = []

    public init(people: [Person], scenes: [Scene], links: [Link], kind: CastShown, madeFrom: Int, music: Bool, musicMeasured: Bool = false,
                version: Int = Story.currentVersion) {
        self.version = version
        self.people = people
        self.scenes = scenes
        self.links = links
        self.kind = kind
        self.madeFrom = madeFrom
        self.music = music
        self.musicMeasured = musicMeasured
    }

    private enum CodingKeys: String, CodingKey { case version, people, scenes, links, kind, madeFrom, music, musicMeasured, madeOver }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = try c.decode([Person].self, forKey: .people)
        scenes = try c.decode([Scene].self, forKey: .scenes)
        links = try c.decode([Link].self, forKey: .links)
        kind = try c.decode(CastShown.self, forKey: .kind)
        madeFrom = try c.decode(Int.self, forKey: .madeFrom)
        music = try c.decode(Bool.self, forKey: .music)
        musicMeasured = try c.decodeIfPresent(Bool.self, forKey: .musicMeasured) ?? false
        madeOver = try c.decodeIfPresent([ClosedRange<Double>].self, forKey: .madeOver)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
    }

    /// The story of these words. `hits` are `StoryNames.hits` for the words' lines. Slow on a whole book: never on the main thread.
    /// `musicMeasured` says whether `music` was measured or is false for want of a measure.
    public static func build(words: [TimedWord], hits: [NameHit], chapters: [Chapter], music: Bool, musicMeasured: Bool = false) -> Story {
        let words = words.sorted { $0.start < $1.start }
        let lines = StoryNames.lines(words)
        let people = StoryPeople.timed(StoryPeople.people(hits: hits, lines: lines, chapters: chapters), words: words)
        let scenes = scenes(words: words, chapters: chapters, music: music, people: people)
        let inputs = ruleInputs(lines: lines, hits: hits, people: people)
        return Story(people: people, scenes: scenes, links: links(scenes), kind: bookKind(namesPerThousand: inputs.namesPerThousand, recurringAtTwoHours: inputs.recurring),
                     madeFrom: words.count, music: music, musicMeasured: musicMeasured)
    }

    /// For a book whose people are not looked for: only where its scenes are, which is quick. `people` are any found before, who tell
    /// the storylines apart.
    public static func scenesOnly(words: [TimedWord], chapters: [Chapter], music: Bool, people: [Person] = []) -> Story {
        let words = words.sorted { $0.start < $1.start }
        return Story(people: people, scenes: scenes(words: words, chapters: chapters, music: music, people: people), links: [], kind: .undecided, madeFrom: 0, music: music)
    }

    /// What to write when the music was measured and nobody was looked for: the story made before, people and all, or one with nobody
    /// in it, which every word is still new to. Nil when there is nothing new to keep.
    public static func keepingMusic(old: Story?, music: Bool, measured: Bool) -> Story? {
        guard measured, old?.musicMeasured != true else { return nil }
        var out = old ?? Story(people: [], scenes: [], links: [], kind: .undecided, madeFrom: 0, music: music)
        out.music = music
        out.musicMeasured = true
        return out
    }

    /// Scenes break at silences of `sceneGap` or more; in a music book, where the music fills the silences, they are the chapters.
    static func scenes(words: [TimedWord], chapters: [Chapter], music: Bool, people: [Person]) -> [Scene] {
        var groups: [(start: Double, words: ArraySlice<TimedWord>)] = []
        if music {
            let heads = chapters.sorted { $0.start < $1.start }
            for (i, chapter) in heads.enumerated() {
                let end = i + 1 < heads.count ? heads[i + 1].start : .infinity
                let from = words.firstIndex { $0.start >= chapter.start - 0.001 } ?? words.endIndex
                let to = words[from...].firstIndex { $0.start >= end - 0.001 } ?? words.endIndex
                // A chapter with no words heard yet has no scene yet.
                if from < to { groups.append((chapter.start, words[from..<to])) }
            }
        } else {
            var first = 0
            for i in words.indices {
                if i + 1 == words.count || words[i + 1].start - words[i].end >= sceneGap {
                    groups.append((words[first].start, words[first...i]))
                    first = i + 1
                }
            }
        }
        return groups.map { group in
            let end = group.words.last?.end ?? group.start
            let last = Sentences.split(Array(group.words)).last
            return Scene(start: group.start, end: end, people: named(people, from: group.start, to: end), lastLine: last?.text ?? "", lastLineStart: last?.start ?? group.start)
        }
    }

    /// The ids of the people named from `start` to `end`, in order.
    static func named(_ people: [Person], from start: Double, to end: Double) -> [Int] {
        people.filter { p in p.mentions.contains { $0 >= start - 0.001 && $0 <= end + 0.001 } }.map(\.id).sorted()
    }

    /// Who is named in each scene, as `named` finds them, looking each person's mentions through only once.
    static func peopled(_ scenes: [Scene], by people: [Person]) -> [Scene] {
        let all = people.map { (id: $0.id, times: $0.mentions.sorted()) }.sorted { $0.id < $1.id }
        return scenes.map { scene in
            var s = scene
            s.people = Array(all.lazy.filter { first($0.times, from: scene.start, to: scene.end) != nil }.map(\.id).prefix(mostInScene))
            return s
        }
    }

    /// Where the first of these times, in order, that is not before `start` is.
    static func index(_ times: [Double], from start: Double) -> Int {
        var lo = 0, hi = times.count
        while lo < hi { let mid = (lo + hi) / 2; if times[mid] < start { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    /// The first of these times, in order, from `start` to `end`, by halving.
    static func first(_ times: [Double], from start: Double, to end: Double) -> Double? {
        var lo = 0, hi = times.count
        while lo < hi { let mid = (lo + hi) / 2; if times[mid] < start - 0.001 { lo = mid + 1 } else { hi = mid } }
        return lo < times.count && times[lo] <= end + 0.001 ? times[lo] : nil
    }

    /// More people than any scene of a real book names, and more meetings than all of its scenes hold. A map someone sent can claim
    /// any number, and what is worked out from it grows with the square of them.
    static let mostInScene = 500, mostLinked = 150, mostShared = 1_500_000, mostPairs = 100_000

    /// Each pair of people named together in two or more scenes.
    static func links(_ scenes: [Scene]) -> [Link] {
        var shared: [Int: [Int: [Double]]] = [:], left = mostShared, pairs = mostPairs
        for scene in scenes {
            let people = Array(scene.people.prefix(mostLinked))
            left -= people.count * (people.count - 1) / 2
            guard left >= 0 else { break }
            for (i, a) in people.enumerated() {
                for b in people[(i + 1)...] {
                    if shared[a]?[b] == nil {
                        guard pairs > 0 else { continue }
                        pairs -= 1
                    }
                    shared[a, default: [:]][b, default: []].append(scene.start)
                }
            }
        }
        return shared.flatMap { a, bs in bs.compactMap { b, starts in starts.count >= 2 ? Link(a: a, b: b, scenes: starts) : nil } }
            .sorted { ($0.a, $0.b) < ($1.a, $1.b) }
    }

    /// The book rule's inputs, as the research's `book_kind.py` counts them. A mention is a person hit whose spelling, lower case with
    /// anything but letters and digits as a space, is a spelling of one of `people` (not the unnamed narrator). Times count from the first line.
    /// Only the stretch heard without a hole from the first line counts: it ends at the first silence longer than `longestHole`
    /// (the listener skipped ahead, or words were made from the listener's place on), so a few minutes heard here and there decide nothing.
    /// - namesPerThousand: mentions per 1,000 words in the lines that start in the first 3,600 s. Nil until the stretch reaches 3,600 s.
    /// - recurring: of people with 10 or more mentions in the lines that start in the first 7,200 s, how many are in 3 or more of its
    ///   half-hour windows. Nil until the stretch reaches 7,200 s.
    static func ruleInputs(lines: [StoryNames.Line], hits: [NameHit], people: [Person]) -> (namesPerThousand: Double?, recurring: Int?) {
        guard let first = lines.first else { return (nil, nil) }
        var count = 1
        while count < lines.count, lines[count].start - lines[count - 1].end <= longestHole { count += 1 }
        let lines = lines.prefix(count)
        let t0 = first.start, reach = lines[lines.endIndex - 1].end - t0
        var index: [String: Int] = [:]
        for p in people where !(p.narrator && p.name == "The narrator") {
            for s in p.spellings.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }) where index[norm(s.key)] == nil {
                index[norm(s.key)] = p.id
            }
        }
        // Hits at line starts, by time, so each line finds its own.
        var byLine: [Double: [NameHit]] = [:]
        for h in hits where h.kind == .person { byLine[h.at, default: []].append(h) }
        func counted(hours: Double) -> (mentions: [Int: Int], windows: [Int: Set<Int>], words: Int) {
            var mentions: [Int: Int] = [:], windows: [Int: Set<Int>] = [:], words = 0
            for line in lines {
                if line.start - t0 > hours * 3600 { break }
                words += line.text.split(whereSeparator: \.isWhitespace).count
                for h in byLine[line.start] ?? [] {
                    guard let p = index[norm(h.name)] else { continue }
                    mentions[p, default: 0] += 1
                    windows[p, default: []].insert(Int((line.start - t0) / 1800))
                }
            }
            return (mentions, windows, words)
        }
        var perThousand: Double?, recurring: Int?
        if reach >= 3600 {
            let hour = counted(hours: 1)
            perThousand = Double(hour.mentions.values.reduce(0, +)) / max(Double(hour.words) / 1000, 1e-9)
        }
        if reach >= 7200 {
            let two = counted(hours: 2)
            recurring = two.mentions.filter { $0.value >= 10 && (two.windows[$0.key]?.count ?? 0) >= 3 }.count
        }
        return (perThousand, recurring)
    }

    /// A silence longer than this between two heard words is a hole: words not heard yet, not a pause in the reading.
    static let longestHole = 60.0

    /// book_kind.py's `norm`: lower case, anything but a to z and 0 to 9 as a space, single spaces.
    static func norm(_ s: String) -> String { Spelling.norm(s) }

    public static func read(_ url: URL) -> Story? {
        // Of a removed book it is kept small.
        guard let data = (try? Data(contentsOf: url)) ?? RemovedKeep.unpacked(url) else { return nil }
        return try? JSONDecoder().decode(Story.self, from: data)
    }

    public func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// Whether music or sound plays under a book's voice, measured on stretches spread evenly through it.
public enum MusicMeasure {
    public static let stretches = 10
    public static let seconds = 60.0
    /// With fewer stretches read than this, there is no verdict.
    public static let fewest = 5

    /// A majority of the stretches read, ties false. Nil when fewer than `fewest` could be read.
    public static func verdict(_ votes: [Bool]) -> Bool? {
        guard votes.count >= fewest else { return nil }
        return votes.filter { $0 }.count * 2 > votes.count
    }

    /// What a new story keeps: the old story's music once it has been measured, without measuring again; else a new measure
    /// when it gives a verdict; else false, not measured, to be measured again next time.
    public static func kept(old: Story?, measure: () -> Bool?) -> (music: Bool, measured: Bool) {
        if let old, old.musicMeasured { return (old.music, true) }
        if let music = measure() { return (music, true) }
        return (false, false)
    }

    /// One vote for each stretch whose audio could be read: each stretch's own quietest moments against its voice, with
    /// `Pauses.find` given no speech level. A stretch across two files is read from the file holding more of it.
    public static func votes(_ book: Book, folder: URL) -> [Bool] {
        let duration = book.duration
        guard duration > 0 else { return [] }
        var votes: [Bool] = []
        for i in 0..<stretches {
            let middle = duration * (Double(i) + 0.5) / Double(stretches)
            let range = max(0, middle - seconds / 2)...min(duration, middle + seconds / 2)
            guard let part = book.stretches(of: range).max(by: { $0.to - $0.from < $1.to - $1.from }) else { continue }
            let url = folder.appending(path: book.files[part.file].name)
            guard let read = try? readSamples(url, from: part.from, to: part.to), !read.samples.isEmpty else { continue }
            votes.append(Pauses.musicBed(Pauses.find(in: read.samples, rate: read.rate, offset: 0).loudness))
        }
        return votes
    }
}

/// Heard words as sentences, for the last line of a scene and for what came before.
public enum Sentences {
    /// Words that end with a full stop without ending a sentence.
    static let short: Set<String> = ["mr", "mrs", "ms", "dr", "st", "sr", "jr", "gen", "col", "capt", "lt", "sgt", "adm", "prof"]
    static let closers: Set<Character> = ["\"", "'", "\u{201D}", "\u{2019}", ")", "]"]

    /// The sentences of these words, in order, each with its first word's start and last word's end. A sentence ends with a word
    /// that ends in ".", "!", "?" or "…" (a closing quote or bracket after it allowed), but not with "Mr.", "Dr." and the like,
    /// nor with a single capital letter and a full stop ("J."). Words after the last end make a sentence of their own.
    public static func split(_ words: [TimedWord]) -> [(text: String, start: Double, end: Double)] {
        var out: [(text: String, start: Double, end: Double)] = [], current: [TimedWord] = []
        func close() {
            guard let first = current.first, let last = current.last else { return }
            out.append((current.map(\.text).joined(separator: " "), first.start, last.end))
            current = []
        }
        for word in words {
            current.append(word)
            if ends(word.text) { close() }
        }
        close()
        return out
    }

    static func ends(_ text: String) -> Bool {
        var t = Substring(text)
        while let c = t.last, closers.contains(c) { t = t.dropLast() }
        guard let mark = t.last, ".!?\u{2026}".contains(mark) else { return false }
        if mark == "." {
            let body = t.dropLast().drop { !$0.isLetter && !$0.isNumber }
            if short.contains(body.lowercased()) { return false }
            if body.count == 1, let c = body.first, c.isUppercase { return false }
        }
        return true
    }
}

/// For a book whose EPUB is lined up with the audio: each hit takes the EPUB's spelling where the text near the same moment has
/// a word written with a capital that differs from it only by spelling (`Spelling.sameSpelling`), the nearest to that moment.
/// A hit carries the start of its line, not of its word, so the words looked at run from a few before that moment to `ahead`
/// after it. A word of the hit that the text has as it is stays, and so does every hit where the map knows nothing of the text.
public func correctSpellings(_ hits: [NameHit], text: BookText, map: TextMap) -> [NameHit] {
    let behind = 3, ahead = 60
    let units = text.text.utf16
    func written(_ i: Int) -> String {
        let r = text.ranges[i]
        return String(units[units.index(units.startIndex, offsetBy: r.lowerBound)..<units.index(units.startIndex, offsetBy: r.upperBound)]) ?? text.words[i]
    }
    return hits.map { hit in
        guard let at = map.word(atTime: hit.at), !text.words.isEmpty else { return hit }
        let near = max(0, at - behind)..<min(text.words.count, at + ahead + 1)
        guard !near.isEmpty else { return hit }
        let words = Set(near.map { text.words[$0] })
        var fixed = hit
        fixed.name = hit.name.split(separator: " ", omittingEmptySubsequences: false).map { part -> String in
            // Only the letters are compared and replaced: "Gerasimof's" becomes "Gerasimov's".
            guard let from = part.firstIndex(where: \.isLetter) else { return String(part) }
            var to = part.index(after: from)
            while to < part.endIndex, part[to].isLetter { to = part.index(after: to) }
            let core = String(part[from..<to])
            if words.contains(core.lowercased()) { return String(part) }
            // The nearest word written with a capital, as a name is.
            let found = near.filter { i in Spelling.sameSpelling(core, text.words[i]) && written(i).first?.isUppercase == true }
            guard let i = found.min(by: { abs($0 - at) < abs($1 - at) }) else { return String(part) }
            return String(part[..<from]) + written(i) + String(part[to...])
        }.joined(separator: " ")
        return fixed
    }
}

/// The spellings `correctSpellings` changed, old to new, as the story has them, and word by word, so what the listener kept can follow.
public func respellings(_ before: [NameHit], _ after: [NameHit]) -> [String: String] {
    var votes: [String: Tally] = [:]
    for (a, b) in zip(before, after) where a.name != b.name {
        let x = Spelling.clean(a.name), y = Spelling.clean(b.name)
        guard !x.isEmpty, !y.isEmpty, x != y else { continue }
        votes[x, default: Tally()].add(y)
        let xs = Spelling.words(x), ys = Spelling.words(y)
        if xs.count > 1, xs.count == ys.count { for (p, q) in zip(xs, ys) where p != q { votes[p, default: Tally()].add(q) } }
    }
    return votes.mapValues(\.lead)
}
