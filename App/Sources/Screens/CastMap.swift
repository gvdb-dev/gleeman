import GleemanKit
import SwiftUI

/// The map: one person in the middle and up to eight they are linked to around them. A thicker line is more scenes; a dark line
/// with words is a link the listener named. A tap shows the two together, a second puts that person in the middle, and anyone can
/// be dragged: the lines follow and everything settles back.
struct CastMap: View {
    let model: Model
    let book: Book
    let member: CastEntry
    let centre: (Int) -> Void
    let open: (Int) -> Void
    let link: (Int) -> Void

    @State private var picked: Int?
    /// Who is being dragged, and how far from their place.
    @GestureState(resetTransaction: Transaction(animation: UIAccessibility.isReduceMotionEnabled ? nil : .spring(duration: 0.55, bounce: 0.35)))
    private var dragging: (id: Int, pull: CGSize)?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let around = Array(member.linked.prefix(8)), chosen = around.first { $0.id == picked } ?? around.first
        VStack(spacing: 0) {
            GeometryReader { geo in
                let spots = places(around, in: geo.size), middle = moved(member.person.id, CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                ZStack {
                    ForEach(around) { other in
                        let end = moved(other.id, spots[other.id] ?? middle)
                        LinkLine(from: middle, to: end)
                            .stroke(other.label == nil ? Color.primary.opacity(0.25) : Color.primary, style: StrokeStyle(lineWidth: 1.2 + min(5, CGFloat(other.scenes) / 3), lineCap: .round))
                    }
                    ForEach(around) { other in
                        if let label = other.label {
                            let end = moved(other.id, spots[other.id] ?? middle)
                            Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1).padding(.horizontal, 8).frame(maxWidth: 130).frame(height: 22).fixedSize()
                                .background(Theme.ground, in: .capsule).overlay(Capsule().stroke(.primary))
                                .position(x: middle.x + (end.x - middle.x) * 0.56, y: middle.y + (end.y - middle.y) * 0.56)
                                .allowsHitTesting(false)
                        }
                    }
                    ForEach(around) { other in
                        let spot = spots[other.id] ?? middle
                        node(other.name, size: 58, fill: chosen?.id == other.id ? Theme.mark : Theme.node, ink: chosen?.id == other.id ? Theme.markInk : .primary, above: spot.y < geo.size.height / 2 - 1)
                            .position(moved(other.id, spot))
                            .gesture(drag(other.id))
                            .onTapGesture { if chosen?.id == other.id { centre(other.id) } else { picked = other.id } }
                            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                            .accessibilityLabel("\(other.name). \(other.phrase). \(scenes(other.scenes))")
                            .accessibilityAction(named: "Put in the middle") { centre(other.id) }
                    }
                    node(member.person.name, size: 76, fill: .primary, ink: Theme.ground, above: nil)
                        .position(middle)
                        .gesture(drag(member.person.id))
                        .accessibilityLabel("\(member.person.name), in the middle")
                }
            }
            .padding(.vertical, 18)
            if let chosen { panel(chosen) }
        }
        .onChange(of: member.person.id) { picked = nil }
    }

    // MARK: The two together

    private func panel(_ other: CastLinked) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            castHeading("\(member.person.name) and \(other.name)")
            HStack(spacing: 12) {
                Avatar(name: other.name)
                VStack(alignment: .leading, spacing: 1) {
                    Text(other.phrase.isEmpty ? other.name : other.phrase).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                    Text([other.label == nil ? nil : "You said", other.scenes > 0 ? "\(other.label == nil ? "Together" : "together") in \(scenes(other.scenes))" : nil].compactMap(\.self).joined(separator: " · "))
                        .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            Divider()
            Flow(line: 8, gap: 8) {
                if let range = other.together?.range {
                    let previously = model.previously
                    let on = previously.book == book.id && previously.range == range && (previously.playing || previously.preparing)
                    capsule(on ? "Stop" : "First scene", icon: on ? "stop.fill" : "play.fill") { on ? previously.stop() : model.hear(book, range) }
                }
                capsule(other.label == nil ? "Name link" : "Change link") { link(other.id) }
                capsule("Open \(other.name.split(separator: " ").first.map(String.init) ?? other.name)") { open(other.id) }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 22).padding(.bottom, 24)
    }

    // MARK: Pieces

    private func node(_ name: String, size: CGFloat, fill: Color, ink: Color, above: Bool?) -> some View {
        let words = name.split(separator: " ")
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first.map { String($0).uppercased() } }.joined()
        return Text(letters).font(.system(size: size * 0.28, weight: .semibold)).foregroundStyle(ink).frame(width: size, height: size)
            .background(fill, in: .circle).overlay(Circle().stroke(Theme.ground, lineWidth: 4))
            .overlay {
                if let above {
                    Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1).frame(width: 112).offset(y: (above ? -1 : 1) * (size / 2 + 12))
                }
            }
            .contentShape(.circle)
    }

    private func places(_ around: [CastLinked], in size: CGSize) -> [Int: CGPoint] {
        let spots = castMapPlaces(around.count)
        return Dictionary(zip(around, spots).map { other, s in
            (other.id, CGPoint(x: size.width / 2 + s.x * (size.width / 2 - 62), y: size.height / 2 + s.y * (size.height / 2 - 52)))
        }, uniquingKeysWith: { a, _ in a })
    }

    /// Where someone shows: with the finger while dragged, and leaning a little after whoever is.
    private func moved(_ id: Int, _ p: CGPoint) -> CGPoint {
        guard let dragging else { return p }
        let share: CGFloat = dragging.id == id ? 1 : still ? 0 : 0.12
        return CGPoint(x: p.x + dragging.pull.width * share, y: p.y + dragging.pull.height * share)
    }

    private func drag(_ id: Int) -> some Gesture {
        DragGesture(minimumDistance: 6).updating($dragging) { value, state, _ in state = (id, value.translation) }
    }
}

/// A line whose ends move with whatever they join.
private struct LinkLine: Shape {
    var from: CGPoint
    var to: CGPoint
    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set { from.animatableData = newValue.first; to.animatableData = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: from)
        p.addLine(to: to)
        return p
    }
}
