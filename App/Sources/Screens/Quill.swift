import GleemanKit
import SwiftUI

/// Quill, the raven in headphones, as drawn.
struct QuillView: View {
    let mood: QuillMood

    var body: some View {
        Image("Quill-\(mood.rawValue)").resizable().interpolation(.high).scaledToFit()
            .accessibilityLabel("\(Stats.name), a small raven")
    }
}

/// A badge's medal: in its colours when earned, grey otherwise, with how close it is as a ring on its white border.
struct MedalView: View {
    let badge: Badge
    var earned = true
    var progress: Double?

    var body: some View {
        Image("Badge-\(badge.rawValue)\(earned ? "" : "-grey")").resizable().interpolation(.high).scaledToFit()
            .overlay {
                if !earned, let progress {
                    GeometryReader { geo in
                        let w = geo.size.width * 0.046
                        ZStack {
                            Circle().stroke(.black.opacity(0.08), lineWidth: w)
                            Circle().trim(from: 0, to: max(0.02, progress)).stroke(Color(red: 0.373, green: 0.58, blue: 0.533), style: .init(lineWidth: w, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .padding(geo.size.width * 0.036)
                    }
                }
            }
            // The border is white, so it is lifted off a light page.
            .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1)
            .accessibilityLabel(badge.name)
    }
}

/// The dark green of the stats cards, lit from the top right.
struct StatsCardBackground: View {
    var corner: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            RadialGradient(stops: [.init(color: Color(red: 0.184, green: 0.353, blue: 0.333), location: 0),
                                   .init(color: Color(red: 0.106, green: 0.188, blue: 0.176), location: 0.55),
                                   .init(color: Color(red: 0.071, green: 0.106, blue: 0.102), location: 1)],
                           center: UnitPoint(x: 0.85, y: 0), startRadius: 0, endRadius: max(geo.size.width, geo.size.height) * 1.1)
        }
        .clipShape(.rect(cornerRadius: corner))
    }
}

/// The ring of the week against its goal.
struct GoalRing: View {
    let fraction: Double
    var size: CGFloat = 80
    var line: CGFloat = 9

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.14), lineWidth: line)
            Circle().trim(from: 0, to: fraction)
                .stroke(LinearGradient(colors: [Color(red: 0.725, green: 0.788, blue: 0.769), .white], startPoint: .leading, endPoint: .trailing),
                        style: .init(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((fraction * 100).rounded()))%").font(.system(size: size * 0.2, weight: .bold)).foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

/// Bars for days or months, light, with the one under way darker, and a dashed goal line if there is one.
struct StatsBars: View {
    let bars: [Double]
    /// The bar under way, drawn darker; nil when the period is over.
    var current: Int?
    var goal: Double?
    var labels: [String]?
    var height: CGFloat = 150
    var gap: CGFloat = 10
    /// What VoiceOver says for each bar, "Monday, 1 hour 20 minutes". With none, it passes over the bars.
    var spoken: [String] = []

    var body: some View {
        let top = max(bars.max() ?? 0, (goal ?? 0) * 1.25, 1)
        VStack(spacing: 10) {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(bars.indices, id: \.self) { i in
                            let h = max(geo.size.height * bars[i] / top, bars[i] > 0 ? 6 : 4)
                            UnevenRoundedRectangle(topLeadingRadius: min(8, h / 2), topTrailingRadius: min(8, h / 2))
                                .fill(i == current
                                      ? AnyShapeStyle(Color.white.opacity(0.22))
                                      : AnyShapeStyle(LinearGradient(colors: [Color(red: 0.89, green: 0.925, blue: 0.914), Color(red: 0.71, green: 0.784, blue: 0.761)], startPoint: .top, endPoint: .bottom)))
                                .frame(height: h).frame(maxWidth: .infinity)
                                // As tall as the whole chart to VoiceOver, so a finger finds a day with nothing too.
                                .frame(height: geo.size.height, alignment: .bottom)
                                .accessibilityElement().accessibilityLabel(spoken.indices.contains(i) ? spoken[i] : "").accessibilityHidden(spoken.isEmpty)
                        }
                    }
                    if let goal, goal > 0 {
                        let y = geo.size.height * (1 - goal / top)
                        Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y)) }
                            .stroke(.white.opacity(0.45), style: .init(lineWidth: 1.5, dash: [5, 4]))
                        Text("goal").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                            .position(x: geo.size.width - 14, y: y - 12)
                            .accessibilityLabel("Goal, \(spokenLength(goal) ?? "nothing") a day")
                    }
                }
            }
            .frame(height: height)
            if let labels {
                HStack(spacing: gap) {
                    ForEach(labels.indices, id: \.self) { i in
                        Text(labels[i]).font(.system(size: 13, weight: i == current ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(i == current ? 0.9 : 0.6)).lineLimit(1).fixedSize()
                            .frame(maxWidth: .infinity).accessibilityHidden(true)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityHidden(spoken.isEmpty)
    }
}

/// "6h20min", large, with small units, as drawn.
struct BigTime: View {
    let seconds: Double
    var size: CGFloat = 44

    var body: some View {
        let minutes = Int((seconds / 60).rounded()), h = minutes / 60, m = minutes % 60
        let big = Font.system(size: size, weight: .bold), small = Font.system(size: size * 0.45, weight: .semibold)
        Group {
            if h == 0 { Text("\(m)").font(big) + Text("min").font(small) } else { Text("\(h)").font(big) + Text("h").font(small) + Text("\(m)").font(big) + Text("min").font(small) }
        }
        .tracking(-1).foregroundStyle(.white).monospacedDigit()
        .accessibilityLabel(Words.span(seconds))
    }
}

/// Quill, small and round, with what Quill has to say; or just the line when Quill has been sent away.
struct QuillSays: View {
    let mood: QuillMood
    let line: String

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if Stats.quill {
                QuillView(mood: mood).padding(4).frame(width: 66, height: 66)
                    .background(Color(red: 0.93, green: 0.94, blue: 0.95), in: .circle)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(Stats.quill ? "\(Stats.name) says" : "Did you know").font(.system(size: 15)).foregroundStyle(.white.opacity(0.6))
                Text(line).font(.system(size: 18)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// A white tile with a figure and what it counts.
struct FigureTile: View {
    let figure: String
    let label: String
    var mark = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                if mark { Circle().fill(Theme.mark).frame(width: 11, height: 11) }
                Text(figure).font(.system(size: 30, weight: .bold)).tracking(-0.5).monospacedDigit()
            }
            Text(label).font(.system(size: 16)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 16)
        .background(Theme.card, in: .rect(cornerRadius: 22))
    }
}
