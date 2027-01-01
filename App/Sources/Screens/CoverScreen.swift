import GleemanKit
import SwiftUI

/// The listening screen: the cover, and the control area everything else sits on.
struct CoverScreen: View {
    @Bindable var model: Model
    @AppStorage("sleepAtNight") private var sleepAtNight = false
    @AppStorage("nightHours") private var nightHours = NightHours.usual.saved
    @AppStorage("shortenPauses") private var shortenPauses = false
    @AppStorage("captionsOn") private var captionsOn = false
    @AppStorage("wholeBookLine") private var wholeBookLine = false
    @AppStorage("readAlongButton") private var readAlongButton = true
    /// The app's own light or dark, for the sheets this dark screen opens.
    let outer: ColorScheme
    @Environment(\.dismiss) private var dismiss
    /// The cover moving a little with the tilt, which Settings, Advanced can turn off.
    @AppStorage("coverDepth") private var coverDepth = true
    @State private var menu: Popup?
    @State private var sheet: Sheet?
    @State private var scrub: Double?
    /// The place at the press of the button beside Mark, and when a name was last kept for one.
    @State private var whoAt = 0.0
    @State private var nameKept = false
    @State private var notKept = false
    /// Set when a skip button was held, so letting go does not skip as well.
    @State private var held = false
    @State private var chapterJumps = 0
    @State private var forAll = false
    /// 1 on the widest phones; smaller where the row would not fit.
    @State private var fit = 1.0
    /// True while a finger is on the bar. iOS can take a touch away without saying it ended.
    @GestureState private var scrubbing = false
    @Environment(\.accessibilityReduceMotion) private var still
    /// Where the Mark button and the timeline are, for the spark that flies from one to the other.
    @State private var markAt = CGRect.zero
    @State private var lineAt = CGRect.zero
    @State private var flight: Flight?
    /// VoiceOver's place on the buttons that open a menu, so closing one goes back to its button.
    @AccessibilityFocusState private var menuButton: Popup?

    enum Popup { case speed, sleep, sound }
    enum Sheet: String, Identifiable {
        case chapters, marks, readAlong, whereWasI, who, spot
        var id: String { rawValue }
    }

