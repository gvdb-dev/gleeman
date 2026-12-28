import Foundation

/// One slider of the sound: a name for what it changes, and where in the sound it sits.
public struct SoundBand: Equatable, Sendable {
    public let name: String
    public let hertz: Double
    /// As written under the slider.
    public var pitch: String { hertz < 1000 ? "\(Int(hertz)) Hz" : "\((hertz / 100).rounded() / 10) kHz".replacingOccurrences(of: ".0 ", with: " ") }
}

/// The six sliders, low to high. The first and last reach to the ends of the sound.
public let soundBands = [
    SoundBand(name: "Rumble", hertz: 60), SoundBand(name: "Boom", hertz: 200), SoundBand(name: "Body", hertz: 500),
    SoundBand(name: "Words", hertz: 2500), SoundBand(name: "S sounds", hertz: 6000), SoundBand(name: "Air", hertz: 12000),
]

/// The most a slider goes either way, in dB.
public let soundReach = 12.0

public enum SoundPreset: String, Codable, CaseIterable, Sendable {
    case asRecorded, clearerVoice, lessBoom, warmer, softer, car, custom

    public var name: String {
        switch self {
        case .asRecorded: "As recorded"
        case .clearerVoice: "Clearer voice"
        case .lessBoom: "Less boom"
        case .warmer: "Warmer"
        case .softer: "Softer"
        case .car: "Car or noisy room"
        case .custom: "Custom"
        }
    }

    public var note: String {
        switch self {
        case .asRecorded: "The file as it is."
        case .clearerVoice: "Lifts the part of the voice that carries the words."
        case .lessBoom: "Thins a deep voice or a boomy room."
        case .warmer: "Fills out a thin or tinny recording."
        case .softer: "Takes the edge off hiss and sharp S sounds."
        case .car: "Clearer voice, and quiet words brought up."
        case .custom: "Your own settings."
        }
    }

    /// Where the six sliders sit, in dB.
    public var bands: [Double] {
        switch self {
        case .asRecorded, .custom: [0, 0, 0, 0, 0, 0]
        case .clearerVoice: [-6, -3, 0, 5, 2, 0]
        case .lessBoom: [-8, -6, -2, 0, 0, 0]
        case .warmer: [2, 4, 2, 0, -2, -3]
        case .softer: [0, 0, 0, -1, -6, -8]
        case .car: [-9, -4, 0, 5, 3, 0]
        }
    }

    /// Whether quiet words are also brought up.
    public var lifts: Bool { self == .car }
}

/// The sound chosen for a book, a narrator or all books.
public struct Sound: Codable, Equatable, Sendable {
    public var preset: SoundPreset
    /// Where the sliders sit when the preset is Custom.
    public var bands: [Double]
    /// The preset Custom was started from, which Reset goes back to.
    public var from: SoundPreset

    public init(_ preset: SoundPreset) {
        self.preset = preset
        bands = preset.bands
        from = preset == .custom ? .asRecorded : preset
    }

    private enum Key: String, CodingKey { case preset, bands, from }
    /// Another computer's too: whatever it says, there are as many sliders as Gleeman has, none beyond its reach.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init(try c.decode(SoundPreset.self, forKey: .preset))
        from = try c.decode(SoundPreset.self, forKey: .from)
        for (band, gain) in try c.decode([Double].self, forKey: .bands).prefix(bands.count).enumerated() { bands[band] = min(soundReach, max(-soundReach, gain)) }
    }

    public var gains: [Double] { preset == .custom ? bands : preset.bands }
    public var lifts: Bool { preset.lifts }
    public var isAsRecorded: Bool { !lifts && gains.allSatisfy { $0 == 0 } }

    /// The same sound with the sliders free to move.
    public func customised() -> Sound {
        guard preset != .custom else { return self }
        var custom = Sound(.custom)
        custom.bands = preset.bands
        custom.from = preset
        return custom
    }

    /// The sound with its sliders free to move, starting from a suggestion that is itself a set of sliders.
    /// Sliders the listener has already set are never replaced.
    public func customising(suggested: Sound?) -> Sound {
        if preset != .custom, let suggested, suggested.preset == .custom { return suggested }
        return customised()
    }

    /// The sound a tag in a book's file suggests, as VoxCarrel writes it. Nil for a tag that makes no sense.
    public static func suggestion(fromTag text: String) -> Sound? {
        guard let said = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let preset = (said["preset"] as? String).flatMap(SoundPreset.init(rawValue:)) else { return nil }
        guard preset == .custom else { return Sound(preset) }
        guard let bands = said["bands"] as? [NSNumber], bands.count == soundBands.count else { return nil }
        var sound = Sound(.custom)
        sound.from = (said["from"] as? String).flatMap(SoundPreset.init(rawValue:)).flatMap { $0 == .custom ? nil : $0 } ?? .asRecorded
        for (band, gain) in bands.enumerated() { sound.set(band: band, to: gain.doubleValue) }
        return sound
    }

    public mutating func set(band: Int, to gain: Double) {
        guard preset == .custom, bands.indices.contains(band) else { return }
        bands[band] = min(soundReach, max(-soundReach, (gain * 2).rounded() / 2))
    }

    public mutating func reset() {
        guard preset == .custom else { return }
        bands = from.bands
    }
}

