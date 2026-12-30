import GleemanKit
import SwiftUI

/// A mark opened to move its ends: by the word where this phone can write the words out, by the second where it
/// cannot or where the listener has corrected them. It saves as it goes.
struct TrimScreen: View {
    let mark: Mark
    let book: Book
    @Bindable var model: Model
    let replay: MarkPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var byWord: WordTrim?
    @State private var bySecond: SecondTrim
    /// The stretch of the book whose words have been asked for.
    @State private var window: ClosedRange<Double>
    @State private var waiting: Bool
    @State private var fetching = false
    @State private var held: End?
    /// The end being moved along the strip of seconds.
    @State private var sliding: End?
    /// True while a finger moves an end. iOS can take the touch away without saying it ended.
    @GestureState private var dragging = false
    @State private var hint: String?
    @State private var touched = false
    @State private var saving: Task<Void, Never>?
    private let limits: ClosedRange<Double>
    private let playing = UUID()
    private let gap = 6.0

    private enum End { case start, end }

    init(mark: Mark, book: Book, model: Model, replay: MarkPlayer) {
        self.mark = mark
        self.book = book
        self.model = model
        self.replay = replay
        let index = book.locate(max(0, mark.pressed - 0.001)).file, offset = book.offset(ofFile: index)
        let limits = trimLimits(pressed: mark.pressed, fileStart: offset, fileEnd: offset + book.files[index].duration)
        self.limits = limits
        let seconds = SecondTrim(mark: mark, limits: limits)
        _bySecond = State(initialValue: seconds)
        _window = State(initialValue: max(seconds.limits.lowerBound, mark.start - 20)...min(seconds.limits.upperBound, mark.end + 20))
        _waiting = State(initialValue: model.canTranscribe && mark.textFrom != .edited)
    }

