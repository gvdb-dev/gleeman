import GleemanKit
import SwiftUI

/// "11:48 pm" or "23:48", as this iPhone writes the time.
private func clockTime(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened).lowercased() }
/// The same without its "pm", where that has just been said.
private func shortTime(_ date: Date) -> String { date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) }

/// The hours of a night: "10 pm" and "6 am", or "22:00" and "6:00".
func nightWords(_ night: NightHours) -> (from: String, to: String) {
    func hour(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        let short = DateFormatter()
        short.setLocalizedDateFormatFromTemplate("j")
        // Where the day has 24 hours "22" alone does not say it is a time.
        return short.dateFormat.contains("a") ? short.string(from: date).lowercased() : date.formatted(date: .omitted, time: .shortened)
    }
    return (hour(night.from), hour(night.to))
}

/// The look the cards over the cover share.
private struct CardGround: ViewModifier {
    let tone: Color

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 15).padding(.leading, 18).padding(.trailing, 16).padding(.bottom, 16)
            .background(tone.mix(with: .white, by: 0.18), in: .rect(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.17)))
            .shadow(color: .black.opacity(0.35), radius: 20, y: 18)
            .foregroundStyle(.white)
    }
}

/// The morning after the sleep timer stopped the book: back to the last touch, or find the spot. It never says "asleep at": a touch is all Gleeman knows.
struct MorningCard: View {
    let model: Model
    let book: Book
    let tone: Color
    let find: () -> Void

    var body: some View {
        if let morning = model.comeback.morning {
            let time = clockTime(morning.began), chapter = book.chapter(at: morning.from).title
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "moon.fill").font(.system(size: 14)).accessibilityHidden(true)
                    Text(morningTitle(stopped: morning.stopped)).font(.system(size: 17, weight: .bold)).tracking(-0.2).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { model.comeback.dismiss(book.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                            .background(.white.opacity(0.12), in: .circle).opacity(0.9)
                            .padding(7).contentShape(.circle).padding(-7)
                    }
                    .accessibilityLabel("Close")
                }
                Text(morning.touched ? "You last touched Gleeman at \(time)\(chapter == book.title ? "" : ", in \(chapter)")." : "This book began by itself at \(time).")
                    .font(.system(size: 15)).opacity(0.8).fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                if let line = model.comeback.morningLine {
                    Text("\u{201C}\(line)\u{201D}").font(.system(size: 16.5, design: .serif)).lineSpacing(4).foregroundStyle(.white.opacity(0.93))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 9)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { play(morning, time); spot }
                    VStack(alignment: .leading, spacing: 10) { play(morning, time); spot }
                }
                .padding(.top, 14)
            }
            .modifier(CardGround(tone: tone))
        }
    }

    private func play(_ morning: Morning, _ time: String) -> some View {
        Button { model.player.play(from: morning.from) } label: {
            HStack(spacing: 8) {
                Image(systemName: "play.fill").font(.system(size: 13))
                Text("Play from \(shortTime(morning.began))").font(.system(size: 15, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 16).frame(height: 40).background(.white, in: .capsule)
            .foregroundStyle(Color(red: 0.063, green: 0.082, blue: 0.078))
        }
        .accessibilityLabel("Play from \(time)")
    }

    private var spot: some View {
        Button(action: find) {
            Text("Find the spot \u{203A}").font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.horizontal, 16).frame(height: 40)
                .background(.white.opacity(0.14), in: .capsule)
        }
        .accessibilityLabel("Find the spot")
    }
}

/// Just after the sleep timer stopped the book, while a shake still starts it again.
struct ShakeCard: View {
    let length: String
    let tone: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "moon.fill").font(.system(size: 14)).accessibilityHidden(true)
                Text("The sleep timer stopped the book").font(.system(size: 17, weight: .bold)).tracking(-0.2)
            }
            Text("Shake your iPhone for another \(length), or press play.").font(.system(size: 15)).opacity(0.8).fixedSize(horizontal: false, vertical: true)
        }
        .modifier(CardGround(tone: tone))
        .accessibilityElement(children: .combine)
        .onAppear { AccessibilityNotification.Announcement("The sleep timer stopped the book. Shake your iPhone for another \(length), or press play.").post() }
    }
}

/// Lines from after the last touch, four at a time and in order, so nothing further on is given away. Where there are no words, a few seconds to listen to.
struct SpotFinder: View {
    let model: Model
    let book: Book
    let done: () -> Void
    @State private var morning: Morning?
    @State private var spots: [Morning.Spot]?
    @State private var page = 0
    private static let shown = 4, clip = 8.0

