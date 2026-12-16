import ActivityKit
import Foundation

/// Keeps one panel on the lock screen while a book plays, and takes it down a while after a pause.
@MainActor final class LiveActivity {
    /// How long the panel stays after a pause.
    static let stay = 30.0 * 60

    private func content(marked: Bool = false) -> ActivityContent<PlayingAttributes.ContentState>? {
        guard let player = Model.shared?.player, player.book != nil else { return nil }
        return ActivityContent(state: PlayingAttributes.ContentState(isPlaying: player.isPlaying, chapter: player.chapterTitle, marked: marked), staleDate: nil)
    }

    /// Updates the panel. Starts one only while the book is playing.
    func show(why: String, marked: Bool = false) async {
        guard Settings.lockScreenMark else { return await hide() }
        guard let model = Model.shared, let book = model.player.book, let content = content(marked: marked) else { return }
        for activity in Activity<PlayingAttributes>.activities where activity.attributes.title == book.title && activity.activityState == .active {
            await activity.update(content)
            if model.player.isPlaying { return }
            // Still paused: keep counting down to when it goes.
            await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(Self.stay)))
            return
        }
        guard model.player.isPlaying else { return }
        do {
            let id = try Activity.request(attributes: PlayingAttributes(title: book.title), content: content).id
            // The old one goes only once there is a new one, or the lock screen would be left empty.
            for activity in Activity<PlayingAttributes>.activities where activity.id != id { await activity.end(nil, dismissalPolicy: .immediate) }
            await model.log.write("panel started", ["why": why])
        } catch {
            await model.log.write("panel refused", ["why": why, "error": "\(error)"])
        }
    }

    /// The panel is switched off in Settings: it goes at once.
    func hide() async {
        let shown = Activity<PlayingAttributes>.activities
        guard !shown.isEmpty else { return }
        for activity in shown { await activity.end(nil, dismissalPolicy: .immediate) }
        await Model.shared?.log.write("panel switched off", [:])
    }

    /// The book was paused: the panel says so, and iOS removes it after a while.
    func paused() async {
        guard let content = content() else { return }
        for activity in Activity<PlayingAttributes>.activities where activity.activityState == .active {
            await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(Self.stay)))
        }
    }
}