public enum SoundScope: String, CaseIterable, Sendable {
    case book, narrator, all

    public var name: String {
        switch self {
        case .book: "This book"
        case .narrator: "This narrator"
        case .all: "All books"
        }
    }
}

public enum Narrators {
    /// The people a book says read it: "A, B", "A & B" and "A and B" are two.
    public static func names(_ said: String) -> [String] {
        var text = said
        for join in [";", "&", "/", " and ", " AND ", " And "] { text = text.replacingOccurrences(of: join, with: ",") }
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// The sounds chosen for all books and for narrators. A book's own is kept with the book.
public struct SoundChoices: Codable, Equatable, Sendable {
    public var all = Sound(.asRecorded)
    public var narrators: [String: Sound] = [:]

    public init() {}

    private func key(_ book: Book) -> String { book.narrator.trimmingCharacters(in: .whitespaces).lowercased() }

    /// A book read by one person. One read by two or more has no narrator sound: its own, or the one for all books.
    public func hasNarrator(_ book: Book) -> Bool { Narrators.names(book.narrator).count == 1 }
    private func narrator(_ book: Book) -> Sound? { hasNarrator(book) ? narrators[key(book)] : nil }

    /// The most specific wins: the book's own, then its narrator's, then the one for all books.
    public func sound(for book: Book) -> Sound { book.sound ?? narrator(book) ?? all }

    /// Where the sound a book plays with comes from.
    public func scope(for book: Book) -> SoundScope {
        book.sound != nil ? .book : narrator(book) != nil ? .narrator : .all
    }

    /// Chooses a sound for the book, its narrator or all books. Choosing for a wider group clears the narrower
    /// ones for this book, so that what was chosen is what is heard.
    public mutating func choose(_ sound: Sound, for scope: SoundScope, book: inout Book) {
        switch scope {
        case .book:
            book.sound = sound
        case .narrator:
            guard hasNarrator(book) else { book.sound = sound; return }
            narrators[key(book)] = sound
            book.sound = nil
        case .all:
            all = sound
            narrators[key(book)] = nil
            book.sound = nil
        }
    }
}

/// Everything the sound thread needs to know, in one number it can read without waiting.
public struct SoundState: Equatable, Sendable {
    public var gains: [Double]
    public var lifts: Bool
    /// Whether "Even out the volume" is on.
    public var evens: Bool
    /// Whether "Louder" is on.
    public var louder: Bool

    public init(sound: Sound, evens: Bool, louder: Bool = false) {
        gains = sound.gains
        lifts = sound.lifts
        self.evens = evens
        self.louder = louder
    }

    public init(packed: UInt64) {
        gains = soundBands.indices.map { Self.gain($0, in: packed) }
        lifts = Self.lifts(packed)
        evens = Self.evens(packed)
        louder = Self.louder(packed)
    }

    /// Nothing to do: the file plays as it is.
    public var isIdle: Bool { !lifts && !evens && !louder && gains.allSatisfy { $0 == 0 } }

    public var packed: UInt64 {
        var word: UInt64 = 0
        for (band, gain) in gains.prefix(soundBands.count).enumerated() where gain.isFinite { word |= UInt64(Int((min(soundReach, max(-soundReach, gain)) * 2).rounded()) + 24) << UInt64(band * 8) }
        if lifts { word |= 1 << 48 }
        if evens { word |= 1 << 49 }
        if louder { word |= 1 << 50 }
        return word
    }

    // These read one thing each and make nothing, for the sound thread.
    public static func gain(_ band: Int, in packed: UInt64) -> Double { Double(Int((packed >> UInt64(band * 8)) & 0xFF) - 24) / 2 }
    public static func lifts(_ packed: UInt64) -> Bool { packed & (1 << 48) != 0 }
    public static func evens(_ packed: UInt64) -> Bool { packed & (1 << 49) != 0 }
    public static func louder(_ packed: UInt64) -> Bool { packed & (1 << 50) != 0 }
}
