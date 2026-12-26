import BackgroundTasks
import GleemanKit
import SwiftUI

/// Makes the words of the books in progress while the phone charges: in a background task the system gives to a phone on its
/// charger, and while the app is open on one. The open book comes first, when it is not playing: its own making is handed it, and
/// waited for. Then the others, most recently played first. It stops at once when the task expires, the charger is unplugged,
/// a book plays, or the listener opens a book, because that book's own words come first.
@MainActor final class WordsOnCharger {
    static let shared = WordsOnCharger()
    static let identifier = "app.gvdb.Gleeman.words"

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Goes up each time the listener opens a book, so a run that began before knows to give way.
    @ObservationIgnored private var opens = 0
    /// The listener asked for the open book's words while this run was on another book.
    @ObservationIgnored private var yieldAsked = false

    /// Registers the background task, and gives way when the listener opens a book. The book the app opens for itself at launch,
    /// the last one played, is not the listener's doing: a run on the charger goes on through it, and takes it as the open book.
    func install(into extensions: AppExtensions) {
        // Early, so the state is known by the time it is asked.
        UIDevice.current.isBatteryMonitoringEnabled = true
        extensions.onOpen.append { model, book in
            guard let book else { return }
            if model.launchOpen == book.id {
                model.launchOpen = nil
                return
            }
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
        do { try BGTaskScheduler.shared.submit(request) } catch {
            Task { await Model.shared?.log.write("words on charger", ["not asked for": "\(error)"]) }
        }
    }

    /// While the app is open on a charger, with nothing playing: makes the words of the open book, then of the books in progress.
    func runWhileOpen(_ model: Model) {
        UIDevice.current.isBatteryMonitoringEnabled = true
        guard task == nil else { return }
        if Self.power == .unknown {
            Task { await model.log.write("words on charger", ["stopped": "power not known yet"]) }
            return
        }
        guard ChargerGate.mayStart(power: Self.power, playing: model.player.isPlaying) else { return }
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
            guard ChargerGate.mayStart(power: Self.power, playing: model.player.isPlaying) else {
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
        // Not said on which thread this is called, and stopping can be done from any.
        background.expirationHandler = { work.cancel() }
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
        ChargerGate.stopReason(power: Self.power, playing: model.player.isPlaying, openedSince: opens != began)
    }

    private func work(_ model: Model, why: String) async {
        // At launch the app opens the last book played for itself: the run begins after that, so it can take that book.
        for _ in 0..<40 where !model.launched || model.launchOpen != nil { try? await Task.sleep(for: .milliseconds(250)) }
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
        // At launch the phone is asked whether it can turn speech into words: the run waits for the answer, a minute at most.
        for _ in 0..<120 where !model.transcriberKnown && !stop() && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
        guard model.readAlong.canListen else { return }
        let words = WordsFromAudio.shared
        // The open book first, while it is not playing.
        yieldAsked = false
        if let open = model.player.book, ChargerQueue.books(model.books).contains(open.id) {
            await take(open, model, why: why, stop: stop, began: began)
        }
        yieldAsked = false
        var pending: Task<Void, Never>?
        for id in ChargerQueue.books(model.books) {
            if stop() || Task.isCancelled { break }
            guard var book = await model.library.book(id), id != model.player.book?.id else { continue }
            book = await model.withChapters(book)
            if stop() || Task.isCancelled { break }
            if let kept = await words.load(model, book.id), kept.paused { continue }
            await words.start(model, book, charging: true)
            while true {
                // The listener asking for the open book's words ends this book's turn at the piece in hand.
                let (seconds, ended) = await words.makeAway(model, book, stop: { [self] in stop() || yieldAsked })
                // Not waited for here, so the next book is not held up: it is made once at most, however often it is asked.
                // The making of this book has ended, so any new words at all are put in its story.
                pending = StoryService.shared.ask(model, book, .ended)
                let reason = stopping(model, began) ?? (Task.isCancelled ? "task ended" : yieldAsked ? "gave way to the open book" : ended)
                await model.log.write("words on charger", ["book": id.uuidString, "seconds": String(Int(seconds)), "started": why, "stopped": reason])
                guard yieldAsked, !stop(), !Task.isCancelled else { break }
                // The open book's own making goes first, then this book carries on.
                yieldAsked = false
                if let open = model.player.book { await take(open, model, why: why, stop: stop, began: began) }
                yieldAsked = false
                if stop() || Task.isCancelled { break }
            }
        }
        // A run that ends of itself is over when the last story asked for is made, so the system does not stop it part way.
        // One that was stopped (a book opened or played, the charger out, the time up) gives way at once.
        guard !stop(), !Task.isCancelled else { return }
        await pending?.value
        await StoryService.shared.settled()
    }

    /// The open book's own making is handed it, beginning at once, and waited for, so two never listen at once.
    private func take(_ open: Book, _ model: Model, why: String, stop: @escaping @MainActor () -> Bool, began: Int) async {
        let words = WordsFromAudio.shared
        guard !stop(), !Task.isCancelled, await words.load(model, open.id)?.paused != true else { return }
        let before = await words.measure(model, open)
        await words.start(model, open, charging: true, byCharger: true)
        while words.making(model, open.id), !stop(), !Task.isCancelled {
            // Begun again meanwhile to wait for the charger, as when the book's opening is told of late: handed back at once.
            if words.phase == .waiting { words.handOver(model, open.id) }
            try? await Task.sleep(for: .seconds(1))
        }
        let after = await words.measure(model, open)
        let reason = stopping(model, began) ?? (Task.isCancelled ? "task ended" : "done or waiting")
        await model.log.write("words on charger", ["book": open.id.uuidString, "open": "true", "seconds": String(Int(max(0, after - before))), "started": why, "stopped": reason])
    }

    /// The listener asked for the open book's words (Make the words, Make the rest now, Carry on) while a run is going:
    /// it finishes the piece in hand for the book it is on, gives way to the open book, and then carries on.
    func listenerAsked() {
        if task != nil { yieldAsked = true }
    }
}