    var body: some View {
        let words = spots?.contains { $0.line != nil } != false
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 12) {
                        Text(words ? "What\u{2019}s the last line you remember?" : "What\u{2019}s the last bit you remember?")
                            .font(.system(size: 25, weight: .bold)).tracking(-0.4).padding(.top, 8).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Button(action: done) {
                            Text("Done").font(.system(size: 16, weight: .semibold)).padding(.horizontal, 16).frame(height: 44)
                                .background(Theme.field, in: .capsule).foregroundStyle(Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(words ? "Tap it, and the book plays from there." : "No words yet, so listen to a few seconds.")
                        .font(.system(size: 15.5)).foregroundStyle(.secondary).padding(.top, 8).padding(.bottom, 16)
                    if let spots {
                        let now = Array(spots.dropFirst(page * Self.shown).prefix(Self.shown)), more = spots.count > (page + 1) * Self.shown
                        VStack(spacing: 0) {
                            ForEach(now) { spot in
                                if let line = spot.line { said(spot, line) } else { heard(spot) }
                                if spot.id != now.last?.id { Divider().padding(.leading, 16) }
                            }
                        }
                        .background(Theme.card, in: .rect(cornerRadius: 22)).id("top")
                        Button {
                            model.previously.stop()
                            guard more else {
                                // Awake to the end after all: the book stays where the timer stopped it.
                                model.comeback.dismiss(book.id)
                                return done()
                            }
                            page += 1
                            scroll.scrollTo("top", anchor: .top)
                            AccessibilityNotification.ScreenChanged().post()
                        } label: {
                            Text("I remember all of these").font(.system(size: 16.5, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 52)
                                .background(Color.primary, in: .capsule).foregroundStyle(Theme.ground)
                        }
                        .buttonStyle(.plain).padding(.top, 16)
                        Text(more ? "Shows the next \(["one", "two", "three", "four"][min(Self.shown, spots.count - (page + 1) * Self.shown) - 1]). Nothing further on is shown until you ask, so the story isn\u{2019}t given away."
                             : "These are the last. The book then stays where the timer stopped it.")
                            .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 12).padding(.horizontal, 14)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 30)
            }
        }
        .background(Theme.ground)
        .task {
            // The one the card showed: it is kept here, as it goes from the player once anything is played.
            guard spots == nil, let made = model.comeback.morning else { return }
            let words = await WordsFromAudio.shared.load(model, book.id)?.words ?? []
            morning = made
            spots = await Self.find(made, words)
        }
        .onDisappear { model.previously.stop() }
    }

    @concurrent private nonisolated static func find(_ morning: Morning, _ words: [TimedWord]) async -> [Morning.Spot] { morning.spots(words: words) }

    private func go(_ spot: Morning.Spot) {
        model.previously.stop()
        model.player.play(from: spot.place)
        done()
    }

    private func said(_ spot: Morning.Spot, _ line: String) -> some View {
        Button { go(spot) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(shortTime(spot.time)).accessibilityLabel(clockTime(spot.time)).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                Text("\u{201C}\(line)\u{201D}").font(.system(size: 17, design: .serif)).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16).padding(.vertical, 14).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Plays from here")
    }

    private func heard(_ spot: Morning.Spot) -> some View {
        let previously = model.previously, end = min(spot.place + Self.clip, morning?.to ?? spot.place)
        let on = previously.range == spot.place...max(spot.place, end) && (previously.playing || previously.preparing)
        return HStack(spacing: 14) {
            Button { on ? previously.stop() : previously.play(model, book, spot.place...max(spot.place, end)) } label: {
                Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 14)).frame(width: 44, height: 44)
                    .background(on ? Color.primary : Theme.field, in: .circle).foregroundStyle(on ? Theme.ground : Color.primary)
            }
            .buttonStyle(.plain).accessibilityLabel(on ? "Stop" : "Listen to \(clockTime(spot.time))")
            VStack(alignment: .leading, spacing: 2) {
                Text(clockTime(spot.time)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                Text(on ? "Playing" : placeWords(spot.place, chapters: book.chapters, bookTitle: book.title))
                    .font(.system(size: 13.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { go(spot) } label: {
                Text("Play from here").font(.system(size: 14.5, weight: .semibold)).padding(.horizontal, 14).frame(height: 36).overlay(Capsule().stroke(Theme.hair)).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Play from \(clockTime(spot.time))")
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }
}