    var body: some View {
        let player = model.player
        if let book = player.book {
            let look = model.look(for: book)
            // The words take the cover's place when the listener has them open, or has the iPhone's captions on and has not closed them.
            let reading = book.wordsOpen(captions: model.captions) && model.readAlong.text != nil && model.justFinished != book.id
            // After a break, the card on the cover takes Read along's place until it goes.
            // The morning after the sleep timer, or just after it stopped the book, there is another card in the same place.
            let comeback = !reading && (model.comeback.showsCard(model, book) || model.comeback.showsMorning(model, book) || player.shake.offered)
            let ended = model.justFinished == book.id
            GeometryReader { geo in
                ZStack(alignment: .top) {
                    Color.clear.onAppear { fit = min(1, (geo.size.width - 56) / 384) }.onChange(of: geo.size.width) { fit = min(1, (geo.size.width - 56) / 384) }
                    look.tone.ignoresSafeArea()
                    Group {
                        if reading { Color.clear } else if let image = model.cover(for: book) {
                            // The whole width, from the top. A tall cover runs on under the controls and fades there.
                            let height = min(geo.size.width * image.size.height / max(1, image.size.width), geo.size.height * 0.78)
                            if coverDepth {
                                DepthCover(image: image, id: book.id).id(book.id).frame(width: geo.size.width, height: height, alignment: .top).clipped()
                            } else {
                                Image(uiImage: image).resizable().scaledToFill().frame(width: geo.size.width, height: height, alignment: .top).clipped()
                            }
                        } else {
                            // A cover drawn from the title keeps its words clear of the clock.
                            let c = Look.ink(for: book.title)
                            VStack(spacing: 0) {
                                Color(red: c.0, green: c.1, blue: c.2).frame(height: geo.safeAreaInsets.top)
                                CoverView(book: book, model: model).frame(width: geo.size.width, height: geo.size.width)
                            }
                        }
                    }
                    .overlay(alignment: .bottom) {
                        LinearGradient(stops: [.init(color: look.tone.opacity(0), location: 0), .init(color: look.tone, location: 0.8)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 160).offset(y: 34)
                    }
                    .overlay(alignment: .top) {
                        // A soft veil so the clock reads over a busy cover.
                        LinearGradient(colors: [(look.pale ? Color.white : .black).opacity(0.5), (look.pale ? Color.white : .black).opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: geo.safeAreaInsets.top + 34)
                    }
                    .modifier(Settles(ended: ended))
                    // The cover starts at the very top of the phone, behind the clock.
                    .ignoresSafeArea(edges: .top)
                    .accessibilityHidden(true)
                    .opacity(reading ? 0 : 1)
                    VStack(spacing: 0) {
                        if reading {
                            ReadingView(model: model, book: book, tone: look.tone, close: { player.setText(book.text, readsAlong: false, why: "close button") }, leave: { dismiss() })
                                .padding(.top, 8).transition(.opacity)
                        } else {
                            // Only the button opens the words: a touch on the cover as the phone locks could open them unseen.
                            Color.clear
                                .overlay(alignment: .bottomTrailing) {
                                    if readAlongButton, book.text != nil, model.readAlong.text != nil, model.justFinished != book.id, !comeback {
                                        VStack(alignment: .trailing, spacing: 24) {
                                            if captionsOn { CaptionsView(model: model).padding(.leading, 28).padding(.trailing, 8).transition(.opacity) }
                                            HStack(spacing: 10) {
                                                Button {
                                                    captionsOn.toggle()
                                                    if captionsOn { WordsFromAudio.shared.wordsOpened(model) }
                                                } label: {
                                                    Image(systemName: "captions.bubble").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40)
                                                        .foregroundStyle(captionsOn ? Color.black : Color.white).background(captionsOn ? Color.white : Color.clear, in: .circle)
                                                }
                                                .glassEffect(.regular.tint(.black.opacity(0.4)).interactive(), in: .circle)
                                                .accessibilityLabel("Captions").accessibilityValue(captionsOn ? "On" : "Off")
                                                Button {
                                                    player.setText(book.text, readsAlong: true, why: "read along button")
                                                    WordsFromAudio.shared.wordsOpened(model)
                                                    // The first time for a book of one's own, say where the words come from. The sample's card already has.
                                                    if book.sample != true, !Model.readAlongShown, model.firstMark == nil { sheet = .readAlong }
                                                } label: {
                                                    Label("Read along", systemImage: "text.alignleft").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 16).frame(height: 40)
                                                }
                                                .glassEffect(.regular.tint(.black.opacity(0.4)).interactive(), in: .capsule)
                                            }
                                        }
                                        .animation(.easeOut(duration: 0.2), value: captionsOn)
                                        .padding(.trailing, 20).padding(.bottom, 84)
                                    }
                                }
                        }
                        Group {
                            if ended { finished(book, next: model.playingOn.next(after: book) ?? GleemanKit.next(after: book, in: model.books)).transition(still ? .opacity : .endComes) } else { low(book, card: comeback, tone: look.tone, reading: reading).transition(.controlsLeave) }
                        }
                            .padding(.horizontal, 28).padding(.bottom, 10)
                            .background(alignment: .top) {
                                // Whatever of the cover reaches this far fades out behind the words.
                                VStack(spacing: 0) {
                                    LinearGradient(colors: [look.tone.opacity(0), look.tone], startPoint: .top, endPoint: .bottom).frame(height: 110)
                                    look.tone
                                }
                                .padding(.top, -96).ignoresSafeArea(edges: .bottom)
                                // It reaches up over the words, where it took the taps meant for "Back to the voice".
                                .allowsHitTesting(false)
                            }
                    }
                    // Glass stays dark over the tone, even when a pale cover turns the clock dark.
                    .environment(\.colorScheme, .dark)
                    // The way back to the library, always in the same place, dark and see-through so it reads on any cover.
                    if !reading {
                        HStack {
                            Button { dismiss() } label: {
                                Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44)
                            }
                            .glassEffect(.regular.tint(.black.opacity(0.35)).interactive(), in: .circle).accessibilityLabel("Back to the library")
                            Spacer()
                        }
                        .padding(.horizontal, 20).padding(.top, 6)
                    }
                    // Always here, so that what comes and goes inside it keeps its own way in and out.
                    ZStack {
                        if let menu {
                        // The Sound panel leaves play, skip and Mark working beneath it; the other menus close on any touch outside.
                        Color.black.opacity(0.32).ignoresSafeArea().allowsHitTesting(menu != .sound).onTapGesture { self.menu = nil }
                            .accessibilityElement().accessibilityLabel("Close").accessibilityAddTraits(.isButton).accessibilityAction { self.menu = nil }
                            .accessibilitySortPriority(-1)
                        // Without the wide Mark button the controls sit 86 points lower, and so do the menus.
                        let drop: CGFloat = player.markButton == .large ? 0 : 86
                        if menu == .sound { Color.clear.contentShape(.rect).padding(.bottom, 196 - drop).onTapGesture { self.menu = nil } }
                        Group { if menu == .speed { speedMenu } else if menu == .sleep { sleepMenu } else { SoundPanel(model: model) } }
                            .padding(.horizontal, 20).padding(.bottom, (menu == .sound ? 196 : 208) - drop)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: menu == .speed ? .bottomLeading : menu == .sleep ? .bottomTrailing : .bottom)
                            .transition(.scale(scale: 0.9, anchor: menu == .speed ? .bottomLeading : menu == .sleep ? .bottomTrailing : .bottom).combined(with: .opacity))
                        }
                    }
                    // On its way out it takes no touches: a quick tap on the next button is that button's.
                    .allowsHitTesting(menu != nil)
                    // VoiceOver stays in the menu until it is closed: by a choice, by Close, or by its two-finger scrub.
                    // Held here and nowhere further in: held by the panel itself, Close would be out of a swipe's reach.
                    .accessibilityElement(children: .contain).accessibilityAddTraits(menu == nil ? [] : .isModal)
                    .accessibilityAction(.escape) { menu = nil }
                }
            }
            .overlay { if let flight { Spark(flight: flight) { if self.flight == flight { self.flight = nil } }.id(flight.id) } }
            .coordinateSpace(.player)
            .onChange(of: model.openMarks.map(\.id)) { before, now in fly(before, now) }
            .onChange(of: menu) { before, now in if now == nil { menuButton = before } else { AccessibilityNotification.ScreenChanged().post() } }
            .task(id: player.wayBack) {
                guard let way = player.wayBack else { return }
                // After what was pressed has been read out, or the list it was in has closed.
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                VoiceOver.say("New button: " + wayBackWords(way, chapters: book.chapters, bookTitle: book.title).replacingOccurrences(of: " \u{00B7} ", with: ", "))
            }
            .foregroundStyle(.white)
            .animation(.easeOut(duration: 0.5), value: ended)
            .animation(.snappy(duration: 0.22), value: menu)
            .animation(.snappy(duration: 0.25), value: reading)
            .animation(.snappy(duration: 0.25), value: comeback)
            // Made before anything new is played, so the last session is the one before this break.
            // Made again if the place moves while the book is paused, so the card never shows what comes after the place.
            .task(id: "\(book.id) \(player.isPlaying ? -1 : player.place)") { await model.comeback.prepare(model, book) }
            .onChange(of: scrubbing) { if !scrubbing { scrub = nil } }
            // Only on the words: on the cover it would take the touch from the system's pull, which then fails now and again.
            .gesture(slide(book, reading: reading), isEnabled: reading)
            // On the words a slide down only brings the cover back; the system would close the player as well.
            .interactiveDismissDisabled(reading)
            // Said once. With no next book to offer, the player has its controls again when it is next opened.
            .onDisappear {
                guard model.justFinished == book.id else { return }
                // Left by hand while the next book was counted down: that is a no for now.
                model.playingOn.stay(why: "left the screen")
                if model.playingOn.next(after: book) == nil, GleemanKit.next(after: book, in: model.books) == nil { model.justFinished = nil }
            }
            .preferredColorScheme(look.pale && !reading ? .light : .dark)
            .modifier(FirstMarkSheet(model: model, here: sheet == nil, scheme: outer) { sheet = .marks })
            .sheet(item: $sheet) { which in
                switch which {
                case .chapters: ChapterList(model: model).preferredColorScheme(outer)
                case .marks: MarksScreen(model: model).preferredColorScheme(outer)
                case .whereWasI: WhereWasIWithCast(model: model, book: book, back: { sheet = nil }, done: { sheet = nil }).presentationDragIndicator(.visible).preferredColorScheme(outer)
                case .spot: SpotFinder(model: model, book: book, done: { sheet = nil }).presentationDragIndicator(.visible).preferredColorScheme(outer)
                case .readAlong: ReadAlongTip().preferredColorScheme(outer)
                case .who:
                    KeepSheet(model: model, book: book, place: whoAt, playing: player.isPlaying) { kept in
                        let at = whoAt
                        Task {
                            guard await CastLoad.change(model, book, { kept.make(in: &$0, at: at, mark: nil) }) else { notKept = true; return }
                            nameKept = true
                            VoiceOver.say("Kept")
                            try? await Task.sleep(for: .seconds(1.5))
                            nameKept = false
                        }
                    }
                    .presentationDragIndicator(.visible).preferredColorScheme(outer)
                }
            }
        } else {
            Color.black.ignoresSafeArea().onAppear { dismiss() }
        }
    }

    /// What the timeline covers: the chapter, or the whole book for those who chose that.
    private var line: PlayerLine {
        let player = model.player
        return PlayerLine(whole: wholeBookLine, chapter: player.chapterStart...max(player.chapterStart, player.chapterEnd), length: player.book?.duration ?? 0)
    }

    /// The mark that was just made, and not one that only came with a book opened since.
    private func isNew(_ mark: Mark, _ marked: Date) -> Bool { abs(marked.timeIntervalSince(mark.made)) < 3 }

    /// A mark was made: a spark goes from the button to its place on the timeline, if that is in the chapter shown.
    private func fly(_ before: [UUID], _ now: [UUID]) {
        let player = model.player, new = Set(now).subtracting(before)
        // Not for the marks of a book opened just after, nor for one that came from the Mac, nor from a button that is hidden.
        guard let marked = model.justMarked, !still, player.markButton != .hidden, new.count == 1, markAt != .zero, lineAt != .zero,
              let mark = model.openMarks.first(where: { new.contains($0.id) && isNew($0, marked) }), line.holds(mark.pressed) else { return }
        let fraction = line.fraction(of: mark.pressed)
        flight = Flight(id: mark.id, from: CGPoint(x: markAt.midX, y: markAt.midY), to: CGPoint(x: lineAt.minX + lineAt.width * fraction, y: lineAt.midY))
    }

    /// A finger that slides down: over the words it brings the cover back, over the buttons it closes the player. Elsewhere on the
    /// cover the system pulls the player down into the small bar.
    private func slide(_ book: Book, reading: Bool) -> some Gesture {
        DragGesture(minimumDistance: 20).onEnded { drag in
            // A skip button held and then slid off is let go of without its action, which would have cleared this.
            held = false
            guard drag.translation.height > 110, abs(drag.translation.width) < 90 else { return }
            if reading { model.player.setText(book.text, readsAlong: false, why: "swipe down") } else { dismiss() }
        }
    }

    /// A book has ended: say so, with what it was, and offer the next of its series if that is here. It starts by itself only for a listener who chose that.
    private func finished(_ book: Book, next: Book?) -> some View {
        let mine = GleemanKit.series(of: book, in: model.books), until = model.playingOn.next(after: book) == nil ? nil : model.playingOn.until
        let skipping = mine.map { all in !all.missing(after: book).isEmpty && all.books.contains { $0.id == next?.id } } ?? false
        return VStack(alignment: .leading, spacing: 0) {
            Text("Finished").font(.system(size: 26, weight: .bold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
            Text([book.title, model.seriesLine(book, numberFirst: false)?.replacingOccurrences(of: " · Book", with: ", Book")].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 15.5)).opacity(0.7).lineLimit(2).padding(.top, 4)
            FinishedFigures(model: model, book: book).padding(.top, 20)
            if let next {
            HStack(spacing: 14) {
                HStack(spacing: 14) {
                    CoverView(book: next, model: model).frame(width: 84, height: 84).clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Group {
                            if let until {
                                // Every second for the eye; VoiceOver hears one thing, once.
                                TimelineView(.periodic(from: until.addingTimeInterval(-PlayingOn.wait), by: 1)) { now in
                                    let left = Int(until.timeIntervalSince(now.date).rounded(.up))
                                    Text(left > 0 ? "STARTS IN \(left)" : "STARTING").monospacedDigit().accessibilityLabel(left > 0 ? "Starts by itself in a few seconds" : "Starting")
                                }
                            } else { Text(skipping ? "NEXT ON THIS IPHONE" : "NEXT") }
                        }
                        .font(.system(size: 12.5, weight: .semibold)).kerning(1).opacity(0.65).lineLimit(1).minimumScaleFactor(0.7)
                        Text(next.title).font(.system(size: 17.5, weight: .bold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text([next.seriesNumber.map { "Book \(numberWords($0))" }, Words.length(next.duration)].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 14)).opacity(0.7).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
                .onTapGesture { Task { await model.open(next) } }
                .readsAsButton("Opens the player") { Task { await model.open(next) } }
                Button { if until != nil { model.playingOn.startNow() } else { Task { await model.play(next) } } } label: {
                    Image(systemName: "play.fill").font(.system(size: 21)).frame(width: 56, height: 56).background(.white, in: .circle).foregroundStyle(.black)
                        .overlay { if let until { CountRing(until: until).padding(-6) } }
                }
                .accessibilityLabel("Play \(next.title)")
            }
            .padding(14)
            .glassEffect(.regular.tint(.white.opacity(0.1)), in: .rect(cornerRadius: 26))
            .padding(.top, 22)
            }
            if until != nil {
                Button { model.player.pause() } label: { Text("Stay here").font(.system(size: 16.5, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 52).contentShape(.capsule) }
                    .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .capsule).padding(.top, 20)
            }
            if next == nil, !model.openMarks.isEmpty {
                Button { sheet = .marks } label: { Text("See your marks").font(.system(size: 16.5, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 52).contentShape(.capsule) }
                    .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .capsule).padding(.top, 24)
            }
            Button { dismiss() } label: { Text("Back to the library").font(.system(size: 16.5, weight: .semibold)).opacity(0.85).frame(maxWidth: .infinity).frame(height: 48) }
                .padding(.top, 14).padding(.bottom, next == nil ? 44 : 24)
        }
    }

    private func low(_ book: Book, card: Bool, tone: Color, reading: Bool) -> some View {
        let player = model.player
        let line = line, fraction = scrub ?? line.fraction(of: player.place)
        let ticks = model.openMarks.filter { line.holds($0.pressed) }.map { (id: $0.id, at: line.fraction(of: $0.pressed)) }
        // The one just made, whose tick waits for the spark.
        let newest = still ? nil : model.justMarked.flatMap { marked in model.openMarks.max { $0.made < $1.made }.flatMap { isNew($0, marked) ? $0.id : nil } }
        let held = scrub != nil
        let shown = line.place(at: fraction)
        return VStack(alignment: .leading, spacing: 0) {
            if let card = model.extensions.playerCard?(model, book) { card.padding(.bottom, 16) }
            VStack(alignment: .leading, spacing: 0) {
            if card {
                Group {
                    if player.shake.offered { ShakeCard(length: player.lastSleepWords, tone: tone) }
                    else if model.comeback.showsMorning(model, book) { MorningCard(model: model, book: book, tone: tone, find: { sheet = .spot }) }
                    else { WhereWasICard(model: model, book: book, tone: tone, more: { sheet = .whereWasI }) }
                }
                    .padding(.horizontal, -14).padding(.bottom, 18)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
            HStack(alignment: .top, spacing: 10) {
                Button { model.showPage(book) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        // A space that does not break keeps the arrow with the last word, so it never wraps to a line of its own.
                        Text("\(Text(book.title))\u{00A0}\(Text(Image(systemName: "chevron.right")).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.6)))")
                            .font(.system(size: 26, weight: .bold)).tracking(-0.4).lineLimit(2).multilineTextAlignment(.leading)
                        Text(player.chapterTitle == book.title ? book.author : player.chapterTitle).font(.system(size: 17)).opacity(0.72).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(book.title), \(player.chapterTitle)").accessibilityHint("Opens the book\u{2019}s page")
                Button { menu = .sound } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                        .foregroundStyle(player.sound.isAsRecorded ? Color.white : Color.black)
                        .background(player.sound.isAsRecorded ? Color.clear : Color.white, in: .circle)
                }
                .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .circle).accessibilityLabel("Sound, \(player.sound.preset.name)").accessibilityFocused($menuButton, equals: .sound)
                Button { sheet = .chapters } label: { Image(systemName: "list.bullet").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44) }
                    .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .circle).accessibilityLabel("Chapters")
                if player.markButton == .small {
                    Button { Task { await model.marking.mark(from: .button, pressed: .now) } } label: {
                        MarkSymbol(marked: model.marked, size: 17).frame(width: 44, height: 44)
                            .background(model.marked ? Color(red: 0.969, green: 0.835, blue: 0.4) : Theme.mark, in: .circle).foregroundStyle(Theme.markInk).pressedIn(model.justMarked)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .player) } action: { markAt = $0 }
                    .accessibilityLabel("Mark").animation(.snappy(duration: 0.15), value: model.marked)
                }
                Button { sheet = .marks } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bookmark.fill").font(.system(size: 14))
                        Text("\(model.openMarks.count)").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                            .contentTransition(.numericText(value: Double(model.openMarks.count)))
                            .animation(.snappy.delay(Flight.time), value: model.openMarks.count)
                    }
                    .padding(.horizontal, 13).frame(height: 44)
                }
                .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .capsule).accessibilityLabel("Marks, \(model.openMarks.count)")
            }
            // Before the buttons' own presses: a swipe that starts on one, such as the one that leaves the app, never presses it.
            .highPriorityGesture(slide(book, reading: reading))
            .padding(.bottom, 14)
            }
            // Above the card when it shows, so the way back never covers it.
            .overlay(alignment: .topLeading) { wayBack(book).offset(y: -58) }
            .sensoryFeedback(.impact(weight: .medium), trigger: chapterJumps)
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    // Thicker under the finger. Only its size is animated: its place keeps up with the finger.
                    Capsule().fill(.white.opacity(held ? 0.32 : 0.24)).frame(height: held ? 10 : 4)
                    Capsule().fill(.white).frame(width: max(0, w * fraction)).frame(height: held ? 10 : 4)
                    ForEach(ticks, id: \.id) { tick in
                        MarkTick(new: tick.id == newest, wide: held).offset(x: w * tick.at - 2)
                    }
                    Circle().fill(.white).frame(width: 12, height: 12).scaleEffect(held ? 1.7 : 1).offset(x: w * fraction - 6)
                }
                .animation(.snappy(duration: 0.2), value: held)
                .frame(height: 30)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .player) } action: { lineAt = $0 }
                // A touch felt for each mark the finger passes, and none for where it first lands.
                .sensoryFeedback(trigger: scrub.map { at in ticks.count { $0.at <= at } }) { before, now in
                    before != nil && now != nil && before != now ? .impact(weight: .light) : nil
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($scrubbing) { _, scrubbing, _ in scrubbing = true }
                    .onChanged { scrub = min(1, max(0, $0.location.x / w)) }
                    .onEnded {
                        player.seek(to: line.place(at: $0.location.x / w), why: "timeline")
                        scrub = nil
                    })
            }
            .frame(height: 30)
            .accessibilityElement().accessibilityLabel(line.whole ? "Place in book" : "Place in chapter")
            .accessibilityValue(line.whole ? "\(bookPercentWords(fraction)), \(book.chapter(at: shown).title)" : Words.clock(shown - line.start))
            .accessibilityAdjustableAction { direction in
                guard let to = line.step(from: player.place, forward: direction == .increment) else { return }
                player.seek(to: to, why: "timeline")
            }
            HStack {
                // While a finger moves over the whole book, where it is: a chapter is easier to find than a percentage.
                Text(!line.whole ? Words.clock(shown - line.start) : held ? book.chapter(at: shown).title : bookPercentWords(fraction)).lineLimit(1)
                Spacer(minLength: 12)
                Text("\(Words.length((line.end - shown) / player.speed)) left").fixedSize()
            }
            .font(.system(size: 14)).monospacedDigit().opacity(0.72)
            controls.highPriorityGesture(slide(book, reading: reading)).padding(.top, 26)
        }
    }

    private func markLabel(_ symbol: String, _ word: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
            Text(word).font(.system(size: 19, weight: .semibold))
        }
        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.8)), removal: .opacity.animation(.easeOut(duration: 0.08))))
    }

    /// The control area: one row, and Mark across the bottom.
    private var controls: some View {
        let player = model.player
        return VStack(spacing: 22) {
            HStack(spacing: 0) {
                Button { menu = .speed } label: {
                    Text(Words.speed(player.speed)).font(.system(size: 15, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.7).frame(width: 56 * fit, height: 56 * fit)
                }
                .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .circle).accessibilityLabel("Speed, \(Words.speed(player.speed))").accessibilityFocused($menuButton, equals: .speed)
                Spacer(minLength: 0)
                skip(-Settings.skipBack, "gobackward", "Back", hold: "Start of chapter") { player.previousChapter() }
                Spacer(minLength: 0)
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 38 * fit)).frame(width: 96 * fit, height: 96 * fit)
                        .contentTransition(.symbolEffect(.replace))
                }
                .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .circle).accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Spacer(minLength: 0)
                skip(Settings.skipForward, "goforward", "Forward", hold: "Next chapter") { player.nextChapter() }
                Spacer(minLength: 0)
                sleepChip
            }
            if player.markButton == .large {
            HStack(spacing: 10) {
            Button { Task { await model.marking.mark(from: .button, pressed: .now) } } label: {
                // Two labels, one going as the other comes, so that the icon never runs into the longer word.
                ZStack {
                    if model.marked { markLabel("checkmark", "Marked") } else { markLabel("bookmark.fill", "Mark") }
                }
                .frame(maxWidth: .infinity).frame(height: 64)
                .background(model.marked ? Color(red: 0.969, green: 0.835, blue: 0.4) : Theme.mark, in: .capsule)
                .foregroundStyle(Theme.markInk)
                // As one piece, or the symbol casts a shadow of its own.
                .compositingGroup()
                .shadow(color: .black.opacity(0.35), radius: 10, y: 8)
                .pressedIn(model.justMarked)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .player) } action: { markAt = $0 }
            .accessibilityLabel("Mark")
            .animation(.snappy(duration: 0.15), value: model.marked)
            if model.bookMaps { who }
            }
            }
        }
    }

    /// Keeps the place and asks what that was, while the book plays on. During Previously it is the moment being heard.
    private var who: some View {
        Button {
            whoAt = model.previously.playing ? model.previously.at : model.player.place
            sheet = .who
        } label: {
            ZStack {
                if nameKept { Image(systemName: "checkmark").font(.system(size: 21, weight: .semibold)) } else { KeepSign() }
            }
            .frame(width: 64, height: 64).contentShape(.circle)
        }
        .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .circle)
        .sensoryFeedback(.success, trigger: nameKept) { _, now in now }
        .alert(CastLoad.notKept.title, isPresented: $notKept) { Button("OK") {} } message: { Text(CastLoad.notKept.message) }
        .accessibilityLabel(nameKept ? "Kept" : "What was that?").accessibilityHint("Keeps this place in the book map")
    }

    /// A tap skips; a hold of half a second changes chapter.
    private func skip(_ seconds: Double, _ symbol: String, _ name: String, hold: String, _ chapter: @escaping () -> Void) -> some View {
        Button {
            if held { held = false } else { model.player.skip(seconds, why: seconds < 0 ? "back button" : "forward button") }
        } label: {
            ZStack {
                Image(systemName: symbol).font(.system(size: 30, weight: .medium))
                Text("\(Int(abs(seconds)))").font(.system(size: 10.5, weight: .bold)).monospacedDigit().offset(y: 1.5)
            }
            .frame(width: 68 * fit, height: 68 * fit)
        }
        .glassEffect(.regular.tint(.white.opacity(0.13)).interactive(), in: .circle)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            held = true
            chapterJumps += 1
            chapter()
        })
        .accessibilityLabel("\(name) \(Int(abs(seconds))) seconds")
        .accessibilityAction(named: hold, chapter)
    }

    /// "Back to Sounds · 12:40", for ten seconds after a big jump.
    @ViewBuilder private func wayBack(_ book: Book) -> some View {
        let way = model.player.wayBack
        ZStack(alignment: .leading) {
            if let way {
                Button { model.player.takeWayBack() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: way.forward ? "arrow.uturn.forward" : "arrow.uturn.backward").font(.system(size: 14, weight: .bold))
                        Text(wayBackWords(way, chapters: book.chapters, bookTitle: book.title)).font(.system(size: 15.5, weight: .semibold)).monospacedDigit().lineLimit(1)
                    }
                    .padding(.leading, 14).padding(.trailing, 17).frame(height: 42)
                }
                .glassEffect(.regular.tint(.white.opacity(0.16)).interactive(), in: .capsule)
                .transition(.opacity.combined(with: .offset(y: 6)))
                .id(way)
            }
        }
        .animation(.easeOut(duration: 0.25), value: way)
    }

    private var sleepChip: some View {
        // One that ran out while the book is paused is over.
        let left = model.player.sleepLeft.flatMap { $0 > 0 || model.player.isPlaying ? $0 : nil }
        return Button { menu = .sleep } label: {
            VStack(spacing: 2) {
                Image(systemName: "moon.fill").font(.system(size: left == nil ? 19 : 14))
                if let left { Text(left >= 60 ? "\(Int((left / 60).rounded(.up)))m" : "\(Int(max(0, left)))s").font(.system(size: 11, weight: .semibold)).monospacedDigit() }
            }
            .frame(width: 56 * fit, height: 56 * fit)
            .foregroundStyle(left == nil ? Color.white : Color(red: 0.06, green: 0.08, blue: 0.08))
            .background(left == nil ? Color.clear : Color.white.opacity(0.9), in: .circle)
        }
        .glassEffect(left == nil ? .regular.tint(.white.opacity(0.13)).interactive() : .identity, in: .circle)
        .accessibilityLabel(left == nil ? "Sleep timer" : "Sleep timer, \(Words.length(left ?? 0)) left").accessibilityFocused($menuButton, equals: .sleep)
    }

    private var speedMenu: some View {
        let player = model.player
        return VStack(spacing: 12) {
            HStack {
                step("minus", "Slower") { player.setSpeed(player.speed - 0.05, forAllBooks: forAll) }
                Spacer()
                Text(String(format: "%.2f×", player.speed)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                Spacer()
                step("plus", "Faster") { player.setSpeed(player.speed + 0.05, forAllBooks: forAll) }
            }
            HStack(spacing: 8) {
                ForEach([1.0, 1.2, 1.5, 2.0], id: \.self) { quick in
                    let on = abs(player.speed - quick) < 0.001
                    Button { player.setSpeed(quick, forAllBooks: forAll) } label: {
                        Text(String(format: "%.1f", quick)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                            .frame(maxWidth: .infinity).frame(height: 42)
                            .background(on ? Color.white : Color.white.opacity(0.13), in: .rect(cornerRadius: 14))
                            .foregroundStyle(on ? Color.black : Color.white)
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Divider().overlay(.white.opacity(0.2))
            Toggle("Use for all books", isOn: $forAll).tint(.white.opacity(0.55)).font(.system(size: 17))
                .onChange(of: forAll) { if forAll { player.setSpeed(player.speed, forAllBooks: true) } }
            Divider().overlay(.white.opacity(0.2))
            Toggle(isOn: $shortenPauses) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shorten long pauses").font(.system(size: 17))
                    Text("In every book." + (player.pausesSearched.map { " Finding them in this one, \(Int($0 * 100))% so far." } ?? player.pausesSaved.map { " \(Words.length($0 / player.speed)) saved in this one." } ?? ""))
                        .font(.system(size: 13)).opacity(0.62).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(PanelSwitch(words: true)).onChange(of: shortenPauses) { player.pausesChanged() }
        }
        .padding(18).frame(width: 300)
        .background(.ultraThinMaterial.opacity(0.98), in: .rect(cornerRadius: 28))
        .environment(\.colorScheme, .dark)
        .onAppear { forAll = false }
    }

    private func step(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); VoiceOver.say(Words.speed(model.player.speed)) } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(width: 46, height: 46).background(.white.opacity(0.13), in: .circle)
        }
        .buttonRepeatBehavior(.enabled).accessibilityLabel(name)
    }

    private var sleepMenu: some View {
        let player = model.player
        return VStack(spacing: 0) {
            ForEach([5, 15, 30, 45, 60], id: \.self) { minutes in
                sleepRow("\(minutes) minutes", on: player.sleepLength == .minutes(minutes)) { player.sleep(.minutes(minutes)) }
            }
            Divider().overlay(.white.opacity(0.2)).padding(.vertical, 6).padding(.horizontal, 12)
            sleepRow("End of chapter", on: player.sleepLength == .chapterEnd) { player.sleep(.chapterEnd) }
            if player.sleepLength != nil { sleepRow("Turn off", on: false) { player.turnSleepOff() } }
            Divider().overlay(.white.opacity(0.2)).padding(.vertical, 6).padding(.horizontal, 12)
            Toggle(isOn: $sleepAtNight) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("On again at night").font(.system(size: 17))
                    Text("Pressing play after \(nightWords(NightHours(saved: nightHours)).from) starts this timer again.").font(.system(size: 13)).opacity(0.62).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(PanelSwitch(words: true)).padding(.horizontal, 16).padding(.vertical, 6)
        }
        .padding(8).frame(width: 282)
        .background(.ultraThinMaterial.opacity(0.98), in: .rect(cornerRadius: 28))
        .environment(\.colorScheme, .dark)
    }

    private func sleepRow(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            menu = nil
        } label: {
            HStack {
                Text(title).font(.system(size: 17, weight: on ? .semibold : .regular))
                Spacer()
                if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)) }
            }
            .padding(.horizontal, 16).frame(height: 50)
            .background(on ? Color.white.opacity(0.13) : .clear, in: .rect(cornerRadius: 20))
            .contentShape(.rect)
        }
        .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The chapters of the open book. Tap one to go there.
