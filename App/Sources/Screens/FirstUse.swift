import GleemanKit
import SwiftUI

extension Model {
    /// Whether the sheet about Read along has been shown, so it never shows twice.
    static var readAlongShown: Bool {
        get { UserDefaults.standard.bool(forKey: "readAlongShown") }
        set { UserDefaults.standard.set(newValue, forKey: "readAlongShown") }
    }

    /// Whether the sheet about sending marks has been shown, so it never shows twice.
    static var sendShown: Bool {
        get { UserDefaults.standard.bool(forKey: "sendShown") }
        set { UserDefaults.standard.set(newValue, forKey: "sendShown") }
    }

    /// "Show the tips again" in Settings: the first mark, Read along and sending each say what they do once more.
    static func showTipsAgain() {
        firstMarkShown = false
        readAlongShown = false
        sendShown = false
    }

    /// Once, on the first start of a version with tips: someone who has used a feature already is not told about it.
    /// Having a book with words counts for Read along, having marks counts for the first mark and for sending.
    func settleTips() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "tipsSettled") else { return }
        defaults.set(true, forKey: "tipsSettled")
        if books.contains(where: { $0.text != nil && $0.sample != true }) { Self.readAlongShown = true }
        if !allMarks.isEmpty {
            Self.firstMarkShown = true
            Self.sendShown = true
        }
    }
}

/// The first time Read along is pressed for a book of one's own: where the words come from, and that they stay on the iPhone.
struct ReadAlongTip: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Read along").font(.system(size: 24, weight: .bold)).tracking(-0.4).padding(.top, 26).accessibilityAddTraits(.isHeader)
            Text("The words follow the voice, the one being spoken lit up.")
                .font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 6).padding(.bottom, 16)
            TipLine(symbol: "iphone", text: Text("The text comes from the audio, on this iPhone. \(Text("Nothing leaves it.").fontWeight(.semibold))"))
            TipLine(symbol: "clock", text: Text("It\u{2019}s done just ahead as you listen; the rest while this iPhone charges."))
            TipLine(symbol: "book.closed", text: Text("Have the book\u{2019}s EPUB? Add it, and its own text is used instead."))
            TipLine(symbol: "photo", text: Text("The picture button goes back to the cover."))
            Spacer(minLength: 8)
            TipButton(name: "Got it") { dismiss() }
        }
        .padding(.horizontal, 22).padding(.bottom, 6)
        .background(Theme.paper)
        .presentationBackground(Theme.paper)
        .presentationDetents([.fraction(0.5), .large])
        .presentationDragIndicator(.visible)
        .onAppear { Model.readAlongShown = true; Model.shared?.rating.notThisVisit() }
    }
}

/// The first time marks are sent: every way they can leave, and that they go only where the person chooses.
struct SendTip: View {
    let choose: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your marks go anywhere").font(.system(size: 24, weight: .bold)).tracking(-0.4).padding(.top, 26).accessibilityAddTraits(.isHeader)
            Text("Each mark\u{2019}s words, your note, the book, the chapter and the time, in the form you pick.")
                .font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 6).padding(.bottom, 16)
            TipLine(symbol: "text.document", text: Text("\(Text("Markdown").fontWeight(.semibold)) for Obsidian, Notes, Bear or Day One."))
            TipLine(symbol: "tablecells", text: Text("\(Text("A spreadsheet").fontWeight(.semibold)) (CSV) for Numbers, Excel or Notion."))
            TipLine(symbol: "text.alignleft", text: Text("\(Text("Plain text").fontWeight(.semibold)) to copy, or send in a message or mail."))
            TipLine(symbol: "square.and.arrow.up", text: Text("\(Text("VoxCarrel").fontWeight(.semibold)) on your Mac, kept with the book."))
            TipLine(symbol: "lock", text: Text("Sent only where you choose. Gleeman has no server.").foregroundStyle(.secondary))
            Spacer(minLength: 8)
            TipButton(name: "Choose where") {
                dismiss()
                choose()
            }
            Button { dismiss() } label: {
                Text("Not now").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 44)
            }
        }
        .padding(.horizontal, 22).padding(.bottom, 6)
        .background(Theme.paper)
        .presentationBackground(Theme.paper)
        .presentationDetents([.fraction(0.6), .large])
        .presentationDragIndicator(.visible)
        .onAppear { Model.sendShown = true; Model.shared?.rating.notThisVisit() }
    }
}

/// One line of a tip sheet, with its small symbol.
struct TipLine: View {
    let symbol: String
    let text: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 22)
            text.font(.system(size: 14.5)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 10)
    }
}

/// The dark button that closes a tip sheet.
struct TipButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(name).font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 50)
                .background(Color(red: 0.086, green: 0.129, blue: 0.122), in: .capsule).foregroundStyle(.white)
        }
    }
}
