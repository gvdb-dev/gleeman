import AppIntents
import SwiftUI
import WidgetKit

@main struct Widgets: WidgetBundle {
    var body: some Widget { PlayingActivity() }
}

/// The lock screen row: the book and Mark, on one line. The chapter, play and skip are in the system's own player above it.
struct PlayingActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlayingAttributes.self) { context in
            HStack(spacing: 13) {
                words(context)
                Spacer(minLength: 0)
                MarkButton(marked: context.state.marked)
            }
            .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 10)
            .activityBackgroundTint(Color(red: 0.08, green: 0.1, blue: 0.1).opacity(0.75))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { EmptyView() }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 13) {
                        words(context)
                        Spacer(minLength: 0)
                        MarkButton(marked: context.state.marked)
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: "book.closed.fill")
            } compactTrailing: {
                Image(systemName: context.state.marked ? "checkmark" : context.state.isPlaying ? "waveform" : "pause.fill")
                    .foregroundStyle(Color(red: 0.949, green: 0.761, blue: 0.188))
            } minimal: {
                Image(systemName: "book.closed.fill")
            }
        }
    }

    private func words(_ context: ActivityViewContext<PlayingAttributes>) -> some View {
        (Text(context.attributes.title).font(.system(size: 17, weight: .semibold))
            + Text(context.state.isPlaying ? "" : " · Paused").font(.system(size: 17)).foregroundColor(.white.opacity(0.65)))
            .lineLimit(1)
            .foregroundStyle(.white)
    }
}

private struct MarkButton: View {
    let marked: Bool

    var body: some View {
        Button(intent: MarkIntent(fromLiveActivity: true)) {
            Label(marked ? "Marked" : "Mark", systemImage: marked ? "checkmark" : "bookmark.fill")
                .font(.system(size: 17, weight: .bold)).padding(.horizontal, 10).frame(height: 40)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(marked ? Color.white.opacity(0.2) : Color(red: 0.949, green: 0.761, blue: 0.188))
        .foregroundStyle(marked ? Color.white : Color(red: 0.165, green: 0.125, blue: 0))
    }
}
