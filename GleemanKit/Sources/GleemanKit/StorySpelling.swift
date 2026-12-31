import Foundation

// Spelling rules for grouping a book's names into people: a port of the research's `names.py` (clean, agency,
// INSTITUTION) and `linker.py` (sound, skeleton, core, given, family_clash, same_spelling), rounds 7 to 22.
// Python's `re` patterns are kept as written and run with NSRegularExpression (ICU), which reads them the same way.

/// A regular expression, compiled once. NSRegularExpression is safe to share between threads.
struct Rx: @unchecked Sendable {
    let re: NSRegularExpression

    init(_ pattern: String, ignoreCase: Bool = false) {
        // The patterns are fixed in code or built from escaped names, so they always compile.
        re = try! NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : [])
    }

    /// The whole of what is looked through. Every look through a text comes by here, so the making of a story rests here too.
    private func all(_ s: String) -> NSRange {
        StoryWork.current?.breathe()
        return NSRange(s.startIndex..., in: s)
    }

    /// Python's `re.search`.
    func search(_ s: String) -> Bool { re.firstMatch(in: s, range: all(s)) != nil }

    /// Python's `len(re.findall(...))`.
    func count(_ s: String) -> Int { re.numberOfMatches(in: s, range: all(s)) }

    /// Python's `re.findall` for a pattern with groups: each match's groups, in order.
    func groups(_ s: String) -> [[String]] {
        re.matches(in: s, range: all(s)).map { m in
            (1..<max(2, m.numberOfRanges)).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
        }
    }

    /// Python's `re.findall` for a pattern without groups: the matched text.
    func found(_ s: String) -> [String] {
        re.matches(in: s, range: all(s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } }
    }

    /// Every match: its range and its first group.
    func matches(_ s: String) -> [(range: Range<String.Index>, group: String)] {
        re.matches(in: s, range: all(s)).compactMap { m in
            guard let r = Range(m.range, in: s), let g = Range(m.range(at: m.numberOfRanges > 1 ? 1 : 0), in: s) else { return nil }
            return (r, String(s[g]))
        }
    }

    /// Python's `re.sub`, with `$1` for a group.
    func replace(_ s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: all(s), withTemplate: template)
    }

    static func escape(_ s: String) -> String { NSRegularExpression.escapedPattern(for: s) }
}

/// Python's `collections.Counter`, in the order spellings were first counted: ties go to the first counted, as
/// `most_common` does, which the research's choices depend on.
struct Tally: Equatable, Sendable {
    private(set) var keys: [String] = []
    private(set) var counts: [String: Int] = [:]

    init() {}

    init(_ pairs: [(String, Int)]) { for (k, n) in pairs { add(k, n) } }

    subscript(_ key: String) -> Int { counts[key] ?? 0 }

    mutating func add(_ key: String, _ n: Int = 1) {
        if counts[key] == nil { keys.append(key) }
        counts[key, default: 0] += n
    }

    mutating func update(_ other: Tally) { for k in other.keys { add(k, other[k]) } }

    var total: Int { counts.values.reduce(0, +) }
    var isEmpty: Bool { keys.isEmpty }
    var items: [(String, Int)] { keys.map { ($0, counts[$0]!) } }

    /// Highest first; ties in the order first counted.
    func mostCommon() -> [(String, Int)] {
        keys.enumerated().sorted { a, b in
            let ka = counts[a.element]!, kb = counts[b.element]!
            return ka != kb ? ka > kb : a.offset < b.offset
        }.map { ($0.element, counts[$0.element]!) }
    }

    /// The commonest key (the first counted of equals).
    var lead: String {
        var best = keys[0]
        for k in keys.dropFirst() where counts[k]! > counts[best]! { best = k }
        return best
    }
}

