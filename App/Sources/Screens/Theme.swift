import GleemanKit
import SwiftUI
import UIKit

enum Theme {
    /// Yellow means a mark, and nothing else.
    static let mark = Color(red: 0.949, green: 0.761, blue: 0.188)
    static let markInk = Color(red: 0.165, green: 0.125, blue: 0)
    static let ground = dynamic(light: (0.965, 0.969, 0.965), dark: (0.055, 0.067, 0.067))
    static let paper = dynamic(light: (0.984, 0.980, 0.965), dark: (0.055, 0.067, 0.067))
    static let card = dynamic(light: (1, 1, 1), dark: (0.102, 0.118, 0.118))
    static let field = Color.primary.opacity(0.07)
    /// Words about something the listener kept, beside or on the mark's yellow.
    static let keptInk = dynamic(light: (0.478, 0.353, 0), dark: (0.949, 0.761, 0.188))
    static let keptGround = dynamic(light: (0.984, 0.933, 0.761), dark: (0.247, 0.200, 0.051))
    /// A person on Cast's map, over its lines, so not see-through.
    static let node = dynamic(light: (0.890, 0.906, 0.898), dark: (0.180, 0.200, 0.200))
    static let hair = Color.primary.opacity(0.1)
    /// A solid black, or white in the dark. `Color.primary` as a fill is drawn see-through on a half-height sheet.
    static let ink = dynamic(light: (0, 0, 0), dark: (1, 1, 1))

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// The colours a cover gives its screen.
struct Look {
    /// The cover's lower colour, darkened until white text reads on it.
    var tone: Color
    /// The colour along the cover's top edge, carried up behind the clock.
    var edge: Color
    /// A pale top edge wants a dark clock.
    var pale: Bool
    /// Another colour of the cover, where it has one: the second on its book map.
    var second: Color?

    private static let inks: [(Double, Double, Double)] = [
        (0.165, 0.184, 0.400), (0.133, 0.220, 0.173), (0.227, 0.059, 0.078), (0.114, 0.227, 0.310),
        (0.231, 0.184, 0.271), (0.059, 0.298, 0.290), (0.353, 0.196, 0.118), (0.173, 0.243, 0.341),
    ]

    /// The colour of a cover drawn from a title: always the same for the same title.
    static func ink(for title: String) -> (Double, Double, Double) {
        inks[title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % inks.count]
    }

    static func drawn(for title: String) -> Look {
        let c = ink(for: title)
        return Look(tone: Color(red: c.0 * 0.5, green: c.1 * 0.5, blue: c.2 * 0.5), edge: Color(red: c.0, green: c.1, blue: c.2), pale: false)
    }
}

extension UIImage {
    func look() -> Look {
        // Fine enough that the top row is the cover's very edge, so the strip above meets it without a seam.
        let n = 32
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        guard let cgImage, let context = CGContext(data: &pixels, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return Look(tone: Color(white: 0.1), edge: Color(white: 0.1), pale: false) }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: n, height: n))
        func average(rows: Range<Int>) -> (Double, Double, Double) {
            var sum = (0.0, 0.0, 0.0)
            for row in rows { for column in 0..<n {
                let i = (row * n + column) * 4
                sum.0 += Double(pixels[i]); sum.1 += Double(pixels[i + 1]); sum.2 += Double(pixels[i + 2])
            } }
            let count = Double(rows.count * n) * 255
            return (sum.0 / count, sum.1 / count, sum.2 / count)
        }
        func light(_ c: (Double, Double, Double)) -> Double { 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2 }
        /// The colour of the lower third, leaning to its colourful parts so white margins do not wash it out.
        func colour(rows: Range<Int>) -> (Double, Double, Double) {
            var sum = (0.0, 0.0, 0.0), total = 0.0
            for row in rows { for column in 0..<n {
                let i = (row * n + column) * 4
                let c = (Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i + 2]) / 255)
                let high = max(c.0, c.1, c.2), low = min(c.0, c.1, c.2)
                let weight = (high > 0 ? (high - low) / high : 0) + 0.04
                sum.0 += c.0 * weight; sum.1 += c.1 * weight; sum.2 += c.2 * weight; total += weight
            } }
            return (sum.0 / total, sum.1 / total, sum.2 / total)
        }
        let top = average(rows: 0..<1), bottom = colour(rows: (n * 2 / 3)..<n)
        let scale = min(1, 0.11 / max(0.001, light(bottom)))
        let edge = top
        var all: [(red: Double, green: Double, blue: Double)] = []
        for i in stride(from: 0, to: pixels.count, by: 4) { all.append((Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i + 2]) / 255)) }
        let second = mapSecond(all, tone: bottom).map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
        return Look(tone: Color(red: bottom.0 * scale, green: bottom.1 * scale, blue: bottom.2 * scale),
                    edge: Color(red: edge.0, green: edge.1, blue: edge.2), pale: light(edge) > 0.6, second: second)
    }
}

