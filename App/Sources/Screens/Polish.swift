import GleemanKit
import SwiftUI

// The small movements of the app. Each says something: a mark went to its place, a book came to its end. None holds up a tap,
// and with Reduce Motion on things only fade or stand still.

/// The space the spark flies in: the whole player.
extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
    static var player: NamedCoordinateSpace { .named("player") }
}

/// A press on its way from the Mark button to its place on the timeline.
struct Flight: Equatable, Identifiable {
    let id: UUID
    let from: CGPoint
    let to: CGPoint
    /// How long the spark is in the air. The tick on the timeline grows as it lands.
    static let time = 0.42
}

/// The spark: a small yellow light that rises in a curve and lands on the timeline.
struct Spark: View {
    let flight: Flight
    let landed: () -> Void
    @State private var along = 0.0

    var body: some View {
        ZStack {
            // Three behind it, each a little later and smaller, make the tail.
            ForEach(0..<4, id: \.self) { i in
                Circle().fill(Theme.mark).frame(width: 11 - CGFloat(i) * 2, height: 11 - CGFloat(i) * 2)
                    .opacity(1 - Double(i) * 0.24)
                    .modifier(OnCurve(along: along, behind: Double(i) * 0.05, from: flight.from, to: flight.to))
            }
        }
        .shadow(color: Theme.mark.opacity(0.8), radius: 7)
        .allowsHitTesting(false).accessibilityHidden(true)
        .onAppear { withAnimation(.timingCurve(0.3, 0, 0.45, 1, duration: Flight.time)) { along = 1 } completion: { landed() } }
    }
}

private struct OnCurve: ViewModifier, Animatable {
    nonisolated var along: Double
    let behind: Double
    let from: CGPoint
    let to: CGPoint
    nonisolated var animatableData: Double {
        get { along }
        set { along = newValue }
    }

    func body(content: Content) -> some View {
        let t = max(0, along - behind * (1 - along)), u = 1 - t
        // Out to the side first, so that it is seen beside the play button and not over it.
        let bend = CGPoint(x: to.x < from.x ? min(from.x, to.x) - 30 : max(from.x, to.x) + 30, y: (from.y + to.y) / 2)
        content.position(x: u * u * from.x + 2 * u * t * bend.x + t * t * to.x, y: u * u * from.y + 2 * u * t * bend.y + t * t * to.y)
    }
}

/// A mark's tick on the timeline. A new one shoots up as the spark lands, tall enough to be seen past the dot that stands
/// on it, and settles to its own height.
struct MarkTick: View {
    @State private var tall: Double
    private let wide: Bool

    init(new: Bool, wide: Bool) {
        _tall = State(initialValue: new ? 0 : 1)
        self.wide = wide
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(Theme.mark).frame(width: 4, height: (wide ? 18 : 12) * max(0.01, tall)).opacity(tall > 0 ? 1 : 0)
            .onAppear {
                guard tall == 0 else { return }
                withAnimation(.easeOut(duration: 0.16).delay(Flight.time * 0.9)) { tall = 2.3 } completion: {
                    withAnimation(.spring(duration: 0.55, bounce: 0.3).delay(0.12)) { tall = 1 }
                }
            }
    }
}

extension View {
    /// The Mark button gives under the thumb and springs back. Nothing moves with Reduce Motion on.
    func pressedIn(_ trigger: Date?) -> some View { modifier(PressedIn(trigger: trigger)) }
}

private struct PressedIn: ViewModifier {
    let trigger: Date?
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var presses = 0

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: 1.0, trigger: presses) { view, size in view.scaleEffect(size) } keyframes: { _ in
                CubicKeyframe(0.955, duration: 0.08)
                SpringKeyframe(1, duration: 0.4, spring: .init(duration: 0.35, bounce: 0.5))
            }
            // Cleared two seconds later, which is not a press.
            .onChange(of: trigger) { if trigger != nil, !still { presses += 1 } }
    }
}

/// The bookmark drops into place and turns into a tick.
struct MarkSymbol: View {
    let marked: Bool
    let size: CGFloat

    var body: some View {
        Image(systemName: marked ? "checkmark" : "bookmark.fill").font(.system(size: size, weight: .semibold))
            // As wide for both, so the word beside it stands still.
            .frame(width: size * 1.15)
            .contentTransition(.symbolEffect(.replace.downUp))
            .animation(.snappy(duration: 0.3), value: marked)
    }
}

// MARK: The cover that grows

extension EnvironmentValues {
    /// Joins the small bar's cover to the player, which grows out of it and goes back into it.
    @Entry var playerSpace: Namespace.ID?
}

extension View {
    @ViewBuilder func growsIntoPlayer(_ space: Namespace.ID?) -> some View {
        if let space { matchedTransitionSource(id: "player", in: space) { $0.clipShape(.rect(cornerRadius: 8)) } } else { self }
    }
}

// MARK: A finished book

/// A figure that counts up to what it is.
struct CountUp: View, Animatable {
    nonisolated var value: Double
    let words: (Double) -> String
    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View { Text(words(value)).monospacedDigit() }
}

/// What a finished book was: the time spent with it and the marks kept, and its place among the year's books.
struct FinishedFigures: View {
    let model: Model
    let book: Book
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    @State private var counted = false
    @State private var shelved = false

