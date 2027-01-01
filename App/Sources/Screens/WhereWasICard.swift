import GleemanKit
import SwiftUI
import UIKit

/// What someone coming back to the open book is shown: the card on the cover after a break, and Where Was I?. Made when the
/// cover appears, before any new listening starts, and held while the card shows, so pressing play cannot change it.
@MainActor @Observable final class Comeback {
    /// The book it was made for.
    private(set) var book: UUID?
    /// The catch-up, nil until it has been made.
    private(set) var catchUp: CatchUp?
    /// Seconds since the pause that started the break; 0 while the book plays, nil when that pause is not known.
    private(set) var away: Double? = 0
    /// The book has heard words, so Where Was I? has something to show.
    private(set) var hasWords = false
    /// Names are shown: the book's Show Cast, or else its book rule.
    private(set) var castOn = false
    /// The break was long enough, and there are heard words before the place.
    private(set) var due = false
    /// The place it was made at: everything in it is from before this.
    private(set) var place = 0.0
    /// The pause that started the break.
    @ObservationIgnored private(set) var pausedAt = Date.distantPast
    /// Counts the catch-ups asked for, so only the newest one is kept when two are made at once.
    /// Where Was I? is open, so the catch-up is made however short the break was.
    @ObservationIgnored var asking = false
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    private var dismissals = Settings.cardDismissals

    /// The morning after the sleep timer stopped the book, and the line being read at the last touch. Nil when there is nothing to offer.
    private(set) var morning: Morning?
    private(set) var morningLine: String?

    /// Whether the morning card shows on this book's cover now. Never with the other card: that one is for a day away or more.
    func showsMorning(_ model: Model, _ book: Book) -> Bool {
        guard self.book == book.id, let morning, !dismissals.dismissed(book.id, pausedAt: morning.stopped) else { return false }
        return !model.player.isPlaying && model.justFinished != book.id && abs(model.player.place - morning.to) < 2
    }

    /// Whether the card shows on this book's cover now.
    func showsCard(_ model: Model, _ book: Book) -> Bool {
        cardDue(book.id) && !model.player.isPlaying && model.justFinished != book.id
    }

    private func cardDue(_ id: UUID) -> Bool {
        book == id && due && catchUp != nil && !dismissals.dismissed(id, pausedAt: pausedAt)
    }

    /// Makes the catch-up for the open book, unless the one held is for it and still right. The files are read off the main actor.
    /// `again` makes it even when the card on show would keep it: after the cast was edited or Show Cast was changed.
    func prepare(_ model: Model, _ book: Book, again: Bool = false) async {
        let player = model.player
        guard player.book?.id == book.id else { return }
        // A card on show keeps what it was made with, unless the place has moved: then it is made again at the new place,
        // still for the same break. Pressing play is what ends the break, not a move.
        if cardDue(book.id), place == player.place, !again { return }
        // One at a time, and one more after it however often it is asked for meanwhile: on a long book each takes seconds and a lot of
        // memory, and skipping about while paused asks every time.
        if let waiting { return await waiting.value }
        let before = running
        let task = Task {
            await before?.value
            running = waiting
            waiting = nil
            await make(model, book.id)
        }
        waiting = task
        await task.value
    }

