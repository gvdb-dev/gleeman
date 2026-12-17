import GleemanKit
import SwiftUI
import UIKit

/// The book's words in the cover's place, moving with the voice.
/// The sentence being read is lifted, the word being spoken is bright with a soft glow, and the rest is dim. Yellow is for marks only.
struct ReadingView: View {
    @Bindable var model: Model
    let book: Book
    let tone: Color
    let close: () -> Void
    /// Back to the library, from the same place as on the cover.
    var leave: () -> Void = {}
    /// True while the page keeps the sentence being read in view.
    @State private var following = true
    @State private var touched = Date.distantPast

    var body: some View {
        let player = model.player, reading: ReadAlong = model.readAlong
        let chapter = player.chapter
        let shown = reading.sentences(from: player.chapterStart, to: player.chapterEnd)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button(action: leave) { Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44) }
                    .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .circle).accessibilityLabel("Back to the library")
                CoverView(book: book, model: model).frame(width: 36, height: 36).clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(player.chapterTitle == book.title ? book.author : player.chapterTitle).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(book.title).font(.system(size: 13)).opacity(0.6).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: close) { Image(systemName: "photo").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44) }
                    .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .circle).accessibilityLabel("Back to the cover")
            }
            .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 6)
            if let text = reading.text, let shown {
                // The word moves many times a second, so it is asked for here and not from the player's slower clock.
                // Worked out here, not in the timeline: it does not change from one moment to the next.
                let marked = reading.marked(model.openMarks)
                // Read here so the page also follows a jump made while the book is paused, when the timeline stands still.
                let place = player.place
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !player.isPlaying)) { _ in
                    let word = reading.word(at: player.isPlaying ? player.placeNow : place)
                    ReadingText(text: text, stamp: reading.textStamp, shown: shown, current: word.flatMap { text.sentence(atWord: $0) } ?? reading.sentence(at: place), nearest: reading.nearestSentence(at: place), word: word, speed: player.speed,
                                marked: marked, following: $following, touched: { touched = .now }) { sentence in
                        guard let place = reading.place(ofSentence: sentence) else { return }
                        player.seek(to: place, why: "reading page tap")
                        following = true
                    }
                }
                .mask {
                    // The words fade out at the top and above the controls.
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottom) {
                    if !following {
                        Button { following = true } label: {
                            Label("Back to the voice", systemImage: "arrow.down.to.line").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 16).frame(height: 40)
                        }
                        .glassEffect(.regular.tint(.black.opacity(0.6)).interactive(), in: .capsule)
                        .padding(.bottom, 34).transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
                .animation(.snappy(duration: 0.2), value: following)
                // Left alone for a while as it plays, the page goes back to the voice by itself.
                .task(id: touched) {
                    guard !following else { return }
                    try? await Task.sleep(for: .seconds(20))
                    if !Task.isCancelled, player.isPlaying { following = true }
                }
            } else {
                waiting(reading, chapter: chapter)
            }
        }
        .onChange(of: chapter) { reading.chapterChanged(to: chapter); following = true }
        .onAppear { reading.chapterChanged(to: chapter) }
    }

    /// What is said where the words would be, while there are none to show.
    @ViewBuilder private func waiting(_ reading: ReadAlong, chapter: Int) -> some View {
        let gone = reading.done.contains(chapter) || reading.failed.contains(chapter)
        VStack(spacing: 12) {
            if !gone, reading.resting == nil { ProgressView().tint(.white) }
            Text(reading.failed.contains(chapter) ? "The words for this chapter could not be found." : gone ? "This part is not in the book\u{2019}s text." : reading.resting ?? reading.held ?? "Finding the words for this chapter")
                .font(.system(size: 20.5, design: .serif)).opacity(0.7).multilineTextAlignment(.center)
            if gone, !reading.failed.contains(chapter) { Text("The words come back when the voice reaches them.").font(.system(size: 15)).opacity(0.5).multilineTextAlignment(.center) }
        }
        .padding(.horizontal, 44).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The words themselves. A text view, so a sentence can be found under a finger and kept a third of the way down the page.
private struct ReadingText: UIViewRepresentable {
    let text: BookText
    /// Changes when the text is another one, though the sentences shown may have the same numbers.
    let stamp: Int
    let shown: ClosedRange<Int>
    let current: Int?
    /// The sentence nearest the voice, for going back to it when the voice is past the words known so far.
    let nearest: Int?
    /// The word being spoken, as its number in the text.
    let word: Int?
    /// How fast the book is played, so the light keeps up with a quick voice.
    let speed: Double
    let marked: Set<Int>
    @Binding var following: Bool
    let touched: () -> Void
    let tapped: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Page {
        // The older text engine, asked for by name: it can say where on the page a sentence is.
        let storage = NSTextStorage(), layout = Wash(), container = NSTextContainer()
        container.widthTracksTextView = true
        layout.allowsNonContiguousLayout = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let view = Page(frame: .zero, textContainer: container)
        view.resized = { [coordinator = context.coordinator] in coordinator.resized($0) }
        view.isEditable = false
        view.isSelectable = false
        view.backgroundColor = .clear
        view.showsVerticalScrollIndicator = false
        view.textContainerInset = UIEdgeInsets(top: 18, left: 28, bottom: 120, right: 28)
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        view.accessibilityLabel = "The book\u{2019}s text"
        return view
    }

    func updateUIView(_ view: Page, context: Context) {
        context.coordinator.show(self, in: view)
    }

    /// Draws a mark's yellow as a wash that hugs each line of words, not a block that fills the space between lines.
    final class Wash: NSLayoutManager {
        static let key = NSAttributedString.Key("gleeman.wash")

        override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
            super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
            guard let storage = textStorage, let context = UIGraphicsGetCurrentContext() else { return }
            let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            storage.enumerateAttribute(Self.key, in: shown) { value, range, _ in
                guard let colour = value as? UIColor else { return }
                let spacing = (storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
                let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                context.setFillColor(colour.cgColor)
                enumerateLineFragments(forGlyphRange: glyphs) { _, _, container, line, _ in
                    let part = NSIntersectionRange(line, glyphs)
                    guard part.length > 0 else { return }
                    var box = self.boundingRect(forGlyphRange: part, in: container).offsetBy(dx: origin.x, dy: origin.y)
                    // The space under a line belongs to no line.
                    box.size.height = max(0, box.height - spacing + 2)
                    context.addPath(UIBezierPath(roundedRect: box.insetBy(dx: -3, dy: 0), cornerRadius: 3).cgPath)
                }
                context.fillPath()
            }
        }
    }

    /// A text view that says when it has been given its size, which is after the words were first set.
    final class Page: UITextView {
        var resized: (UITextView) -> Void = { _ in }
        private var last = CGSize.zero
        /// The soft light behind the word being spoken. It lies under the words and scrolls with them.
        let glow: UIView = {
            let view = UIView()
            view.backgroundColor = UIColor.white.withAlphaComponent(0.16)
            view.layer.cornerRadius = 5
            view.layer.cornerCurve = .continuous
            view.isUserInteractionEnabled = false
            view.alpha = 0
            return view
        }()

        /// Moves the light to a word. Along a line it slides; to another line it fades across.
        func light(_ box: CGRect?, speed: Double = 1) {
            let pace = 1 / min(3, max(0.5, speed))
            if glow.superview == nil { insertSubview(glow, at: 0) }
            guard let box else {
                UIView.animate(withDuration: 0.2) { self.glow.alpha = 0 }
                return
            }
            let sameLine = glow.alpha > 0 && abs(glow.frame.midY - box.midY) < 2 && abs(glow.frame.minX - box.minX) < 160
            if sameLine {
                UIView.animate(withDuration: 0.14 * pace, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) { self.glow.frame = box }
            } else {
                UIView.animate(withDuration: 0.08 * pace, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.glow.alpha = 0 } completion: { _ in
                    self.glow.frame = box
                    UIView.animate(withDuration: 0.1 * pace, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.glow.alpha = 1 }
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != last else { return }
            last = bounds.size
            resized(self)
        }
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        private var parent: ReadingText
        private var shown: ClosedRange<Int>?
        private var stamp = -1
        private var base = 0
        private var current: Int?
        private var word: Int?
        private var marked: Set<Int> = []
        private var wasFollowing = true

        init(_ parent: ReadingText) { self.parent = parent }

        private static let bright = UIColor.white, lifted = UIColor.white.withAlphaComponent(0.72), dim = UIColor.white.withAlphaComponent(0.42)
        private static let wash = UIColor(red: 0.949, green: 0.761, blue: 0.188, alpha: 0.3)

        private func range(_ sentence: Int) -> NSRange {
            let range = parent.text.range(ofSentence: sentence)
            return NSRange(location: range.lowerBound - base, length: range.count)
        }

        func show(_ new: ReadingText, in view: Page) {
            parent = new
            var jump = false
            if shown != new.shown || stamp != new.stamp {
                stamp = new.stamp
                base = new.text.range(ofSentence: new.shown.lowerBound).lowerBound
                let end = new.text.range(ofSentence: new.shown.upperBound).upperBound
                let words = (new.text.text as NSString).substring(with: NSRange(location: base, length: end - base))
                if view.textStorage.length > 0, words == view.textStorage.string {
                    // Another text, but these very words: other chapters were added to it. The page is left as it lies,
                    // and only what is lit and washed is taken off, to be put back by the numbers of the new text.
                    let all = NSRange(location: 0, length: view.textStorage.length)
                    view.textStorage.beginEditing()
                    view.textStorage.addAttribute(.foregroundColor, value: Self.dim, range: all)
                    view.textStorage.removeAttribute(Wash.key, range: all)
                    view.textStorage.endEditing()
                } else {
                    // The chapter's words, set once. After that only the sentences that change are touched.
                    let style = NSMutableParagraphStyle()
                    let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(descriptor: UIFont.systemFont(ofSize: 20.5).fontDescriptor.withDesign(.serif) ?? UIFont.systemFont(ofSize: 20.5).fontDescriptor, size: 20.5))
                    style.lineSpacing = font.pointSize * 0.3
                    style.paragraphSpacing = 14
                    view.attributedText = NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: Self.dim, .paragraphStyle: style])
                    jump = true
                }
                shown = new.shown
                current = nil
                word = nil
                marked = []
            }
            let storage = view.textStorage, inside = { (sentence: Int) in new.shown.contains(sentence) }
            if marked != new.marked {
                // Marked sentences that follow one another are washed as one stretch, the spaces between them too.
                storage.beginEditing()
                storage.removeAttribute(Wash.key, range: NSRange(location: 0, length: storage.length))
                var run: ClosedRange<Int>?
                func wash(_ run: ClosedRange<Int>) {
                    let from = range(run.lowerBound).location
                    storage.addAttribute(Wash.key, value: Self.wash, range: NSRange(location: from, length: NSMaxRange(range(run.upperBound)) - from))
                }
                for sentence in new.marked.filter(inside).sorted() {
                    if let going = run, sentence == going.upperBound + 1, new.text.paragraphs.contains(where: { $0.contains(sentence) && $0.contains(going.upperBound) }) {
                        run = going.lowerBound...sentence
                    } else {
                        if let run { wash(run) }
                        run = sentence...sentence
                    }
                }
                if let run { wash(run) }
                storage.endEditing()
                view.setNeedsDisplay()
                marked = new.marked
            }
            let moved = current != new.current
            if moved || word != new.word {
                storage.beginEditing()
                if let old = word, let place = place(ofWord: old) { storage.addAttribute(.foregroundColor, value: Self.lifted, range: place) }
                if moved {
                    if let old = current, inside(old) { storage.addAttribute(.foregroundColor, value: Self.dim, range: range(old)) }
                    if let now = new.current, inside(now) { storage.addAttribute(.foregroundColor, value: Self.lifted, range: range(now)) }
                    current = new.current
                }
                word = new.word
                let place = new.word.flatMap(place(ofWord:))
                if let place { storage.addAttribute(.foregroundColor, value: Self.bright, range: place) }
                storage.endEditing()
                view.light(place.map { box(of: $0, in: view) }, speed: new.speed)
            }
            let turned = new.following && !wasFollowing
            wasFollowing = new.following
            if new.following, moved || jump || turned { follow(in: view, animated: !jump) }
        }

        /// Where a word is among the words shown. Nil for one that is not on the page.
        private func place(ofWord word: Int) -> NSRange? {
            guard let shown, parent.text.ranges.indices.contains(word), let sentence = parent.text.sentence(atWord: word), shown.contains(sentence) else { return nil }
            let range = parent.text.ranges[word]
            return NSRange(location: range.lowerBound - base, length: range.count)
        }

        /// The light's place behind some characters: their line's height without the space under it, and a little wider than the word.
        private func box(of range: NSRange, in view: UITextView) -> CGRect {
            let layout = view.layoutManager
            layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(range)))
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var box = layout.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
            let spacing = (view.textStorage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
            box.size.height = max(0, box.height - spacing + 2)
            return box.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top).insetBy(dx: -4, dy: -1)
        }

        func resized(_ view: UITextView) { settle(view, tries: 12) }

        /// Brings the page to the voice once it has its size. A scroll asked for while the page is still being laid out
        /// does not stay, so it is asked for again until it does.
        private func settle(_ view: UITextView, tries: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak view] in
                guard let self, let view else { return }
                if let page = view as? Page, let place = self.word.flatMap(self.place(ofWord:)) { page.glow.frame = self.box(of: place, in: view) }
                guard self.parent.following, !view.isDragging else { return }
                if !self.follow(in: view, animated: false), tries > 1 { self.settle(view, tries: tries - 1) }
            }
        }

        /// Brings the sentence being read a third of the way down the page.
        /// Answers false when the page would not go where it was sent.
        @discardableResult private func follow(in view: UITextView, animated: Bool) -> Bool {
            guard let current = current ?? parent.nearest, let shown, shown.contains(current), view.bounds.height > 0 else { return true }
            view.layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(range(current))))
            let glyphs = view.layoutManager.glyphRange(forCharacterRange: range(current), actualCharacterRange: nil)
            let box = view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
            view.layoutIfNeeded()
            let most = max(0, view.layoutManager.usedRect(for: view.textContainer).height + view.textContainerInset.top + view.textContainerInset.bottom - view.bounds.height)
            let top = min(most, max(0, box.minY + view.textContainerInset.top - view.bounds.height / 3))
            guard abs(view.contentOffset.y - top) > 1 else { return true }
            view.setContentOffset(CGPoint(x: 0, y: top), animated: animated)
            return animated || abs(view.contentOffset.y - top) <= 1
        }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? UITextView, let shown else { return }
            var point = gesture.location(in: view)
            point.x -= view.textContainerInset.left
            point.y -= view.textContainerInset.top
            var fraction: CGFloat = 0
            let glyph = view.layoutManager.glyphIndex(for: point, in: view.textContainer, fractionOfDistanceThroughGlyph: &fraction)
            // A tap in the space under the last line is not a tap on its last word.
            guard view.layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).insetBy(dx: -20, dy: -8).contains(point) else { return }
            let at = view.layoutManager.characterIndexForGlyph(at: glyph) + base
            if let sentence = shown.first(where: { parent.text.range(ofSentence: $0).contains(at) }) { parent.tapped(sentence) }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            parent.following = false
            parent.touched()
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { parent.touched() }
    }
}
