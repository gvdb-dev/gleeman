import AppIntents
import SwiftUI
import WidgetKit

@main struct Widgets: WidgetBundle {
    var body: some Widget { PlayingActivity() }
}

/// The lock screen panel: the book, the chapter and a Mark button.
struct PlayingActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlayingAttributes.self) { context in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.title).font(.headline).lineLimit(1)
                    Text(context.state.chapter).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                MarkButton()
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(context.attributes.title).font(.headline).lineLimit(1) }
                DynamicIslandExpandedRegion(.bottom) { MarkButton() }
            } compactLeading: {
                Image(systemName: "book")
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
            } minimal: {
                Image(systemName: "book")
            }
        }
    }
}

private struct MarkButton: View {
    var body: some View {
        Button(intent: MarkIntent(fromLiveActivity: true)) {
            Label("Mark", systemImage: "bookmark.fill").fontWeight(.semibold).padding(.vertical, 6).padding(.horizontal, 4)
        }
        .tint(Color(red: 0.95, green: 0.76, blue: 0.19))
        .foregroundStyle(Color(red: 0.16, green: 0.13, blue: 0))
    }
}
