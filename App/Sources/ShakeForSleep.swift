import CoreMotion
import GleemanKit
import Observation
import UIKit

/// Shake for more sleep: while the sleep timer's sound fades, and for a while after it stopped the book, a shake starts the timer again.
/// The phone's movement is read only then, on the phone, and nothing of it is kept.
@MainActor @Observable final class ShakeForSleep {
    /// The timer stopped the book a moment ago and a shake still counts, so the cover says so.
    private(set) var offered = false
    /// How long a shake counts after the book stopped. iOS may let a locked phone's app run for less.
    static let after = 120.0

    @ObservationIgnored var onShake: () -> Void = {}
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var finder = ShakeFinder()
    @ObservationIgnored private var ending: Task<Void, Never>?
    @ObservationIgnored private var time = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private let log: EventLog

    init(log: EventLog) { self.log = log }

    /// The sound has begun to fade.
    func fading() {
        guard Settings.shakeForSleep, !motion.isAccelerometerActive else { return }
        listen()
    }

    /// The timer has just stopped the book.
    func stoppedTheBook() {
        guard Settings.shakeForSleep else { return }
        listen()
        offered = true
        // With the sound gone iOS puts the app to sleep, so a little more time is asked for.
        time = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.stop(why: "iOS ended it") }
        }
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.after))
            if !Task.isCancelled { self?.stop(why: "time is up") }
        }
    }

    func stop(why: String? = nil) {
        ending?.cancel()
        ending = nil
        if motion.isAccelerometerActive { motion.stopAccelerometerUpdates() }
        if offered { offered = false }
        if let why { Task { [log] in await log.write("shake no longer counts", ["why": why]) } }
        guard time != .invalid else { return }
        let done = time
        time = .invalid
        // After the line above is written.
        Task { UIApplication.shared.endBackgroundTask(done) }
    }

    private func listen() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        finder = ShakeFinder()
        motion.accelerometerUpdateInterval = 1.0 / 50
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let (x, y, z, at) = (data.acceleration.x, data.acceleration.y, data.acceleration.z, data.timestamp)
            MainActor.assumeIsolated {
                guard let self, self.finder.felt(x: x, y: y, z: z, at: at) else { return }
                self.shaken()
            }
        }
    }

    private func shaken() {
        Task { [log, offered] in await log.write("shake", ["book": offered ? "stopped" : "fading"]) }
        // The timer starting again, or the book, ends the listening.
        onShake()
    }

    #if DEBUG && targetEnvironment(simulator)
    /// The simulator feels nothing.
    func pretend() { shaken() }
    #endif
}