extension UIImage {
    /// The picture without the plain bars of a cover padded out to a square. `coverTrim` decides what counts as a bar.
    func trimmed() -> UIImage {
        let n = 64
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        guard let cgImage, let context = CGContext(data: &pixels, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return self }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: n, height: n))
        func differs(_ x: Int, _ y: Int) -> Bool {
            let i = (y * n + x) * 4
            return abs(Int(pixels[i]) - Int(pixels[0])) + abs(Int(pixels[i + 1]) - Int(pixels[1])) + abs(Int(pixels[i + 2]) - Int(pixels[2])) > 36
        }
        func busy(column x: Int) -> Bool { (0..<n).filter { differs(x, $0) }.count > n / 16 }
        func busy(row y: Int) -> Bool { (0..<n).filter { differs($0, y) }.count > n / 16 }
        guard let trim = coverTrim(rows: (0..<n).map(busy(row:)), columns: (0..<n).map(busy(column:))) else { return self }
        let left = trim.columns.lowerBound, top = trim.rows.lowerBound
        let width = Double(trim.columns.count) / Double(n), height = Double(trim.rows.count) / Double(n)
        let w = Double(cgImage.width), h = Double(cgImage.height)
        let box = CGRect(x: Double(left) / Double(n) * w, y: Double(top) / Double(n) * h, width: width * w, height: height * h).integral
        return cgImage.cropping(to: box).map { UIImage(cgImage: $0) } ?? self
    }
}

/// A book's cover, or one drawn from its title where the file had none.
struct CoverView: View {
    let book: Book
    let model: Model

    var body: some View {
        GeometryReader { geo in
            if let image = model.cover(for: book, CoverSize(points: geo.size.width)) {
                let shape = image.size.width / max(1, image.size.height)
                if shape > 0.93 && shape < 1.08 {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                } else {
                    // A cover that is not square sits whole on a soft, enlarged copy of itself.
                    ZStack {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height)
                            .blur(radius: geo.size.width * 0.09, opaque: true).overlay(Color.black.opacity(0.18)).clipped()
                        Image(uiImage: image).resizable().scaledToFit().padding(.vertical, geo.size.width * 0.045)
                            .shadow(color: .black.opacity(0.35), radius: geo.size.width * 0.03, y: geo.size.width * 0.015)
                    }
                    .frame(width: geo.size.width, height: geo.size.height).clipped()
                }
            } else {
                let c = Look.ink(for: book.title), w = geo.size.width
                ZStack(alignment: .topLeading) {
                    Color(red: c.0, green: c.1, blue: c.2)
                    VStack(alignment: .leading, spacing: w * 0.06) {
                        Rectangle().frame(width: w * 0.11, height: max(1.5, w * 0.012))
                        Text(book.title).font(.system(size: w * 0.115, weight: .semibold, design: .serif)).lineLimit(4).minimumScaleFactor(0.6)
                        Spacer(minLength: 0)
                        Text(book.author.uppercased()).font(.system(size: max(5, w * 0.042))).kerning(w * 0.006).opacity(0.8).lineLimit(1)
                    }
                    .foregroundStyle(Color(red: 0.945, green: 0.918, blue: 0.847))
                    .padding(w * 0.085)
                }
            }
        }
        // A cover filled from a picture that is not square reaches past the square while clipped,
        // so only the square is touched: a tall cover must not catch taps meant for what is above it.
        .aspectRatio(1, contentMode: .fit)
        .contentShape(.rect)
        .accessibilityLabel("Cover of \(book.title)")
    }
}