    private func make(_ model: Model, _ id: UUID) async {
        let player = model.player
        guard let book = player.book, book.id == id else { return }
        let paused = player.pausedAt, place = player.place
        let away = comebackAway(pausedAt: paused, now: Self.now, playing: player.isPlaying)
        let morning = player.isPlaying ? nil : Morning(log: player.playLog, place: place, now: Self.now)
        // Back within the day there is no card: nothing is made until Where Was I? asks for it.
        if !asking, (away ?? 0) < CatchUpRule.cardAway {
            let words = await WordsFromAudio.shared.load(model, book.id)
            let line = morning?.touched == true ? await Self.line(morning, words?.words ?? []) : nil
            guard waiting == nil, player.book?.id == book.id else { return }
            if let morning, self.morning != morning { Task { await model.log.write("morning card", ["seconds": String(Int(morning.to - morning.from)), "line": line == nil ? "no" : "yes"]) } }
            self.morning = morning
            morningLine = line
            self.book = book.id
            pausedAt = paused
            self.place = place
            self.away = away
            catchUp = nil
            hasWords = words?.words.isEmpty == false
            due = false
            return
        }
        // Words made and not yet written are written first, as they are read from the file.
        await WordsFromAudio.shared.flush(model, book.id)
        let made = await Self.make(MapDoor(book, in: model.library), listened: player.listened, place: place, log: player.playLog,
                                   chapters: book.chapters, away: away, showCast: book.showCast, maps: model.bookMaps)
        // A newer one was asked for meanwhile (a second move, or coming back to the app): it is the one to keep.
        guard waiting == nil, player.book?.id == book.id else { return }
        self.book = book.id
        // Where Was I? opened on such a morning leaves its card as it is.
        if self.morning != morning { (self.morning, morningLine) = (morning, nil) }
        pausedAt = paused
        self.place = place
        self.away = away
        catchUp = made.catchUp
        hasWords = made.hasWords
        castOn = made.castOn
        due = made.due
        // Played while this was being made: that ended the break, so the card must not turn up at the next pause. It is
        // recorded at the pause that started this break, so the next break, which starts later, is not put away with it.
        if player.isPlaying || player.pausedAt != paused, cardDue(book.id) {
            dismissals.dismiss(book.id, now: paused)
            Settings.cardDismissals = dismissals
        }
        await model.log.write("catch-up made", ["away": away.map { String(Int($0)) } ?? "not known", "card": String(made.due), "cues": String(made.catchUp.cues.count),
                                                "changed": String(made.catchUp.changed.count), "cast": String(made.castOn)])
    }

    @concurrent private nonisolated static func line(_ morning: Morning?, _ words: [TimedWord]) async -> String? { morning?.spots(words: words).first?.line }

    /// Now, for measuring the break. A development build can move it on, to try a long break in the simulator without waiting
    /// (the `comebackClockAhead` setting, in seconds).
    private static var now: Date {
        #if DEBUG
        return Date.now.addingTimeInterval(UserDefaults.standard.double(forKey: "comebackClockAhead"))
        #else
        return Date.now
        #endif
    }

    /// What is known of a book's listening, whether or not it is the one in the player. Reading it changes nothing.
    struct Records: Sendable {
        var listened: Listened
        var place: Double
        var log: PlayLog
        var pausedAt: Date
        var playing: Bool
    }

    static func records(_ model: Model, _ book: Book) async -> Records {
        // Words made and not yet written are written first, as they are read from the file.
        await WordsFromAudio.shared.flush(model, book.id)
        let player = model.player
        if player.book?.id == book.id {
            return Records(listened: player.listened, place: player.place, log: player.playLog, pausedAt: player.pausedAt, playing: player.isPlaying)
        }
        let saved = await model.places.place(for: book.id), place = book.opening(at: saved.seconds)
        var log = await model.playLogs.log(for: book.id)
        // A stretch left open when the app was last stopped ended where it was last seen.
        if let open = log.open { log.stopped(at: open.to, now: open.ended) }
        var listened = await Task.detached { [url = model.library.home(for: book.id).appending(path: Listened.fileName)] in Listened.read(url) }.value
        if listened == nil {
            listened = Listened()
            listened?.firstOpen(at: place)
        }
        return Records(listened: listened ?? Listened(), place: place, log: log, pausedAt: saved.saved, playing: false)
    }

    /// The catch-up for any book, for its own page. The card's own one is left as it is.
    static func glance(_ model: Model, _ book: Book, _ records: Records) async -> (catchUp: CatchUp, due: Bool) {
        let away = comebackAway(pausedAt: records.pausedAt, now: now, playing: records.playing)
        let made = await make(MapDoor(book, in: model.library), listened: records.listened, place: records.place, log: records.log,
                              chapters: book.chapters, away: away, showCast: book.showCast, maps: model.bookMaps)
        return (made.catchUp, made.due)
    }

