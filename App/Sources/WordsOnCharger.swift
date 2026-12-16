import BackgroundTasks
import GleemanKit
import SwiftUI

/// Makes the words of the books in progress while the phone charges, most recently played first: in a background task the system
/// gives to a phone on its charger, and while the app is open on one. It stops at once when the task expires, the charger is
/// unplugged, or a book is opened to play, because the open book's own words come first.
@MainActor final class WordsOnCharger {
    static let shared = WordsOnCharger()
    static let identifier = "app.gvdb.Gleeman.words"

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Goes up each time a book is opened, so a run that began before knows to give way.
    @ObservationIgnored private var opens = 0

    /// Registers the background task, and gives way when a book is opened.
    func install(into extensions: AppExtensions) {
        extensions.onOpen.append { _, book in
            guard book != nil else { return }
            WordsOnCharger.shared.opens += 1
            WordsOnCharger.shared.task?.cancel()
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                guard let task = task as? BGProcessingTask else { return }
                WordsOnCharger.shared.run(task)
            }
        }
    }

    /// Asks the system for time on the charger. Called when the app goes to the background.
    func schedule() {
        let request = BGProcessingTaskRequest(identifier: Self.identifier)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = false
        try? BGTaskScheduler.shared.submit(request)
    }

    /// While the app is open on a charger, with nothing playing: makes the words of the books in progress.
    /// The book being played already has its own making, so nothing starts beside it.
    func runWhileOpen(_ model: Model) {
        UIDevice.current.isBatteryMonitoringEnabled = true
        guard task == nil, Self.charging, !model.player.isPlaying, WordsFromAudio.shared.working == nil else { return }
        task = Task {
            await work(model, why: "app open")
            task = nil
        }
    }

    private func run(_ background: BGProcessingTask) {
        UIDevice.current.isBatteryMonitoringEnabled = true
        schedule()
        guard task == nil, let model = Model.shared else {
            background.setTaskCompleted(success: false)
            return
        }
        let work = Task {
            await self.work(model, why: "background task")
            self.task = nil
        }
        task = work
        background.expirationHandler = {
            MainActor.assumeIsolated { work.cancel() }
        }
        Task {
            await work.value
            background.setTaskCompleted(success: !work.isCancelled)
        }
    }

    private static var charging: Bool {
        let state = UIDevice.current.batteryState
        return state == .charging || state == .full
    }

    private func work(_ model: Model, why: String) async {
        let began = opens
        let stop: @MainActor () -> Bool = { [self] in !Self.charging || model.player.isPlaying || opens != began }
        let worker = Task { await self.go(model, why: why, stop: stop, began: began) }
        // A watcher, because hearing a piece takes minutes and the making only looks between pieces.
        let watcher = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if stop() { worker.cancel(); return }
            }
        }
        await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        watcher.cancel()
    }

    private func go(_ model: Model, why: String, stop: @escaping @MainActor () -> Bool, began: Int) async {
        guard model.readAlong.canListen else { return }
        for id in ChargerQueue.books(model.books) {
            if stop() || Task.isCancelled { break }
            guard let book = await model.library.book(id), id != model.player.book?.id else { continue }
            let words = WordsFromAudio.shared
            if let kept = words.kept(model, book), kept.paused { continue }
            await words.start(model, book, charging: true)
            let (seconds, ended) = await words.makeAway(model, book, stop: stop)
            let reason = !Self.charging ? "power removed" : opens != began || model.player.isPlaying ? "book opened" : Task.isCancelled ? "task ended" : ended
            await model.log.write("words on charger", ["book": id.uuidString, "seconds": String(Int(seconds)), "started": why, "stopped": reason])
        }
    }
}
