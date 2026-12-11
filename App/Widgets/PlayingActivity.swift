import SwiftUI
import WidgetKit

@main struct Widgets: WidgetBundle {
    var body: some Widget { PlayingActivity() }
}

struct PlayingActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlayingAttributes.self) { context in
            VStack(alignment: .leading) {
                Text(context.attributes.title).font(.headline).lineLimit(1)
                Text(context.state.chapter).font(.subheadline).lineLimit(1)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(context.attributes.title).lineLimit(1) }
            } compactLeading: {
                Image(systemName: "book")
            } compactTrailing: {
                EmptyView()
            } minimal: {
                Image(systemName: "book")
            }
        }
    }
}
