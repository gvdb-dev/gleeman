import GleemanKit
import SwiftUI

/// A book map's colours, from the cover: one for each group of those who belong together. Pale signs, stronger lines.
struct MapColours {
    private let hues: [(hue: Double, much: Double)]

    init(_ look: Look) {
        func parts(_ c: Color) -> (red: Double, green: Double, blue: Double) {
            var (r, g, b, a) = (CGFloat.zero, CGFloat.zero, CGFloat.zero, CGFloat.zero)
            UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
            return (r, g, b)
        }
        hues = mapHues(tone: parts(look.tone), second: look.second.map(parts))
    }

    /// Behind letters, over the lines, so not see-through. Past the fourth group, and for those in none, the plain grey.
    func fill(_ group: Int?) -> Color {
        of(group) { h in (UIColor(hue: h.hue, saturation: min(0.13, h.much * 0.4), brightness: 0.9, alpha: 1), UIColor(hue: h.hue, saturation: min(0.45, h.much * 0.7), brightness: 0.3, alpha: 1)) } ?? Theme.node
    }

    /// Lines, and the one in the middle, which `Theme.ground` reads on.
    func line(_ group: Int?) -> Color {
        of(group) { h in (UIColor(hue: h.hue, saturation: min(0.65, h.much), brightness: 0.36, alpha: 1), UIColor(hue: h.hue, saturation: min(0.3, h.much * 0.5), brightness: 0.84, alpha: 1)) } ?? .primary
    }

    private func of(_ group: Int?, _ make: ((hue: Double, much: Double)) -> (light: UIColor, dark: UIColor)) -> Color? {
        guard let group, hues.indices.contains(group) else { return nil }
        let two = make(hues[group])
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? two.dark : two.light })
    }
}

/// Where everyone was on the whole map when one was put in the middle, on the screen, so the map round that one begins from there.
struct MapGlide {
    var points: [Int: CGPoint]
    var sizes: [Int: CGFloat]
}

/// How wide and how dark a line is drawn, by how much two are together.
struct LineLook {
    var width: CGFloat
    var opacity: Double

    init(_ strength: Double, most: Double, thin: Bool = false) {
        let w = mapWeight(strength, most: most)
        width = thin ? 0.9 + 3 * w : 1.3 + 6.7 * w
        opacity = 0.3 + 0.55 * w
    }
}

/// The book under the map, from its start to the listener's place, with a mark where each came in. Dragged back, the map is as it was there.
struct MapTime: View {
    /// Where each came in, how far the listener is, and where the map is now, in seconds. Nil at the place itself.
    let comings: [Double]
    let place: Double
    let now: Double?
    let tint: Color
    let spoken: String
    let move: (Double?) -> Void

    @GestureState private var held = false
    private static let knob: CGFloat = 20

    var body: some View {
        GeometryReader { geo in
            let run = max(1, geo.size.width - Self.knob), x = Self.knob / 2 + run * min(1, (now ?? place) / place), mid = geo.size.height / 2 + 4
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for c in comings {
                        let at = Self.knob / 2 + run * min(1, max(0, c / place))
                        context.fill(Path(roundedRect: CGRect(x: at - 1, y: mid - 15, width: 2, height: 6), cornerRadius: 1), with: .color(.primary.opacity(c <= now ?? place ? 0.5 : 0.22)))
                    }
                }
                Capsule().fill(Theme.field).frame(width: geo.size.width, height: 4).position(x: geo.size.width / 2, y: mid)
                Capsule().fill(tint).frame(width: x, height: 4).position(x: x / 2, y: mid)
                Circle().fill(Theme.card).overlay(Circle().stroke(tint, lineWidth: 2.5)).frame(width: Self.knob, height: Self.knob)
                    .scaleEffect(held ? 1.2 : 1).position(x: x, y: mid).animation(.easeOut(duration: 0.15), value: held)
            }
            .contentShape(.rect)
            .highPriorityGesture(DragGesture(minimumDistance: 0).updating($held) { _, state, _ in state = true }.onChanged { value in
                let share = (value.location.x - Self.knob / 2) / run
                move(share > 0.985 ? nil : max(0, share) * place)
            })
        }
        .frame(height: 40)
        .accessibilityElement().accessibilityLabel("Go through the book").accessibilityValue(spoken)
        .accessibilityAdjustableAction { way in
            // From one coming in to the next.
            switch way {
            case .increment: move(mapStep(comings, from: now, place: place, on: true))
            case .decrement: move(mapStep(comings, from: now, place: place, on: false))
            @unknown default: break
            }
        }
    }
}
