import ActivityKit
import Foundation
import GleemanKit
import UIKit

private extension Activity<PlayingAttributes> {
    /// The book the panel names.
    nonisolated var tellsOf: String { content.state.title ?? attributes.title }
}

/// Keeps one panel on the lock screen from the first play on. A pause changes what it says but never ends it: iOS lets an app
/// start a panel only while it is on the screen, so play pressed on the lock screen could not bring an ended one back.
@MainActor final class LiveActivity {
    /// How long the panel stays after a book is heard to its end.
    static let stay = 30.0 * 60

    private func content(marked: Bool = false) -> ActivityContent<PlayingAttributes.ContentState>? {
        guard let player = Model.shared?.player, player.book != nil else { return nil }
        return ActivityContent(state: PlayingAttributes.ContentState(isPlaying: player.isPlaying, chapter: player.chapterTitle, marked: marked, title: player.book?.title), staleDate: nil)
    }

    /// Updates the panel. Starts one only while the book is playing.
    func show(why: String, marked: Bool = false) async {
        guard Settings.lockScreenMark else { return await hide() }
        guard let model = Model.shared, let book = model.player.book, let content = content(marked: marked) else { return }
        for activity in Activity<PlayingAttributes>.activities where activity.tellsOf == book.title && activity.activityState == .active {
            return await activity.update(content)
        }
        guard model.player.isPlaying else { return }
        // The next book started with the phone locked: no new panel can be made, so the one there tells of it.
        if UIApplication.shared.applicationState == .background {
            for activity in Activity<PlayingAttributes>.activities where activity.activityState == .active { return await activity.update(content) }
        }
        do {
            let id = try Activity.request(attributes: PlayingAttributes(title: book.title), content: content).id
            // The old one goes only once there is a new one, or the lock screen would be left empty.
            for activity in Activity<PlayingAttributes>.activities where activity.id != id { await activity.end(nil, dismissalPolicy: .immediate) }
            await model.log.write("panel started", ["why": why])
        } catch {
            await model.log.write("panel refused", ["why": why, "error": "\(error)"])
        }
    }

    /// Another book is open, or none: a panel for the one before would tell of a book that is not there. One for the new book takes its
    /// place, though it is not playing yet, as none can be started once the phone is locked.
    func opened(_ book: Book?) async {
        let shown = Activity<PlayingAttributes>.activities, old = Set(shown.filter { $0.tellsOf != book?.title }.map(\.id))
        guard !old.isEmpty else { return }
        if let book, let content = content() {
            // Behind the lock screen no new one can be made: the one there takes the new book's name.
            guard UIApplication.shared.applicationState != .background else {
                for activity in Activity<PlayingAttributes>.activities where old.contains(activity.id) && activity.activityState == .active { await activity.update(content) }
                return
            }
            let waiting = shown.contains { old.contains($0.id) && $0.activityState == .active }, has = shown.contains { $0.tellsOf == book.title && $0.activityState == .active }
            if waiting, !has, Settings.lockScreenMark {
                guard (try? Activity.request(attributes: PlayingAttributes(title: book.title), content: content)) != nil else { return }
            }
        }
        for activity in Activity<PlayingAttributes>.activities where old.contains(activity.id) { await activity.end(nil, dismissalPolicy: .immediate) }
        await Model.shared?.log.write("panel of the book before ended")
    }

    /// The panel is switched off in Settings: it goes at once.
    func hide() async {
        let shown = Activity<PlayingAttributes>.activities
        guard !shown.isEmpty else { return }
        for activity in shown { await activity.end(nil, dismissalPolicy: .immediate) }
        await Model.shared?.log.write("panel switched off", [:])
    }

    /// The book was paused: the panel says so and waits for play. At the book's end there is nothing to wait for, and iOS removes it after a while.
    func paused() async {
        guard let player = Model.shared?.player, let book = player.book, let content = content() else { return }
        // With the next book about to start by itself, the panel is kept for it.
        let ended = book.isAtEnd(player.place) && Model.shared?.playingOn.goesOn(after: book) != true
        for activity in Activity<PlayingAttributes>.activities where activity.activityState == .active {
            // One of the book before, still there as no new one could be made: it stops, but says nothing of this book.
            guard activity.tellsOf == book.title else {
                var state = activity.content.state
                state.isPlaying = false
                await activity.update(ActivityContent(state: state, staleDate: nil))
                continue
            }
            if ended {
                await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(Self.stay)))
            } else {
                await activity.update(content)
            }
        }
    }
}