    /// Previously was offered on the book's own page, so the card does not offer it again for this break.
    func seen(_ id: UUID) {
        dismissals.dismiss(id, now: .now)
        Settings.cardDismissals = dismissals
    }

    /// The card is put away until the next break.
    func dismiss(_ id: UUID) {
        guard cardDue(id) || (book == id && morning != nil) else { return }
        dismissals.dismiss(id, now: .now)
        Settings.cardDismissals = dismissals
    }

    /// Books that are gone are let go of, so the record of cards put away stays small.
    func keep(only books: Set<UUID>) {
        var kept = dismissals
        kept.keep(only: books)
        guard kept != dismissals else { return }
        dismissals = kept
        Settings.cardDismissals = kept
    }

    /// The book was played: the card goes.
    func played(_ id: UUID) { dismiss(id) }

    /// A replay was heard to its end: if it was Previously, the card goes.
    func replayed(_ id: UUID, _ range: ClosedRange<Double>) {
        if id == book, range == catchUp?.replay { dismiss(id) }
    }

    @concurrent private nonisolated static func make(_ door: MapDoor, listened: Listened, place: Double, log: PlayLog, chapters: [Chapter],
                                                     away: Double?, showCast: Bool?, maps: Bool) async -> (catchUp: CatchUp, hasWords: Bool, castOn: Bool, due: Bool) {
        let words = HeardWords.recent(door.folder.appending(path: HeardWords.fileName))?.words ?? []
        // Missing before the story is first made: the catch-up then has no names. The listener's cast edits are made first,
        // so the names are the ones they gave.
        // With book maps off nobody is looked for: where its scenes are, for where to play again from, and the lines of the storylines
        // known before, with no names.
        let own = maps || words.isEmpty ? nil : Story.read(door.folder.appending(path: Story.fileName))
        let story = maps ? door.story(listened: listened, place: place, words: words) : words.isEmpty ? nil
            : Story.scenesOnly(words: words, chapters: chapters, music: own?.music ?? false, people: own?.people ?? [])
        let edits = maps ? door.edits(listened: listened, place: place) : CastEdits()
        let castOn = maps && GleemanKit.castOn(showCast: showCast, kind: story?.kind)
        let catchUp = GleemanKit.catchUp(story: story, words: words, listened: listened, place: place, log: log, chapters: chapters, away: away ?? 0,
                                         castOn: castOn, edits: edits)
        // With no pause known there is no break to come back from, so no card.
        let due = away.map { GleemanKit.showsCard(away: $0, words: words, place: place, listened: listened) } ?? false
        return (catchUp, !words.isEmpty, castOn, due)
    }
}

/// The card on the cover after a break: the last sentence heard, who was around, Previously and More. While Previously
/// plays, it plays here: a progress line, the words lit as they are spoken, Stop and More.
struct WhereWasICard: View {
    let model: Model
    let book: Book
    let tone: Color
    let more: () -> Void
    @State private var width: CGFloat = 0

    private static let quoteFont = UIFont(descriptor: UIFont.systemFont(ofSize: 16.5).fontDescriptor.withDesign(.serif)!, size: 16.5)
    private static let spacing: CGFloat = 4

