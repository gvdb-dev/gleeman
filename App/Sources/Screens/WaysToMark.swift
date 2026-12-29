import GleemanKit
import SwiftUI

/// What an empty marks screen shows: the ways to make a mark, so the first one is easy to find.
struct WaysToMark: View {
    let model: Model
    /// One card for all marks, with the whole list a tap away; the full list for a book's own marks.
    var short = false
    @AppStorage("nextTrackMarks") private var nextTrackMarks = false
    @AppStorage("lockScreenMark") private var lockScreenMark = true
    @State private var settings = false
    @State private var all = false

    var body: some View {
        VStack(spacing: 10) {
            if short {
                way(mark: true, "Press Mark while you listen", "Or use the lock screen, your headphones or Siri.", link: "All the ways") { all = true }
            } else {
                way(mark: true, "The Mark button", "Yellow, at the bottom of every screen and under the cover.")
                if lockScreenMark { way("lock.fill", "On the lock screen", "Mark without unlocking, next to play and pause.") }
                way("headphones", "Your headphones", nextTrackMarks ? "The next-track press makes a mark." : "The next-track press can make a mark instead.",
                    link: nextTrackMarks ? nil : "Turn it on") { settings = true }
                way("bubble.left.fill", "Siri", "\u{201C}Mark this in Gleeman.\u{201D}")
            }
        }
        .sheet(isPresented: $settings) { SettingsScreen(model: model) }
        .sheet(isPresented: $all) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Ways to mark").font(.system(size: 22, weight: .bold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                    WaysToMark(model: model)
                }
                .padding(22)
            }
            .background(Theme.paper).presentationDetents([.medium, .large])
        }
    }

    private func way(_ symbol: String = "", mark: Bool = false, _ title: String, _ detail: String, link: String? = nil, action: @escaping () -> Void = {}) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: mark ? "bookmark.fill" : symbol).font(.system(size: mark ? 15 : 16, weight: .semibold))
                .foregroundStyle(mark ? Theme.markInk : Color.secondary)
                .frame(width: 38, height: 38).background(mark ? Theme.mark : Theme.field, in: .rect(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15.5, weight: .semibold))
                Text(detail).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let link {
                    Button(action: action) { Text("\(link) \u{203A}").font(.system(size: 13.5, weight: .semibold)) }
                        .buttonStyle(.borderless).tint(Color(red: 0.165, green: 0.435, blue: 0.388)).padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 4)
        .accessibilityElement(children: .combine)
    }
}

extension Model {
    /// What a mark with no words yet says about them, or nil when it has words or none are coming.
    func waiting(_ mark: Mark, in book: Book) -> String? {
        guard mark.text.isEmpty, mark.textFrom == .none else { return nil }
        if !library.hasAudio(book) { return WordsWaiting.away }
        if transcriberKnown && !canTranscribe { return WordsWaiting.cannot }
        if notEnglish.contains(book.id) { return WordsWaiting.notEnglish }
        return WordsWaiting.coming
    }
}

/// A mark still waiting for its words: faint lines the shape of a mark, still, over one plain line saying why.
struct WordsWaiting: View {
    static let coming = "The words are on their way and appear here by themselves."
    static let away = "The words come when the book is back on this iPhone."
    static let cannot = "This iPhone can\u{2019}t turn speech into text yet. The mark is kept and still plays."
    static let notEnglish = "This book doesn\u{2019}t sound like English, and only English speech turns into text for now. The mark is kept and still plays."
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach([0.96, 0.88, 0.52], id: \.self) { width in
                RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)).frame(height: 13)
                    .padding(.trailing, (1 - width) * 300)
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if line == Self.coming { ProgressView().controlSize(.mini) }
                Text(line).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 1)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(line)
    }
}