    private var start: Double { byWord?.start ?? bySecond.start }
    private var end: Double { byWord?.end ?? bySecond.end }
    private var changed: Bool { byWord?.changed ?? bySecond.changed }
    private var isPlaying: Bool { replay.playing == playing }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button("Put back") { putBack() }.foregroundStyle(.secondary).opacity(changed ? 1 : 0.3).disabled(!changed)
                Spacer()
                Button("Done") { dismiss() }.fontWeight(.semibold).foregroundStyle(Color.primary)
            }
            .font(.system(size: 17)).frame(height: 52)
            .overlay { Text("Trim").font(.system(size: 17, weight: .semibold)) }
            .padding(.top, 18)
            Text("\(book.chapter(at: mark.pressed).title) · \(Words.clock(start))")
                .font(.system(size: 13.5)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).padding(.top, 6)
            ScrollView {
                Group {
                    if let byWord { words(byWord) } else if waiting { onTheWay } else { seconds }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 24)
        .safeAreaInset(edge: .bottom) { foot }
        .background(Theme.paper)
        .presentationDragIndicator(.visible)
        .task { await open() }
        .onChange(of: dragging) { if !dragging { letGo() } }
        .onDisappear {
            replay.stop()
            let saving = saving, touched = touched
            Task {
                await saving?.value
                await model.refreshMarks()
                if touched { await model.kept(in: book) }
            }
        }
    }

    // MARK: By the word

    private func words(_ trim: WordTrim) -> some View {
        let said = isPlaying ? replay.time + (file?.start ?? 0) : nil
        return VStack(alignment: .leading, spacing: 10) {
            Flow(line: 3) {
                ForEach(Array(trim.words.enumerated()), id: \.offset) { index, word in
                    let kept = trim.isKept(index), was = trim.wasKept(index)
                    let now = kept && said.map { word.start <= $0 && $0 < word.end + 0.15 } ?? false
                    let back = kept ? Theme.mark.opacity(now ? 0.75 : 0.36) : was ? Theme.field : Color.clear
                    Text(word.text).font(.system(size: 21, design: .serif))
                        .foregroundStyle(kept ? Color.primary : Color.secondary).opacity(kept || was ? 1 : 0.6)
                        .padding(.vertical, 3).padding(.trailing, gap)
                        // The colour runs on under the space after a word, except after the last word of a run.
                        .background { back.padding(.trailing, index == trim.last || (was && !trim.wasKept(index + 1)) ? gap : 0) }
                        .anchorPreference(key: WordFrames.self, value: .bounds) { [index: $0] }
                        .contentShape(.rect)
                        .onTapGesture { tap(index) }
                }
            }
            .accessibilityElement().accessibilityLabel(trim.text)
            .overlayPreferenceValue(WordFrames.self) { anchors in
                GeometryReader { geo in
                    let frames = anchors.mapValues { geo[$0] }
                    if let first = frames[trim.first], let last = frames[trim.last] {
                        handle(.start, at: CGPoint(x: first.minX, y: first.minY), height: first.height, frames: frames)
                        handle(.end, at: CGPoint(x: last.maxX - gap, y: last.maxY), height: last.height, frames: frames)
                    }
                }
            }
            .coordinateSpace(.named("trimWords"))
            if fetching { Text("More words on the way").font(.system(size: 14)).italic().foregroundStyle(.secondary) }
        }
        .padding(.top, 34).padding(.bottom, 40)
    }

    /// One end of the mark: a line the height of its word and a knob to hold, above the line for the start and below it
    /// for the end, so a thumb does not cover the word it is moving to.
    private func handle(_ which: End, at point: CGPoint, height: CGFloat, frames: [Int: CGRect]) -> some View {
        let isHeld = held == which, knob: CGFloat = isHeld ? 26 : 16, up = which == .start
        return ZStack {
            Capsule().fill(Theme.mark).frame(width: 3, height: height + 8).position(x: point.x, y: up ? point.y + height / 2 - 4 : point.y - height / 2 + 4)
            Circle().fill(Theme.mark).shadow(color: .black.opacity(0.25), radius: 3, y: 2).frame(width: knob, height: knob)
                .position(x: point.x, y: up ? point.y - 10 : point.y + 10)
            Color.clear.frame(width: 48, height: 52).contentShape(.rect).position(x: point.x, y: up ? point.y - 12 : point.y + 12)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trimWords"))
                    .updating($dragging) { _, dragging, _ in dragging = true }
                    .onChanged { drag(which, to: $0.location, frames: frames) }
                    .onEnded { _ in letGo() })
                .accessibilityElement()
                .accessibilityLabel(up ? "Start of mark" : "End of mark")
                .accessibilityValue(byWord.map { edge(which, of: $0) } ?? "")
                .accessibilityAdjustableAction { direction in
                    guard var trim = byWord else { return }
                    let step = direction == .increment ? 1 : -1
                    if up { trim.moveStart(to: trim.first + step) } else { trim.moveEnd(to: trim.last + step) }
                    byWord = trim
                    moved(which)
                }
        }
        .animation(.snappy(duration: 0.15), value: isHeld)
    }

    /// The finger is on the knob, which sits off the line, so the word looked for is the one beside it on the line.
    private func drag(_ which: End, to finger: CGPoint, frames: [Int: CGRect]) {
        guard var trim = byWord, !frames.isEmpty else { return }
        held = which
        let point = CGPoint(x: finger.x, y: finger.y + (which == .start ? 26 : -26))
        let row = frames.values.min { abs($0.midY - point.y) < abs($1.midY - point.y) }!.midY
        let onRow = frames.filter { abs($0.value.midY - row) < 1 }
        let edge: (CGRect) -> CGFloat = { which == .start ? $0.minX : $0.maxX - gap }
        guard let index = onRow.min(by: { abs(edge($0.value) - point.x) < abs(edge($1.value) - point.x) })?.key else { return }
        let before = (trim.first, trim.last)
        if which == .start { trim.moveStart(to: index) } else { trim.moveEnd(to: index) }
        guard (trim.first, trim.last) != before else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        byWord = trim
    }

    private func tap(_ index: Int) {
        guard var trim = byWord else { return }
        let first = trim.first
        trim.tap(index)
        guard trim != byWord else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        byWord = trim
        moved(trim.first != first ? .start : .end)
    }

    /// The first or last few words, to say where an end now is.
    private func edge(_ which: End, of trim: WordTrim) -> String {
        let all = trim.words[trim.first...trim.last].map(\.text)
        return (which == .start ? all.prefix(5) : all.suffix(3)).joined(separator: " ")
    }

    private var onTheWay: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !mark.text.isEmpty { Text(highlighted(mark.text)).font(.system(size: 21, design: .serif)).lineSpacing(8) }
            Text("Words on the way").font(.system(size: 16)).italic().foregroundStyle(.secondary)
        }
        .padding(.top, 34)
    }

    // MARK: By the second

    private var seconds: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !mark.text.isEmpty {
                Text(highlighted(mark.text)).font(.system(size: 19, design: .serif)).lineSpacing(6).padding(.bottom, 10)
                if mark.textFrom == .edited {
                    HStack(alignment: .top, spacing: 9) {
                        Theme.hair.frame(width: 2)
                        Text("You corrected these words, so they stay as you wrote them. Trimming changes only what is played.")
                            .font(.system(size: 14.5)).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            GeometryReader { geo in
                let span = max(1, bySecond.limits.upperBound - bySecond.limits.lowerBound), width = geo.size.width
                let x: (Double) -> CGFloat = { CGFloat(($0 - bySecond.limits.lowerBound) / span) * width }
                let time: (CGFloat) -> Double = { (bySecond.limits.lowerBound + Double($0 / width) * span).rounded() }
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 14).fill(Theme.field)
                    Rectangle().fill(Theme.mark.opacity(0.5)).frame(width: max(0, x(bySecond.end) - x(bySecond.start))).offset(x: x(bySecond.start))
                    Rectangle().fill(Color.primary.opacity(0.5)).frame(width: 1.5).padding(.vertical, -7).offset(x: x(mark.pressed))
                    ForEach([End.start, .end], id: \.self) { which in
                        let at = x(which == .start ? bySecond.start : bySecond.end)
                        Rectangle().fill(Theme.mark).frame(width: 3).offset(x: at - 1.5)
                        Circle().fill(Theme.mark).shadow(color: .black.opacity(0.25), radius: 3, y: 2).frame(width: 18, height: 18).offset(x: at - 9, y: 23)
                        Color.clear.frame(width: 44, height: 64).contentShape(.rect).offset(x: at - 22)
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trimStrip"))
                                .updating($dragging) { _, dragging, _ in dragging = true }
                                .onChanged {
                                    sliding = which
                                    step(which, to: time($0.location.x), say: false)
                                }
                                .onEnded { _ in letGo() })
                    }
                }
            }
            .frame(height: 64).coordinateSpace(.named("trimStrip")).padding(.top, 26)
            .accessibilityHidden(true)
            HStack {
                Text(Words.clock(bySecond.limits.lowerBound))
                Spacer()
                Text("the line is where you pressed Mark")
                Spacer()
                Text(Words.clock(bySecond.limits.upperBound))
            }
            .font(.system(size: 12.5)).monospacedDigit().foregroundStyle(.secondary).padding(.top, 10)
            HStack(spacing: 16) {
                stepper("Starts", bySecond.start, .start)
                stepper("Ends", bySecond.end, .end)
            }
            .padding(.top, 22)
        }
        .padding(.top, 20).padding(.bottom, 30)
    }

    private func stepper(_ name: String, _ seconds: Double, _ which: End) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name.uppercased()).font(.system(size: 13, weight: .semibold)).kerning(1).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            Text(Words.clock(seconds)).font(.system(size: 24, weight: .semibold)).monospacedDigit().padding(.top, 6).padding(.bottom, 10)
            HStack(spacing: 8) {
                ForEach([-1.0, 1.0], id: \.self) { by in
                    Button { step(which, to: seconds + by, say: true) } label: {
                        Text(by < 0 ? "\u{2212} 1 s" : "+ 1 s").font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 46)
                            .background(Theme.field, in: .capsule).foregroundStyle(Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(name) one second \(by < 0 ? "earlier" : "later")")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ which: End, to seconds: Double, say: Bool) {
        var trim = bySecond
        if which == .start { trim.moveStart(to: seconds) } else { trim.moveEnd(to: seconds) }
        guard trim != bySecond else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        bySecond = trim
        if say { moved(which) }
    }

    // MARK: Both

    private var foot: some View {
        let length = Int((end - start).rounded()), was = Int((mark.end - mark.start).rounded())
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Button { isPlaying ? replay.stop() : play(from: start, to: end) } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: 22)).frame(width: 56, height: 56)
                        .background(Color.primary, in: .circle).foregroundStyle(Theme.paper)
                }
                .accessibilityLabel(isPlaying ? "Stop" : "Play the mark")
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(length) s").font(.system(size: 19, weight: .semibold))
                    Text(isPlaying ? "Playing the mark" : changed ? "Was \(was) s" : "As marked").font(.system(size: 13.5)).foregroundStyle(.secondary)
                }
                .monospacedDigit()
                Spacer()
            }
            if let line = hint ?? standing { Text(line).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.paper)
        .overlay(alignment: .top) { Theme.hair.frame(height: 0.5) }
    }

    /// What the foot says before anything has been moved.
    private var standing: String? {
        if byWord != nil { return changed ? nil : "Drag a handle, or tap a word, to move an end." }
        if waiting || mark.textFrom == .edited { return nil }
        return "This iPhone cannot write out this book\u{2019}s words, so a mark is trimmed by the second."
    }

    private var file: (url: URL, start: Double)? { model.file(of: book, at: max(0, mark.pressed - 0.001)) }

    private func play(from: Double, to: Double) {
        guard let file else { return }
        replay.play(playing, from: max(0, from - file.start), to: max(0, to - file.start), file: file.url, book: model.player)
    }

    private func open() async {
        guard waiting else { return }
        if let found = await model.marking.words(around: mark, in: book, from: window.lowerBound, to: window.upperBound) {
            byWord = WordTrim(words: found, start: mark.start, end: mark.end)
        }
        waiting = false
    }

    private func letGo() {
        guard let which = held ?? sliding else { return }
        held = nil
        sliding = nil
        moved(which)
    }

    /// An end has been let go: the mark is saved, that end is played, and more words are asked for if it is near the edge of them.
    private func moved(_ which: End) {
        touched = true
        if let byWord { hint = "Now \(which == .start ? "starts" : "ends") at \u{201C}\(edge(which, of: byWord))\u{201D}" }
        save(byWord?.applied(to: mark) ?? bySecond.applied(to: mark))
        if which == .start { play(from: start, to: min(start + 2, end)) } else { play(from: max(end - 2, start), to: end) }
        Task { await reach() }
    }

    private func putBack() {
        replay.stop()
        if let trim = byWord { byWord = WordTrim(words: trim.words, start: mark.start, end: mark.end) ?? trim }
        bySecond = SecondTrim(mark: mark, limits: limits)
        hint = nil
        save(mark)
    }

    /// Saves one after another, so the last change is the one kept.
    private func save(_ now: Mark) {
        let before = saving, id = mark.id, book = book.id, marks = model.marks
        saving = Task {
            await before?.value
            do {
                try await marks.update(id, in: book) { kept in
                    kept.start = now.start
                    kept.end = now.end
                    kept.text = now.text
                    kept.textFrom = now.textFrom
                    kept.reviewed = now.reviewed
                    kept.trimmed = now.trimmed
                }
            } catch { hint = "This could not be saved. Check there is a little room on the iPhone." }
        }
    }

    /// Asks for 20 seconds more of words when an end is within a few words of the first or last of them.
    private func reach() async {
        guard let trim = byWord, !fetching else { return }
        var wider = window
        if trim.first <= 3, window.lowerBound > limits.lowerBound + 0.5 { wider = max(limits.lowerBound, window.lowerBound - 20)...wider.upperBound }
        if trim.last >= trim.words.count - 4, window.upperBound < limits.upperBound - 0.5 { wider = wider.lowerBound...min(limits.upperBound, window.upperBound + 20) }
        guard wider != window else { return }
        fetching = true
        if let found = await model.marking.words(around: mark, in: book, from: wider.lowerBound, to: wider.upperBound) {
            window = wider
            // Nothing is swapped under a finger: the words are taken once the handle is let go.
            while held != nil { try? await Task.sleep(for: .milliseconds(100)) }
            byWord?.widen(to: found)
        }
        fetching = false
    }

    private func highlighted(_ text: String) -> AttributedString {
        var line = AttributedString(text)
        line.backgroundColor = Theme.mark.opacity(0.34)
        return line
    }
}

private struct WordFrames: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// Views set one after another and wrapped, like a line of text: words that can each be touched, or a row of buttons.
struct Flow: Layout {
    /// The space between lines, and between views on a line.
    var line: CGFloat
    var gap: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        set(subviews, in: proposal.width ?? 320).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in set(subviews, in: bounds.width).points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func set(_ subviews: Subviews, in width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width + (gap == 0 ? 6 : 0) {
                x = 0
                y += tall + line
                tall = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + gap
            tall = max(tall, size.height)
        }
        return (points, CGSize(width: width, height: y + tall))
    }
}