enum Spelling {
    // names.py:5
    static let nameTitles: Set<String> = ["colonel", "general", "major", "lieutenant", "mr", "mrs", "miss", "captain", "comrade", "chairman",
                                          "sergeant", "sarge", "uncle", "doctor", "dr", "sir", "admiral", "commander", "chief", "private", "corporal"]
    // names.py:7
    static let institution = Rx(#"\b(centre|center|station|tower|command|control|airport|dispatch|base|institute|"#
        + #"committee|directorate|army|navy|air force|ministry|project|regiment|company|center)\b"#, ignoreCase: true)
    // names.py:9
    static let speech = #"(said|asked|told|thought|replied|answered|shouted|screamed|called|whispered|noted|observed|insisted|"#
        + #"admitted|announced|explained|swore|wondered|realized|knew|saw|watched|looked|turned|ran|went|took|"#
        + #"pointed|reached|nodded|smiled|grabbed|fired|led|moved|got|had|was|did|felt|heard|"#
        // The same in the present tense, for books told in it (20 Dec 2026).
        + #"says|asks|tells|thinks|replies|answers|shouts|screams|calls|whispers|notes|observes|insists|"#
        + #"admits|announces|explains|swears|wonders|realizes|knows|sees|watches|looks|turns|runs|goes|takes|walks|"#
        + #"points|reaches|nods|smiles|grabs|fires|leads|moves|gets|has|is|does|feels|hears)"#
    static let spatial = #"(at|to|from|in|into|through|toward|towards|near|over|via|onto|of)"#

    // linker.py:10, 11, 40 to 43
    static let patro = Rx(#"(ovitch|evitch|ovich|evich|ovna|evna|vitch|ivitch)$"#, ignoreCase: true)
    static let particle: Set<String> = ["von", "van", "de", "del", "la", "le", "mac", "mc"]
    static let titles: Set<String> = ["colonel", "captain", "major", "general", "marshal", "lieutenant", "sergeant", "admiral", "comrade",
                                      "mister", "mr", "mrs", "doctor", "dr", "chairman", "president", "secretary", "herr", "chief"]
    static let fem = Rx(#"(ova|eva|ina|aya|skaya)$"#, ignoreCase: true)
    static let masc = Rx(#"(ov|ev|off|eff|in|sky|skiy)$"#, ignoreCase: true)

    static func words(_ s: String) -> [String] { s.split(whereSeparator: \.isWhitespace).map(String.init) }

    /// Python's `str.strip(chars)`.
    static func strip(_ s: String, _ chars: Set<Character>) -> String {
        var t = Substring(s)
        while let c = t.first, chars.contains(c) { t.removeFirst() }
        while let c = t.last, chars.contains(c) { t.removeLast() }
        return String(t)
    }

    /// Python's `str.isupper()`: has a cased letter and no lowercase one.
    static func isUpper(_ s: String) -> Bool { s.contains { $0.isUppercase } && !s.contains { $0.isLowercase } }

    private static let dashOrSpace = Rx(#"[\s\-]+"#)
    private static let possessive = Rx(#"'s$"#)

    /// The name without titles or a possessive ("Colonel Von Eyck's" is "Von Eyck"). names.py:15.
    /// A curly apostrophe is read as a straight one, as the phone's recogniser may write either.
    static func clean(_ n: String) -> String {
        let n = n.replacingOccurrences(of: "\u{2019}", with: "'")
        let parts = dashOrSpace.replace(strip(n, [" ", ".", ",", "'"]), with: "\u{0}").split(separator: "\u{0}").map(String.init)
        return parts.filter { !$0.isEmpty && !nameTitles.contains(strip($0.lowercased(), ["."])) }
            .map { possessive.replace($0, with: "") }
            .joined(separator: " ")
    }

    /// A heard word as `clean` writes it, but keeping titles: "Jean-Paul's," is "Jean Paul".
    static func bare(_ word: String) -> String {
        // Nearly every word is plain ASCII, and the whole book is read this way: its bytes are looked at as they are.
        var word = word
        let quick: String?? = word.withUTF8 { u in
            func plain(_ c: UInt8) -> Bool { (c | 32) &- 97 < 26 || c &- 48 < 10 }
            var split = false
            for c in u {
                if c >= 128 { return nil }
                if c == 45 || c == 32 || (c >= 9 && c <= 13) || (c >= 28 && c <= 31) { split = true }
            }
            var from = 0, to = u.count
            while from < to, !plain(u[from]) { from += 1 }
            while to > from, !plain(u[to - 1]) { to -= 1 }
            if to - from >= 2, u[to - 1] == 115, u[to - 2] == 39 { to -= 2 }
            return split ? .some(nil) : .some(String(decoding: u[from..<to], as: UTF8.self))
        }
        if case .some(.some(let found)) = quick { return found }
        let letters = word.replacingOccurrences(of: "\u{2019}", with: "'").drop { !$0.isLetter && !$0.isNumber }
        var t = letters
        while let c = t.last, !c.isLetter, !c.isNumber { t.removeLast() }
        if t.hasSuffix("'s") { t.removeLast(2) }
        return t.split { $0 == "-" || $0.isWhitespace }.joined(separator: " ")
    }

    /// Lowercase letters, digits and single spaces. book_graph.py:22.
    static func norm(_ s: String) -> String {
        let t = String(s.lowercased().map { c -> Character in
            (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == " " ? c : " "
        })
        return words(t).joined(separator: " ")
    }

    /// The parts of the text within 80 characters of a use of the name, in order, with a bar between them: all `agency` looks at.
    /// Searching these in place of a whole chapter for each name takes half the time off a long book.
    private static func around(_ name: String, _ text: String) -> String {
        let t = text as NSString
        var out = "", from = 0, start = -1, end = -1
        while from < t.length {
            let r = t.range(of: name, options: .literal, range: NSRange(location: from, length: t.length - from))
            if r.location == NSNotFound { break }
            from = r.location + max(1, r.length)
            let a = max(0, r.location - 80), b = min(t.length, r.location + r.length + 80)
            if a <= end { end = b; continue }
            if end > 0 { out += t.substring(with: NSRange(location: start, length: end - start)) + "|" }
            (start, end) = (a, b)
        }
        if end > 0 { out += t.substring(with: NSRange(location: start, length: end - start)) }
        return out
    }

    /// +1 for each speech or agency frame around the name, -1 for each place frame. names.py:33.
    static func agency(_ name: String, _ text: String) -> Int {
        let n = Rx.escape(name), text = around(name, text)
        if text.isEmpty { return 0 }
        var s = 0
        s += Rx(#"\b\#(n)(?:'s)?\s+\#(speech)\b"#).count(text)
        s += Rx(#"\b\#(speech)\s+(?:the\s+)?(?:\w+\s+)?\#(n)\b"#).count(text)
        s += Rx(#"(?:^|[.!?]\s+)\#(n),"#).count(text)
        s += Rx(#",\s+\#(n)[.!?]"#).count(text)
        s -= Rx(#"\b\#(spatial)\s+(?:the\s+)?\#(n)\b"#).count(text)
        return s
    }

    // linker.py:14 to 29
    /// ph as f, ff as v, w as v, ck as k, c and q as k, th as t, z as s, in that order, each over the whole name.
    /// Written as passes over the letters, as it runs for every pair of spellings compared.
    static func sound(_ n: String) -> String {
        func pass(_ s: [Character], _ pair: (Character, Character), _ to: Character) -> [Character] {
            var out: [Character] = [], i = 0
            out.reserveCapacity(s.count)
            while i < s.count {
                if i + 1 < s.count && s[i] == pair.0 && s[i + 1] == pair.1 { out.append(to); i += 2 } else { out.append(s[i]); i += 1 }
            }
            return out
        }
        var s = Array(n.lowercased())
        s = pass(s, ("p", "h"), "f")
        s = pass(s, ("f", "f"), "v")
        s = s.map { $0 == "w" ? "v" : $0 }
        s = pass(s, ("c", "k"), "k")
        s = s.map { $0 == "c" || $0 == "q" ? "k" : $0 }
        s = pass(s, ("t", "h"), "t")
        return String(s.map { $0 == "z" ? "s" : $0 })
    }

    /// A final e, a or h after three letters is dropped ("Katrine" is "Katrin"): `(?<=[a-z]{3})[eah]$`, without a regex,
    /// as it runs for every pair of spellings compared.
    static func stripSilent(_ n: String) -> String {
        let s = Array(n.lowercased())
        guard s.count >= 4, "eah".contains(s[s.count - 1]), s[(s.count - 4)..<(s.count - 1)].allSatisfy({ $0 >= "a" && $0 <= "z" }) else {
            return String(s)
        }
        return String(s.dropLast())
    }

    static func skeleton(_ n: String) -> String { StoryWork.current?.skeleton(n) { findSkeleton(n) } ?? findSkeleton(n) }

    private static func findSkeleton(_ n: String) -> String {
        let s = sound(stripSilent(n))
        guard let first = s.first else { return "" }
        return String(first) + s.dropFirst().filter { !"aeiouy".contains($0) }
    }

    /// Vowel runs as "a", then repeated letters once: `re.sub('[aeiouy]+', 'a', ...)`, then `re.sub(r'(.)\1+', r'\1', ...)`.
    /// Every vowel as "a" with repeats collapsed gives the same, without a regex.
    static func keyEnd(_ n: String) -> String { StoryWork.current?.end(n) { findKeyEnd(n) } ?? findKeyEnd(n) }

    private static func findKeyEnd(_ n: String) -> String {
        var out: [Character] = []
        for c in sound(stripSilent(n)) {
            let k: Character = "aeiouy".contains(c) ? "a" : c
            if out.last != k { out.append(k) }
        }
        return String(out)
    }

    /// The part of a name to compare: patronymics dropped, a particle kept with its surname. linker.py:32.
    static func core(_ name: String) -> (token: String, kind: String) {
        let t = words(name)
        guard let last = t.last else { return (name, "single") }
        if t.count == 2 && patro.search(t[1]) { return (t[0], "first") }
        if t.count >= 2 && particle.contains(t[t.count - 2].lowercased()) { return (t[t.count - 2] + last, "last") }
        return (last, t.count > 1 ? "last" : "single")
    }

    /// The first name of a full name, or nil for titles, patronymics and single words. linker.py:46.
    static func given(_ n: String) -> String? {
        let t = words(n)
        if t.count < 2 || titles.contains(t[0].lowercased()) || (patro.search(t[1]) && t.count == 2) { return nil }
        if particle.contains(t[t.count - 2].lowercased()) && t.count == 2 { return nil }
        return t[0]
    }

    static func sameFirst(_ a: String, _ b: String) -> Bool {
        a.lowercased() == b.lowercased() || (min(a.count, b.count) >= 5 && keyEnd(a) == keyEnd(b)) || sameSpelling(a, b)
    }

    /// Two first names on one surname are two people; so are feminine and masculine forms of a surname. linker.py:58.
    static func familyClash(_ n: String, _ g: [String]) -> Bool {
        guard let s = words(n).last, let lead = g.first.flatMap({ words($0).last }) else { return false }
        if (fem.search(s) && !fem.search(lead) && masc.search(lead)) || (fem.search(lead) && !fem.search(s) && masc.search(s)) { return true }
        guard let f = given(n) else { return false }
        return g.contains { m in given(m).map { !sameFirst(f, $0) } ?? false }
    }

    /// Two spellings of one name, as a recogniser might write it. linker.py:68.
    static func sameSpelling(_ a: String, _ b: String) -> Bool { StoryWork.current?.same(a, b) { findSame(a, b) } ?? findSame(a, b) }

    private static func findSame(_ a: String, _ b: String) -> Bool {
        if a.lowercased() == b.lowercased() { return true }
        if min(a.count, b.count) < 5 { return false }
        let sa = skeleton(a), sb = skeleton(b)
        if jaroWinkler(String(keyEnd(a).reversed()), String(keyEnd(b).reversed())) >= 0.88
            && levenshtein(sa, sb) <= max(sa.count, sb.count) / 4 { return true }
        let pair = [keyEnd(a), keyEnd(b)].sorted { $0.count < $1.count }
        let ka = pair[0], kb = pair[1]
        if ka.count >= 4 && kb.hasPrefix(ka) && kb.count - ka.count <= 1 { return true }
        return sa.count >= 4 && sa == sb
    }

    /// jellyfish's `jaro_winkler_similarity` (no long tolerance), as the research ran it.
    static func jaroWinkler(_ x: String, _ y: String) -> Double {
        let s1 = Array(x), s2 = Array(y)
        if s1.isEmpty || s2.isEmpty { return 0 }
        let minLen = min(s1.count, s2.count)
        let range = max(0, max(s1.count, s2.count) / 2 - 1)
        var f1 = [Bool](repeating: false, count: s1.count), f2 = [Bool](repeating: false, count: s2.count)
        var common = 0
        for (i, c) in s1.enumerated() {
            let low = max(0, i - range), hi = min(i + range, s2.count - 1)
            if low > hi { continue }
            for j in low...hi where !f2[j] && s2[j] == c {
                f1[i] = true; f2[j] = true; common += 1
                break
            }
        }
        if common == 0 { return 0 }
        var k = 0, trans = 0
        for i in s1.indices where f1[i] {
            var j = k
            while j < s2.count {
                if f2[j] { k = j + 1; break }
                j += 1
            }
            if s1[i] != s2[min(j, s2.count - 1)] { trans += 1 }
        }
        trans /= 2
        let m = Double(common)
        var weight = (m / Double(s1.count) + m / Double(s2.count) + (m - Double(trans)) / m) / 3
        if weight > 0.7 {
            var i = 0
            while i < min(minLen, 4) && s1[i] == s2[i] { i += 1 }
            if i > 0 { weight += Double(i) * 0.1 * (1 - weight) }
        }
        return weight
    }

    static func levenshtein(_ x: String, _ y: String) -> Int {
        let a = Array(x), b = Array(y)
        if a.isEmpty { return b.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]
            row[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let old = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = old
            }
        }
        return row[b.count]
    }
}
