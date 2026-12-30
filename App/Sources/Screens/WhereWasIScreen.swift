import GleemanKit
import SwiftUI

/// Where Was I?: Previously and what changed at the top, and under them the thread of what has been heard, chapters and marks
/// down a line, cues for the last 90 minutes heard, and "You are here" with the last two sentences. It opens at "You are here".
/// Only what was heard, up to the place, is shown. A tap on a line plays it on Previously's playhead; a tap on it while it
/// plays goes there in the book, leaving the way back.
struct WhereWasIScreen: View {
    let model: Model
    let book: Book
    let back: () -> Void
    /// Closes the sheet, after a jump, so the way back shows on the cover.
    let done: () -> Void
    /// Opens a person in Cast, by one of their spellings. `WhereWasIWithCast` fills it in.
    var openPerson: (String) -> Void = { _ in }

    private static let soft = Color.secondary
    private static let line = Color(red: 0.769, green: 0.796, blue: 0.784)

    @State private var allChanged = false

    var body: some View {
        let comeback = model.comeback
        VStack(alignment: .leading, spacing: 0) {
            if comeback.book == book.id, let catchUp = comeback.catchUp {
                pinned(catchUp)
                Divider()
                thread(catchUp)
            } else {
                header
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.ground)
        .task(id: book.id) {
            comeback.asking = true
            await comeback.prepare(model, book)
        }
        .onDisappear { comeback.asking = false }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).background(Theme.field, in: .circle)
            }
            .buttonStyle(.plain).accessibilityLabel("Back").padding(.top, 4).padding(.bottom, 8)
            Text("Where was I?").font(.system(size: 25, weight: .bold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
            Text([book.title, awayWords(model.comeback.away)].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 2)
        }
        .padding(.horizontal, 22).padding(.top, 22)
    }

