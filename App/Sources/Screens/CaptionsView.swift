import GleemanKit
import SwiftUI

/// The line being read, over the lower part of the cover: what was said a little dimmer, the rest white.
struct CaptionsView: View {
    let model: Model

    var body: some View {
        let player = model.player, reading: ReadAlong = model.readAlong, place = player.place
        TimelineView(.animation(minimumInterval: 1.0 / 10, paused: !player.isPlaying)) { _ in
            let word = reading.word(at: player.isPlaying ? player.placeNow : place)
            Group {
                if let word, let line = reading.text?.caption(atWord: word) {
                    Text("\(Text(line.said).foregroundStyle(.white.opacity(0.62)))\(Text(line.toSay))")
                        .font(.system(size: 21, weight: .semibold, design: .serif)).lineSpacing(5)
                } else if let waiting = waiting(reading, player.chapter) {
                    Text(waiting).font(.system(size: 17, design: .serif)).opacity(0.75)
                }
            }
            .lineLimit(4).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shadow(color: .black.opacity(0.75), radius: 1.5).shadow(color: .black.opacity(0.7), radius: 9)
            // On a small iPhone the words are over the bright part of the cover.
            .background {
                if word != nil {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.7), location: 0.25), .init(color: .black.opacity(0.7), location: 0.75), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom).padding(.vertical, -44).padding(.horizontal, -60)
                }
            }
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
        .onChange(of: player.chapter) { reading.chapterChanged(to: player.chapter) }
        .onAppear { reading.chapterChanged(to: player.chapter) }
    }

    /// Why there is no line, when words are still to come. Nothing where the voice is just not reading the book's text, as in its credits.
    private func waiting(_ reading: ReadAlong, _ chapter: Int) -> String? {
        if reading.failed.contains(chapter) { return "The words for this chapter could not be found." }
        if reading.done.contains(chapter) || reading.sentences(from: model.player.chapterStart, to: model.player.place) != nil && reading.working == nil { return nil }
        return reading.resting ?? reading.held ?? "Finding the words for this chapter"
    }
}