struct ChapterList: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    /// Where you've been, in full, in place of the chapters.
    @State private var all = false
    /// Where Was I?, in place of the chapters.
    @State private var whereWasI = false
    /// The book map, in place of the chapters.
    @State private var cast = false
    /// What the open book's map has so far, for its row.
    @State private var castLoad: CastLoad?

    var body: some View {
        let player = model.player
        if let book = player.book, whereWasI {
            WhereWasIWithCast(model: model, book: book, back: { whereWasI = false }, done: { dismiss() })
                .presentationDragIndicator(.visible)
        } else if let book = player.book, cast {
            CastScreen(model: model, book: book, back: { cast = false }, done: { dismiss() })
                .presentationDragIndicator(.visible)
        } else if let book = player.book, all {
            AllPlaces(model: model, book: book, back: { all = false }, done: { dismiss() })
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.ground)
                .presentationDragIndicator(.visible)
        } else if let book = player.book {
            let now = player.chapter
            VStack(alignment: .leading, spacing: 0) {
                Text("Chapters").font(.system(size: 22, weight: .bold)).padding(.horizontal, 24).padding(.top, 26).accessibilityAddTraits(.isHeader)
                Text("\(book.chapters.count) \(book.chapters.count == 1 ? "chapter" : "chapters"), \(Words.length((book.duration - player.place) / player.speed)) left")
                    .font(.system(size: 14.5)).foregroundStyle(.secondary).monospacedDigit().padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 12)
                if model.comeback.book == book.id, model.comeback.hasWords {
                    Button { whereWasI = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.counterclockwise").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                                .frame(width: 30, height: 30).background(Theme.field, in: .rect(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Where was I?").font(.system(size: 15.5, weight: .semibold))
                                Text(model.bookMaps ? "Previously, what changed, the last lines" : "Previously, the last lines").font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 9).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.horizontal, 24).padding(.bottom, 10)
                }
                if model.bookMaps, let castLoad {
                    Button { cast = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                                .frame(width: 30, height: 30).background(Theme.field, in: .rect(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Book map").font(.system(size: 15.5, weight: .semibold))
                                Text(castLoad.words.map { "\($0) so far" } ?? (castLoad.waits ? castLoad.waitsWords : "Keep names and ideas as you listen"))
                                    .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 9).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.horizontal, 24).padding(.bottom, 10)
                }
                // Above the chapters, so scrolling to the one playing never hides it.
                RecentPlaces(model: model, book: book, all: { all = true }, done: { dismiss() })
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(book.chapters.enumerated()), id: \.offset) { index, chapter in
                                let end = index + 1 < book.chapters.count ? book.chapters[index + 1].start : book.duration
                                let marks = model.openMarks.filter { $0.pressed >= chapter.start && $0.pressed < end }.count
                                Button {
                                    player.seek(to: chapter.start, why: "chapter list")
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        Group {
                                            if index == now { Image(systemName: "waveform").font(.system(size: 14, weight: .semibold)) } else { Text("\(index + 1)").foregroundStyle(.secondary) }
                                        }
                                        .font(.system(size: 15)).monospacedDigit().frame(width: 26, alignment: .trailing)
                                        Text(chapter.title).font(.system(size: 17, weight: index == now ? .semibold : .regular)).lineLimit(1)
                                            .foregroundStyle(index < now ? .secondary : .primary)
                                        Spacer(minLength: 4)
                                        HStack(spacing: 3) { ForEach(0..<min(marks, 4), id: \.self) { _ in Circle().fill(Theme.mark).frame(width: 6, height: 6) } }
                                        Text(index == now ? "\(Words.length((end - player.place) / player.speed)) left" : Words.length(end - chapter.start))
                                            .font(.system(size: 15)).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                    .padding(.horizontal, 12).frame(height: 60)
                                    .background(index == now ? Theme.field : .clear, in: .rect(cornerRadius: 16))
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain).id(index)
                                .accessibilityLabel("\(chapter.title), \(marks) marks")
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                    .onAppear { proxy.scrollTo(max(0, now - 1), anchor: .top) }
                }
            }
            .background(Theme.ground)
            .presentationDragIndicator(.visible)
            .task(id: "\(book.id) \(book.showCast.map(String.init) ?? "rule")") {
                guard model.bookMaps else { return }
                await WordsFromAudio.shared.flush(model, book.id)
                castLoad = await CastLoad.load(MapDoor(book, in: model.library), listened: player.listened, place: player.place,
                                               marks: model.openMarks, showCast: book.showCast, passages: false)
            }
        }
    }
}

/// The seconds left before the next book, around its Play button.
private struct CountRing: View {
    let until: Date
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: still ? 1 : 1 / 30)) { now in
            let part = min(1, max(0, 1 - until.timeIntervalSince(now.date) / PlayingOn.wait))
            ZStack {
                Circle().stroke(.white.opacity(0.22), lineWidth: 3)
                Circle().trim(from: 0, to: part).stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