    /// Previously and what changed, which stay at the top while the thread scrolls.
    private func pinned(_ catchUp: CatchUp) -> some View {
        let previously = model.previously
        return VStack(alignment: .leading, spacing: 0) {
            header
            if let replay = catchUp.replay {
                let on = isPlaying(replay)
                Button { on ? previously.stop() : previously.play(model, book, replay) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 14))
                        Text(on ? "Stop" : "Previously").font(.system(size: 16, weight: .semibold))
                        ReplayClock(previously: previously, on: on, length: replay.upperBound - replay.lowerBound)
                    }
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(Color.primary, in: .capsule)
                    .foregroundStyle(Theme.ground)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(on ? "Stop Previously" : "Previously, \(Words.length(replay.upperBound - replay.lowerBound))")
                .padding(.horizontal, 22).padding(.top, 12)
            }
            if model.comeback.castOn, !catchUp.changed.isEmpty {
                Text("What changed").font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 4)
                // With many, the first few: these stay at the top, and the thread under them must show too.
                if catchUp.changed.count > 5, !allChanged {
                    changes(catchUp, 4)
                    Button { allChanged = true } label: {
                        Text("Show all \(catchUp.changed.count)").font(.system(size: 14.5, weight: .semibold)).padding(.vertical, 8).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.horizontal, 22)
                } else if catchUp.changed.count > 5 {
                    ScrollView { changes(catchUp, catchUp.changed.count) }.frame(height: 230)
                } else {
                    changes(catchUp, catchUp.changed.count)
                }
            }
            Spacer().frame(height: 8)
        }
    }

    private func changes(_ catchUp: CatchUp, _ most: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(catchUp.changed.prefix(most).enumerated()), id: \.offset) { index, change in
                changeRow(change, spelling: index < catchUp.changedPeople.count ? catchUp.changedPeople[index] : nil)
                if index < most - 1 { Divider() }
            }
        }
        .padding(.horizontal, 22)
    }

    @ViewBuilder private func changeRow(_ change: Change, spelling: String?) -> some View {
        switch change {
        case .new(let name):
            changeLine("plus", Color(red: 0.890, green: 0.937, blue: 0.902), Color(red: 0.184, green: 0.416, blue: 0.247), "New: ", name, person: spelling)
        case .back(let name, let chapters):
            changeLine("arrow.uturn.backward", Color(red: 0.902, green: 0.925, blue: 0.953), Color(red: 0.212, green: 0.341, blue: 0.478),
                       "Back after \(chapters) \(chapters == 1 ? "chapter" : "chapters"): ", name, person: spelling)
        case .together(let a, let b):
            changeLine("arrow.left.arrow.right", Color(red: 0.937, green: 0.914, blue: 0.953), Color(red: 0.369, green: 0.247, blue: 0.471),
                       "First scenes together: ", "\(a) and \(b)", person: nil)
        }
    }

    private func changeLine(_ symbol: String, _ back: Color, _ ink: Color, _ lead: String, _ names: String, person: String?) -> some View {
        Button { if let person { openPerson(person) } } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(ink).frame(width: 30, height: 30).background(back, in: .rect(cornerRadius: 9))
                Text("\(Text(lead))\(Text(names).fontWeight(.semibold))").font(.system(size: 15)).lineLimit(2)
                Spacer(minLength: 4)
                if person != nil { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary) }
            }
            .padding(.vertical, 7).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(person == nil)
    }

    // MARK: The thread

    private enum Item {
        case label
        case chapter(Int, old: Bool, ahead: Bool)
        case cue(Cue)
        case mark(Mark)
        case here
    }

    /// The thread in book order: every chapter up to the place with its marks, the cues, "You are here", then the chapters ahead.
    private func items(_ catchUp: CatchUp) -> (heard: [Item], ahead: [Item]) {
        let place = model.comeback.place, chapters = book.chapters
        let now = chapterIndex(at: place, in: chapters)
        let marks = model.openMarks.filter { $0.pressed < place }
        let firstCue = catchUp.cues.first.map { chapterIndex(at: $0.scene.lastLineStart, in: chapters) }
        // Sorted into their chapters once, as a long book can have hundreds of both.
        let cues = Dictionary(grouping: catchUp.cues) { chapterIndex(at: $0.scene.lastLineStart, in: chapters) }
        let marked = Dictionary(grouping: marks) { chapterIndex(at: $0.pressed, in: chapters) }
        var heard: [Item] = []
        for i in 0...max(0, min(now, chapters.count - 1)) where !chapters.isEmpty {
            if i == firstCue, i > 0 { heard.append(.label) }
            heard.append(.chapter(i, old: i < (firstCue ?? now), ahead: false))
            var inside: [(Double, Item)] = (cues[i] ?? []).map { ($0.scene.lastLineStart, .cue($0)) }
            inside += (marked[i] ?? []).map { ($0.start, .mark($0)) }
            heard += inside.sorted { $0.0 < $1.0 }.map(\.1)
        }
        heard.append(.here)
        let ahead: [Item] = chapters.indices.filter { $0 > now }.map { .chapter($0, old: false, ahead: true) }
        return (heard, ahead)
    }

    private func thread(_ catchUp: CatchUp) -> some View {
        let all = items(catchUp)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(all.heard.enumerated()), id: \.offset) { _, item in row(item, catchUp) }
                    }
                    .background(alignment: .topLeading) { Self.line.frame(width: 2).padding(.leading, 9) }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(all.ahead.enumerated()), id: \.offset) { _, item in row(item, catchUp) }
                    }
                    .background(alignment: .topLeading) {
                        GeometryReader { geo in
                            Path { $0.move(to: CGPoint(x: 10, y: 0)); $0.addLine(to: CGPoint(x: 10, y: geo.size.height)) }
                                .stroke(Self.line.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 40)
            }
            .onAppear { proxy.scrollTo("here", anchor: UnitPoint(x: 0.5, y: 0.8)) }
        }
    }

    @ViewBuilder private func row(_ item: Item, _ catchUp: CatchUp) -> some View {
        let chapters = book.chapters
        switch item {
        case .label:
            Text("Cues from here: the last 90 minutes heard").font(.system(size: 12)).italic().foregroundStyle(.secondary)
                .padding(.leading, 32).padding(.vertical, 2)
        case .chapter(let i, let old, let ahead):
            let end = i + 1 < chapters.count ? chapters[i + 1].start : book.duration
            Button {
                model.player.seek(to: chapters[i].start)
                done()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 16, alignment: .leading)
                    Text(chapters[i].title).font(.system(size: 16.5, weight: old || ahead ? .medium : .semibold))
                        .foregroundStyle(ahead ? Color.secondary.opacity(0.8) : old ? Color.secondary : Color.primary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(Words.length(end - chapters[i].start)).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.leading, 32).padding(.top, 11).padding(.bottom, 9)
                .background(alignment: .topLeading) {
                    Circle().strokeBorder(ahead ? Self.line : old ? Color.secondary : Color.primary, lineWidth: 2.5).background(Circle().fill(Theme.ground))
                        .frame(width: 14, height: 14).padding(.leading, 3).padding(.top, 14)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chapter \(i + 1), \(chapters[i].title)")
        case .cue(let cue):
            let start = cue.scene.lastLineStart
            let meta = Text(Words.clock(start - chapters[chapterIndex(at: start, in: chapters)].start))
            let names = cue.names.isEmpty ? nil : cue.names.joined(separator: " · ")
            line(meta: names.map { Text("\(meta) · \(Text($0).fontWeight(.semibold).foregroundStyle(.primary.opacity(0.8)))") } ?? meta,
                 text: cue.line, range: cue.range, marker: AnyView(Circle().fill(Color.secondary).frame(width: 8, height: 8).padding(.leading, 6).padding(.top, 16)))
        case .mark(let mark):
            let at = Words.clock(mark.start - chapters[chapterIndex(at: mark.start, in: chapters)].start)
            line(meta: Text("Mark · \(at)"), text: mark.text, range: mark.start...max(mark.start + 1, mark.end),
                 marker: AnyView(RoundedRectangle(cornerRadius: 4).fill(Theme.mark).frame(width: 14, height: 14).padding(.leading, 3).padding(.top, 14)))
        case .here:
            here(catchUp).id("here")
        }
    }

    /// A cue or a mark: its time and names, its line, and play.
    private func line(meta: Text, text: String, range: ClosedRange<Double>, marker: AnyView) -> some View {
        let previously = model.previously
        let on = isPlaying(range)
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                meta.font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
                if !text.isEmpty { Text("\u{201C}\(text)\u{201D}").font(.system(size: 15, design: .serif)).lineSpacing(2) }
                if on { ReplayBar(previously: previously).padding(.top, 6) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture {
                if on {
                    previously.goToWords()
                    done()
                } else {
                    previously.play(model, book, range)
                }
            }
            Button { on ? previously.stop() : previously.play(model, book, range) } label: {
                Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 11)).frame(width: 32, height: 32)
                    .background(Theme.card, in: .circle).overlay(Circle().stroke(Theme.hair))
            }
            .buttonStyle(.plain).padding(.top, 6)
            .accessibilityLabel(on ? "Stop" : "Play")
        }
        .padding(.leading, 32).padding(.vertical, 7)
        .background(alignment: .topLeading) { marker }
    }

    private func here(_ catchUp: CatchUp) -> some View {
        // The place the catch-up was made at, so the time and the lines always go together.
        let place = model.comeback.place
        let chapterStart = book.chapters.isEmpty ? 0 : book.chapters[chapterIndex(at: place, in: book.chapters)].start
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("You are here").font(.system(size: 16.5, weight: .bold))
                Text(Words.clock(place - chapterStart)).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
            }
            if !catchUp.hereLines.isEmpty {
                Text(catchUp.hereLines.joined(separator: " ")).font(.system(size: 16, design: .serif)).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(Theme.card, in: .rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.hair))
                    .padding(.top, 8)
            }
            if let scene = catchUp.sceneReplay {
                let on = isPlaying(scene)
                Button { on ? model.previously.stop() : model.previously.play(model, book, scene) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: on ? "stop.fill" : "arrow.counterclockwise").font(.system(size: 12, weight: .bold))
                        Text(on ? "Stop" : "Replay from the start of this scene").font(.system(size: 14.5, weight: .semibold))
                    }
                    .padding(.horizontal, 14).frame(height: 36)
                    .background(Theme.field, in: .capsule)
                }
                .buttonStyle(.plain).padding(.top, 10)
            }
        }
        .padding(.leading, 32).padding(.top, 12).padding(.bottom, 10)
        .background(alignment: .topLeading) {
            Circle().fill(Color.primary).frame(width: 20, height: 20)
                .background(Circle().fill(Theme.field).padding(-4)).background(Circle().fill(Theme.ground).padding(-4))
                .padding(.top, 13)
        }
    }

    private func isPlaying(_ range: ClosedRange<Double>) -> Bool {
        let previously = model.previously
        return previously.book == book.id && previously.range == range && (previously.playing || previously.preparing)
    }
}

/// How far Previously has played, or its length while it does not play. A view of its own, so only it is drawn again as the
/// replay moves, not the whole screen.
private struct ReplayClock: View {
    let previously: Previously
    let on: Bool
    let length: Double

    var body: some View {
        Text(Words.clock(on && previously.length > 0 ? previously.progress * previously.length : length))
            .font(.system(size: 16, weight: .medium)).monospacedDigit().opacity(0.6)
    }
}

/// The line under a passage while it plays, which fills as it goes. Its own view, for the same reason.
private struct ReplayBar: View {
    let previously: Previously

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.field)
                Capsule().fill(Color.primary).frame(width: geo.size.width * previously.progress)
            }
        }
        .frame(height: 3)
    }
}