    var body: some View {
        let listened = model.stats.listened(to: book.id)
        let marks = model.openMarks.count
        let others = model.stats.finishedThisYear().filter { $0.id != book.id }
        // The latest five, the newest at the end, where this one slides in.
        let row = Array(others.sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }.prefix(5).reversed())
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 28) {
                // A book mostly heard elsewhere has no time worth counting here.
                if listened >= 60 { figure(listened, "listened") { Words.span($0) } }
                figure(Double(marks), marks == 1 ? "mark" : "marks") { "\(Int($0.rounded()))" }
                figure(Double(others.count + 1), "this year", from: Double(others.count)) { "\(Int($0.rounded()))" }
            }
            // With the next book on the screen there may be no room for the row: then it is left out, not squeezed to a dot.
            ViewThatFits(in: .vertical) {
                HStack(spacing: 8) {
                    ForEach(row) { spine($0) }
                    spine(book)
                        .offset(x: shelved || still ? 0 : 60, y: shelved || still ? 0 : -46)
                        .rotationEffect(.degrees(shelved || still ? 0 : 9))
                        .opacity(shelved ? 1 : 0)
                }
                Color.clear.frame(height: 0)
            }
            .accessibilityHidden(true)
        }
        // A book that ends in a pocket still has its moment, once the screen is looked at.
        .onChange(of: phase, initial: true) { if phase == .active { play() } }
        .sensoryFeedback(.success, trigger: shelved)
    }

    private func play() {
        guard !counted else { return }
        withAnimation(still ? nil : .easeOut(duration: 1.1).delay(0.25)) { counted = true }
        withAnimation(still ? .easeOut(duration: 0.3) : .spring(duration: 0.6, bounce: 0.28).delay(1.0)) { shelved = true }
    }

    private func figure(_ value: Double, _ label: String, from start: Double = 0, _ words: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            CountUp(value: counted ? value : start, words: words).font(.system(size: 24, weight: .bold)).lineLimit(1).fixedSize()
            Text(label).font(.system(size: 14)).opacity(0.7)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(words(value)) \(label)")
    }

    private func spine(_ book: Book) -> some View {
        CoverView(book: book, model: model).frame(maxWidth: 52).frame(height: 52).clipShape(.rect(cornerRadius: 6))
            .shadow(color: .black.opacity(0.3), radius: 4, y: 3)
    }
}

extension AnyTransition {
    /// The end of a book takes the controls' place: they go first, so that the two are never read through each other.
    static var controlsLeave: AnyTransition { .asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.18))) }
    static var endComes: AnyTransition { .asymmetric(insertion: .opacity.combined(with: .offset(y: 24)).animation(.easeOut(duration: 0.45).delay(0.2)), removal: .opacity) }
}

/// The cover settles as its book ends: drawn a little close, it moves back to its own size.
struct Settles: ViewModifier {
    let ended: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: ended) { view, size in
            view.scaleEffect(size, anchor: .top)
        } keyframes: { _ in
            CubicKeyframe(ended && !still ? 1.045 : 1, duration: 0.5)
            CubicKeyframe(1, duration: 1.6)
        }
    }
}

// MARK: Quill

/// Quill, alive: breathing, nodding along while a book plays, slow in sleep, and hopping when touched.
struct LiveQuill: View {
    let mood: QuillMood
    /// Something else is over it.
    var covered = false
    /// Off the screen in a scrolled page, or the app is not in front: a movement nobody sees costs battery all the same.
    @State private var seen = true
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hops = 0

    var body: some View {
        ZStack {
            // A new one for each mood, so the last mood's movement ends with it.
            let rests = still || covered || !seen || phase != .active
            Moving(mood: mood, still: rests).id("\(mood) \(rests)").transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.35), value: mood)
        .keyframeAnimator(initialValue: Hop(), trigger: hops) { view, hop in
            view.scaleEffect(x: hop.wide, y: hop.tall, anchor: .bottom).offset(y: hop.up)
        } keyframes: { _ in
            KeyframeTrack(\.up) {
                LinearKeyframe(0, duration: 0.1)
                CubicKeyframe(-20, duration: 0.17)
                CubicKeyframe(0, duration: 0.16)
                SpringKeyframe(0, duration: 0.3)
            }
            KeyframeTrack(\.tall) {
                CubicKeyframe(0.9, duration: 0.1)
                CubicKeyframe(1.05, duration: 0.17)
                CubicKeyframe(0.93, duration: 0.18)
                SpringKeyframe(1, duration: 0.3, spring: .bouncy)
            }
            KeyframeTrack(\.wide) {
                CubicKeyframe(1.07, duration: 0.1)
                CubicKeyframe(0.97, duration: 0.17)
                CubicKeyframe(1.05, duration: 0.18)
                SpringKeyframe(1, duration: 0.3, spring: .bouncy)
            }
        }
        .onScrollVisibilityChange(threshold: 0.05) { seen = $0 }
        .contentShape(.circle)
        .onTapGesture { if !still { hops += 1 } }
        .sensoryFeedback(.impact(weight: .light), trigger: hops)
    }

    private struct Hop { var up = 0.0, tall = 1.0, wide = 1.0 }

    private struct Moving: View {
        let mood: QuillMood
        let still: Bool
        @State private var breath = false
        @State private var nod = false

        var body: some View {
            let asleep = mood == .asleep, listening = mood == .listen
            QuillView(mood: mood)
                .scaleEffect(x: breath ? 1.008 : 1, y: breath ? (asleep ? 1.03 : 1.018) : 1, anchor: .bottom)
                .rotationEffect(.degrees(listening ? (nod ? 2.6 : -2.6) : 0), anchor: .bottom)
                .onAppear {
                    guard !still else { return }
                    withAnimation(.easeInOut(duration: asleep ? 2.6 : 1.7).repeatForever(autoreverses: true)) { breath = true }
                    if listening { withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) { nod = true } }
                }
        }
    }
}
