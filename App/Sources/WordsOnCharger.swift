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
        // Early, so the state is known by the time it is asked.
        UIDevice.current.isBatteryMonitoringEnabled = true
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
        guard task == nil else { return }
        if Self.power == .unknown {
            Task { await model.log.write("words on charger", ["stopped": "power not known yet"]) }
            return
        }
        guard ChargerGate.mayStart(power: Self.power, playing: model.player.isPlaying, openBookMaking: WordsFromAudio.shared.isMaking) else { return }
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
            // The state may take a moment to be known.
            for _ in 0..<5 where Self.power == .unknown { try? await Task.sleep(for: .seconds(1)) }
            guard ChargerGate.mayStart(power: Self.power, playing: model.player.isPlaying, openBookMaking: WordsFromAudio.shared.isMaking) else {
                await model.log.write("words on charger", ["started": "background task", "stopped": Self.power == .unknown ? "power not known yet" : "not able to start"])
                self.task = nil
                self.failed = true
                return
            }
            self.failed = false
            await self.work(model, why: "background task")
            self.task = nil
        }
        task = work
        background.expirationHandler = {
            MainActor.assumeIsolated { work.cancel() }
        }
        Task {
            await work.value
            background.setTaskCompleted(success: !work.isCancelled && !failed)
        }
    }

    @ObservationIgnored private var failed = false

    private static var power: ChargerPower {
        switch UIDevice.current.batteryState {
        case .charging: .charging
        case .full: .full
        case .unplugged: .unplugged
        default: .unknown
        }
    }

    /// Waits for a run in hand to finish, which is at once when there is none.
    func settled() async { await task?.value }

    private func stopping(_ model: Model, _ began: Int) -> String? {
        if opens != began { return "book opened" }
        return ChargerGate.stopReason(power: Self.power, playing: model.player.isPlaying, openBookMaking: WordsFromAudio.shared.isMaking)
    }

    private func work(_ model: Model, why: String) async {
        let began = opens
        let stop: @MainActor () -> Bool = { [self] in stopping(model, began) != nil }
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
        var pending: Task<Void, Never>?
        for id in ChargerQueue.books(model.books) {
            if stop() || Task.isCancelled { break }
            guard let book = await model.library.book(id), id != model.player.book?.id else { continue }
            let words = WordsFromAudio.shared
            if let kept = words.kept(model, book), kept.paused { continue }
            await words.start(model, book, charging: true)
            let (seconds, ended) = await words.makeAway(model, book, stop: stop)
            // Not waited for here, so the next book is not held up: it is made once at most, however often it is asked.
            pending = Task { await StoryService.shared.rebuild(model, book) }
            let reason = stopping(model, began) ?? (Task.isCancelled ? "task ended" : ended)
            await model.log.write("words on charger", ["book": id.uuidString, "seconds": String(Int(seconds)), "started": why, "stopped": reason])
        }
        // A run that ends of itself is over when the last story asked for is made, so the system does not stop it part way.
        // One that was stopped (a book opened, the charger out, the time up) gives way at once.
        guard !stop(), !Task.isCancelled else { return }
        await pending?.value
        await StoryService.shared.settled()
    }
}
