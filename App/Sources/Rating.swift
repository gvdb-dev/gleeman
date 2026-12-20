import GleemanKit
import StoreKit
import SwiftUI

/// Finds the moment for the system's own rating window: back at the Library, after looking at marks or hearing a book to its end.
/// The system decides whether anything shows, and never says.
@MainActor final class Rating {
    private let saved = UserDefaults.standard
    /// The listener has looked at marks of their own since they were last at the Library.
    private var sawMarks = false
    /// Something has happened since Gleeman came to the front that asks enough of the listener already: a badge, a tip, an error or the Pro page.
    private var spoiled = false

    /// Once, on the first start of a version that asks: the first day is counted from here.
    func settle() {
        if saved.object(forKey: "ratingSince") == nil { saved.set(Date.now.timeIntervalSince1970, forKey: "ratingSince") }
    }

    /// No asking until Gleeman has been left and opened again.
    func notThisVisit() { spoiled = true }

    func left() {
        spoiled = false
        sawMarks = false
    }

    /// A marks page was opened, for one book or for all of them.
    func opened(marksOf book: UUID?, in model: Model) {
        let sample = model.sampleBook?.id
        if model.allMarks.contains(where: { $0.book != sample && (book == nil || $0.book == book) }) { sawMarks = true }
    }

    /// A book played to its end by itself. Kept until the next time of asking, as a badge often comes first.
    func heardOut(_ book: Book) {
        if book.sample != true { saved.set(true, forKey: "ratingHeardOut") }
    }

    /// Whether this arrival at the Library is one to ask at. Looking at marks counts for this arrival only.
    func arrived(_ model: Model) -> Bool {
        defer { sawMarks = false }
        return (sawMarks || saved.bool(forKey: "ratingHeardOut")) && mayAsk(model)
    }

    func mayAsk(_ model: Model) -> Bool {
        let stats = model.stats, player = model.player
        guard model.extensions.storeID != nil, !spoiled, stats.celebrating == nil, !(Stats.showBadges && !stats.unseen.isEmpty), model.firstMark == nil,
              !player.isPlaying, !model.previously.playing, player.sleepLength == nil, !player.inCar else { return false }
        let last = saved.object(forKey: "ratingAsked") as? Double
        return RatingRule.mayAsk(marks: stats.marks, days: stats.days, books: stats.books, heardOut: saved.bool(forKey: "ratingHeardOut"),
                                 since: Date(timeIntervalSince1970: saved.double(forKey: "ratingSince")),
                                 lastAsked: last.map(Date.init(timeIntervalSince1970:)), lastVersion: saved.string(forKey: "ratingVersion"),
                                 version: Self.version, now: .now)
    }

    func asked() {
        saved.set(Date.now.timeIntervalSince1970, forKey: "ratingAsked")
        saved.set(Self.version, forKey: "ratingVersion")
        saved.removeObject(forKey: "ratingHeardOut")
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
}

/// Asks two quiet seconds after the listener comes back to the Library. A touch, or anything opening, calls it off.
struct AsksForRating: ViewModifier {
    let model: Model
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var phase
    @State private var waiting: Task<Void, Never>?

    private var atLibrary: Bool { !model.showingCover && model.stats.path.isEmpty }

    func body(content: Content) -> some View {
        content
            .onChange(of: atLibrary) {
                waiting?.cancel()
                if atLibrary, model.rating.arrived(model) { waiting = Task { await wait() } }
            }
            .onChange(of: phase) {
                if phase != .active { waiting?.cancel() }
                if phase == .background { model.rating.left() }
            }
    }

    private func wait() async {
        guard let window = Self.window else { return }
        let touches = TouchWatch()
        window.addGestureRecognizer(touches)
        defer { window.removeGestureRecognizer(touches) }
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled, atLibrary, phase == .active, window.rootViewController?.presentedViewController == nil, model.rating.mayAsk(model) else { return }
        guard !touches.touched else { model.rating.notThisVisit(); return }
        model.rating.asked()
        requestReview()
        await model.log.write("asked for a rating")
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }?.keyWindow
    }
}

/// Notices a touch anywhere and leaves it to whatever was touched.
private final class TouchWatch: UIGestureRecognizer {
    private(set) var touched = false

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        touched = true
        state = .failed
    }
}

/// The foot of Settings: the guides, a way to write to us, and the App Store's review page in a build that is on it.
struct HelpLinks: View {
    let storeID: String?
    @Environment(\.openURL) private var openURL
    @State private var noMail = false

    var body: some View {
        VStack(spacing: 0) {
            row("How Gleeman works", "Guides and answers on gleemanapp.com.", "arrow.up.right") { openURL(URL(string: "https://gleemanapp.com/docs/")!) }
            Divider().padding(.leading, 16)
            row("Email us", noMail ? "No mail app is set up. Write to hello@gleemanapp.com." : "If something is wrong or missing.", "chevron.right") {
                openURL(URL(string: "mailto:hello@gleemanapp.com?subject=Gleeman%20\(Rating.version)")!) { noMail = !$0 }
            }
            if let storeID {
                Divider().padding(.leading, 16)
                row("Rate Gleeman", "On the App Store.", "arrow.up.right") { openURL(URL(string: "https://apps.apple.com/app/id\(storeID)?action=write-review")!) }
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: 22)).padding(.bottom, 22)
    }

    private func row(_ name: String, _ note: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 17))
                    Text(note).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading).padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 52).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
