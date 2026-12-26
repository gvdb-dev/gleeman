import GleemanKit
import SwiftUI

extension Model {
    /// Whether the sheet about a first mark has been shown, so it never shows twice.
    static var firstMarkShown: Bool {
        get { UserDefaults.standard.bool(forKey: "firstMarkShown") }
        set { UserDefaults.standard.set(newValue, forKey: "firstMarkShown") }
    }
}

/// Shows the first mark's sheet once, where the person is looking: over the cover when it is open, over the library when not.
/// It waits for the mark's words, or 10 s, and for the app to be open in front: never on the lock screen or in the car.
struct FirstMarkSheet: ViewModifier {
    let model: Model
    /// True for the screen in front: the cover while it shows, the library otherwise.
    let here: Bool
    /// The look of the screens around it: the cover is dark, its sheets follow the app.
    var scheme: ColorScheme? = nil
    let see: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var shown: UUID?

    func body(content: Content) -> some View {
        content
            .task(id: "\(model.firstMark?.uuidString ?? "")\(phase == .active)\(here)") {
                guard let id = model.firstMark, phase == .active, here else { return }
                while !Task.isCancelled {
                    if let mark = model.allMarks.first(where: { $0.id == id }) {
                        if !mark.text.isEmpty || Date.now.timeIntervalSince(mark.made) >= 10 {
                            model.firstMark = nil
                            Model.firstMarkShown = true
                            model.rating.notThisVisit()
                            shown = id
                            return
                        }
                    } else if !model.allMarks.isEmpty {
                        // The mark was binned before its sheet could show: say nothing.
                        model.firstMark = nil
                        return
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .sheet(isPresented: Binding(get: { shown != nil }, set: { if !$0 { shown = nil } })) {
                if let id = shown { FirstMarkView(model: model, id: id) {
                    shown = nil
                    // One sheet goes before the next comes.
                    Task { try? await Task.sleep(for: .seconds(0.6)); see() }
                }
                .preferredColorScheme(scheme) }
            }
    }
}

/// Seven tenths of the screen, and more on a small iPhone, where that is too short for the words.
private struct FirstMarkHeight: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? { min(max(context.maxDetentValue * 0.7, 530), context.maxDetentValue) }
}

/// The sheet after the first mark: what was kept and where to find it.
struct FirstMarkView: View {
    let model: Model
    let id: UUID
    let see: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let mark = model.allMarks.first { $0.id == id }, book = model.books.first { $0.id == mark?.book }
        VStack(alignment: .leading, spacing: 0) {
            // Scrolls only when it must, so nothing is squeezed to fit.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Your first mark").font(.system(size: 24, weight: .bold)).tracking(-0.4).padding(.top, 26)
                    Text("Gleeman kept the last \(MarksScreen.length).\(model.player.isPlaying ? " Playing carries on." : "")")
                        .font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 6).padding(.bottom, 14)
                    if let mark, let book {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                CoverView(book: book, model: model).frame(width: 22, height: 22).clipShape(.rect(cornerRadius: 4))
                                (Text(book.title).fontWeight(.semibold).foregroundStyle(Color.primary)
                                 + Text(" · \(book.chapters[chapterIndex(at: mark.pressed, in: book.chapters)].title) · \(Words.clock(mark.pressed))"))
                                    .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            MarkWords(mark: mark, size: 16, lines: 4, waiting: model.waiting(mark, in: book))
                        }
                        .padding(.horizontal, 15).padding(.vertical, 13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card, in: .rect(cornerRadius: 18))
                        .shadow(color: .black.opacity(0.07), radius: 10, y: 5)
                        .padding(.bottom, 16)
                    }
                    tip("timer", "Too long or too short? In its book\u{2019}s marks, hold the mark to move its ends, word by word.")
                    tip("pencil", "Add a note, or send your marks to VoxCarrel or a file.")
                    tip("gearshape", Settings.markLength == 30 ? "Half a minute is the default. Change it in Settings, Marks." : "Change how much a mark keeps in Settings, Marks.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            // To the edges of the sheet, so the shadow of the card is not cut.
            .contentMargins(.horizontal, 22, for: .scrollContent).padding(.horizontal, -22)
            Button { dismiss() } label: {
                Text("Got it").font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 50)
                    .background(Color(red: 0.086, green: 0.129, blue: 0.122), in: .capsule).foregroundStyle(.white)
            }
            Button { see() } label: {
                Text("See the mark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 44)
            }
        }
        .padding(.horizontal, 22).padding(.bottom, 6)
        .background(Theme.paper)
        .presentationDetents([.custom(FirstMarkHeight.self), .large])
        .presentationDragIndicator(.visible)
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 22)
            Text(text).font(.system(size: 14.5)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 10)
    }
}