    var body: some View {
        let comeback = model.comeback, previously = model.previously
        if let catchUp = comeback.catchUp {
            // Only the card's own replay plays in it; a line played from Where Was I? leaves the card as it is.
            let replaying = previously.book == book.id && previously.range != nil && previously.range == catchUp.replay && (previously.playing || previously.preparing)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(replaying ? "Previously" : "Where was I?").font(.system(size: 17, weight: .bold)).tracking(-0.2)
                    Spacer()
                    Button {
                        if replaying { previously.stop() }
                        comeback.dismiss(book.id)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                            .background(.white.opacity(0.12), in: .circle).opacity(0.9)
                            .padding(7).contentShape(.circle).padding(-7)
                    }
                    .accessibilityLabel("Close")
                }
                if replaying {
                    playing(catchUp)
                } else {
                    let line = catchUp.lastLines.joined(separator: " ")
                    Text(width > 0 ? "\u{201C}\(cutFromFront(line) { fits("\u{201C}\($0)\u{201D}") })\u{201D}" : "\u{201C}\(line)\u{201D}")
                        .font(.system(size: 16.5, design: .serif)).lineSpacing(Self.spacing).foregroundStyle(.white.opacity(0.93))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                        .padding(.top, 7)
                    if comeback.castOn, !catchUp.lastPeople.isEmpty {
                        Text(catchUp.lastPeople.joined(separator: " · ")).font(.system(size: 13.5, weight: .medium)).opacity(0.68).lineLimit(1).padding(.top, 8)
                    }
                }
                HStack(spacing: 10) {
                    if replaying {
                        pill(symbol: "stop.fill", title: "Stop", length: nil) { previously.stop() }
                    } else if let replay = catchUp.replay {
                        pill(symbol: "play.fill", title: "Previously", length: replay.upperBound - replay.lowerBound) { previously.play(model, book, replay) }
                    }
                    Button(action: more) {
                        Text("More \u{203A}").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 16).frame(height: 40).background(.white.opacity(0.14), in: .capsule)
                    }
                    .accessibilityLabel("More: Where was I?")
                }
                .padding(.top, 13)
            }
            .padding(.top, 15).padding(.leading, 18).padding(.trailing, 16).padding(.bottom, 16)
            .background(tone.mix(with: .white, by: 0.18), in: .rect(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.17)))
            .shadow(color: .black.opacity(0.35), radius: 20, y: 18)
            .foregroundStyle(.white)
        }
    }

    /// Previously playing: how far through it is, and the sentence being heard, lit word by word. A tap on the words goes there.
    @ViewBuilder private func playing(_ catchUp: CatchUp) -> some View {
        let previously = model.previously
        let total = previously.length > 0 ? previously.length : catchUp.replay.map { $0.upperBound - $0.lowerBound } ?? 0
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: geo.size.width * previously.progress)
                }
            }
            .frame(height: 3).padding(.top, 10)
            HStack {
                Text(Words.clock(previously.progress * total))
                Spacer()
                Text(Words.clock(total))
            }
            .font(.system(size: 12)).monospacedDigit().opacity(0.7)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Previously, \(Words.clock(previously.progress * total)) of \(Words.clock(total))")
        Text(lit(previously))
            .font(.system(size: 16.5, design: .serif)).lineSpacing(Self.spacing).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .contentShape(.rect)
            .onTapGesture { previously.goToWords() }
            .accessibilityAddTraits(.isButton).accessibilityHint("Goes there in the book")
    }

    /// The sentence being heard, its words lit up to the one being said.
    private func lit(_ previously: Previously) -> AttributedString {
        guard let start = previously.sentenceStart,
              let sentence = previously.sentences.first(where: { $0.start == start }) else { return AttributedString(previously.words) }
        var out = AttributedString()
        let words = previously.heard.filter { $0.start >= sentence.start && $0.start <= sentence.end }
        for (i, word) in words.enumerated() {
            var piece = AttributedString((i == 0 ? "" : " ") + word.text)
            piece.foregroundColor = word.start <= previously.at ? Color.white : Color.white.opacity(0.42)
            out += piece
        }
        return out
    }

    private func pill(symbol: String, title: String, length: Double?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13))
                Text(title).font(.system(size: 15, weight: .semibold))
                if let length { Text(Words.clock(length)).font(.system(size: 15, weight: .medium)).monospacedDigit().opacity(0.6) }
            }
            .padding(.horizontal, 16).frame(height: 40)
            .background(.white, in: .capsule)
            .foregroundStyle(Color(red: 0.063, green: 0.082, blue: 0.078))
        }
        .accessibilityLabel(length.map { "\(title), \(Words.length($0))" } ?? title)
    }

    /// Whether a quote fits in three lines of the card.
    private func fits(_ text: String) -> Bool {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = Self.spacing
        let height = NSAttributedString(string: text, attributes: [.font: Self.quoteFont, .paragraphStyle: style])
            .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        return height <= Self.quoteFont.lineHeight * 3 + Self.spacing * 2 + 1
    }
}