enum Words {
    /// 18:24, or 1:12:40.
    static func clock(_ seconds: Double) -> String {
        let s = Int(min(max(0, seconds), 1e9))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 43 min, or 2 h 41 min.
    static func length(_ seconds: Double) -> String { lengthWords(seconds) }

    /// 1.2×, 1.25×, 1×.
    static func speed(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}

/// The small bar with play and Mark, shown wherever the cover screen is not.
struct MiniBar: View {
    let model: Model
    var open: (() -> Void)?
    @Environment(\.playerSpace) private var space

    var body: some View {
        if let book = model.player.book {
            // The book has ended: the next one is about to start by itself, or was held and is what Play goes on with.
            let next = model.playingOn.next(after: book), starting = next != nil && model.playingOn.until != nil
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    CoverView(book: book, model: model).frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 8)).growsIntoPlayer(space).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(book.title).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                        Text(next.map { "Next: \($0.title)" } ?? (model.player.chapterTitle == book.title ? book.author : model.player.chapterTitle)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
                .onTapGesture { open?() }
                .readsAsButton("Opens the player") { open?() }
                Button { if starting { model.player.pause() } else if !model.playingOn.pressed(.play) { model.player.toggle() } } label: {
                    Image(systemName: model.player.isPlaying || starting ? "pause.fill" : "play.fill").font(.system(size: 22)).frame(width: 44, height: 44)
                }
                .foregroundStyle(.primary)
                .accessibilityLabel(starting ? "Stay here" : model.player.isPlaying ? "Pause" : next.map { "Play \($0.title)" } ?? "Play")
                if model.player.markButton.showsOnSmallBar { MarkCircle(model: model) }
            }
            .padding(.leading, 12).padding(.trailing, 10)
            .frame(height: 68)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 12).padding(.bottom, 4)
        }
    }
}

/// The round yellow Mark button of the small bar.
struct MarkCircle: View {
    let model: Model

    var body: some View {
        Button { Task { await model.marking.mark(from: .button, pressed: .now) } } label: {
            MarkSymbol(marked: model.marked, size: 19)
                .frame(width: 48, height: 48).background(Theme.mark, in: .circle).foregroundStyle(Theme.markInk).pressedIn(model.justMarked)
        }
        .accessibilityLabel("Mark")
    }
}

/// The app's switch: dark when on, never yellow, as yellow means a mark. In dark mode it is turned round, white with a dark knob: the system's
/// white knob is lost on a white track.
struct PlainSwitch: ToggleStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.labelsVisibility) private var labels
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        if scheme == .dark {
            Button { withAnimation(.snappy(duration: 0.2)) { configuration.isOn.toggle() } } label: {
                HStack(spacing: 12) {
                    if labels != .hidden { configuration.label; Spacer(minLength: 0) }
                    Capsule().fill(configuration.isOn ? Color(white: 0.92) : Color(white: 0.36))
                        .frame(width: 51, height: 31)
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Circle().fill(configuration.isOn ? Color(white: 0.08) : .white).frame(width: 27, height: 27).padding(2)
                        }
                        .opacity(isEnabled ? 1 : 0.4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        } else {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch).tint(Color.primary.opacity(0.85))
        }
    }
}

extension ToggleStyle where Self == PlainSwitch {
    static var plainSwitch: PlainSwitch { PlainSwitch() }
}
