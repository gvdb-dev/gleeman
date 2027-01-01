import Foundation
import Synchronization
import Testing
@testable import GleemanKit

/// A thread of its own to be held up, as the screen's is in the app. Not a queue: that may go on on another thread.
private final class Worker: Sendable {
    private let jobs = Mutex<[@Sendable () -> Void]>([])
    init() {
        let thread = Thread { [weak self] in
            while true {
                guard let self else { return }
                if let job = jobs.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { job() } else { Thread.sleep(forTimeInterval: 0.002) }
            }
        }
        thread.start()
    }
    func hold(_ work: @escaping @Sendable () -> Void) { jobs.withLock { $0.append(work) } }
    func answer() async -> HeldUp.Answer { await withCheckedContinuation { go in hold { go.resume(returning: .now()) } } }
}

struct HeldUpTests {
    @Test func aBusyThreadIsSaidToHaveWorked() async {
        let worker = Worker(), before = await worker.answer()
        worker.hold {
            let begun = HeldUp.Answer.now().worked
            while HeldUp.Answer.now().worked - begun < 0.6 {}
        }
        // Not its kind: on a Mac with much else to do the thread itself has to wait.
        let held = await HeldUp.ask(since: before) { await worker.answer() }.held
        #expect(held.seconds >= 0.5 && held.worked >= 0.5)
    }

    @Test func aThreadThatWaitsForSomethingElseIsSaidToHaveWaited() async {
        let worker = Worker()
        let before = await worker.answer()
        worker.hold { Thread.sleep(forTimeInterval: 0.8) }
        let held = await HeldUp.ask(since: before) { await worker.answer() }.held
        #expect(held.seconds >= 0.7 && held.worked < 0.2)
        #expect(held.kind == "waiting")
    }

    @Test func anAppPutToSleepIsNotSaidToBeFrozen() {
        #expect(HeldUp(seconds: 457, worked: 0.01, awake: 0.1).kind == "asleep")
        #expect(HeldUp(seconds: 0.75, worked: 0.02, awake: 0.05).kind == "asleep")
        #expect(HeldUp(seconds: 0.75, worked: 0.02, awake: 0.7).kind == "waiting")
        #expect(HeldUp(seconds: 0.75, worked: 0.6, awake: 0.7).kind == "busy")
    }
}
