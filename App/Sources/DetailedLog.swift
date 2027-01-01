import AVFoundation
import GleemanKit
import Network
import Synchronization
import UIKit

/// More lines in the log, for finding out why playback stutters or stops: what the player waits for, the headphones,
/// how hard the sound chain works, whether the app froze, the network and the phone's state. Switched on in Settings
/// (development builds only, where it starts on). Nothing leaves the phone unless the log is shared.
/// None of it is built into an App Store build: there only the empty stand-in at the end is.
#if DEBUG
@MainActor final class DetailedLog {
    static let shared = DetailedLog()
    /// Read off the main thread, by the sound thread and the freeze watch.
    nonisolated static let on = Atomic<Bool>(false)

    private var log: EventLog?
    private weak var player: AVPlayer?
    private var inBook: (Double) -> Double = { $0 }
    private var observers: [NSObjectProtocol] = []
    private var watching: NSKeyValueObservation?
    private var beat: Task<Void, Never>?
    private var freezes: Task<Void, Never>?
    private var path: NWPathMonitor?
    private var lastNetwork: [String: String]?
    private var last: (book: Double, clock: ContinuousClock.Instant)?

    /// Called once the player exists. Starts watching if the log was left on.
    /// `inBook` gives the place in the book for one of the player's, which differ when long pauses are shortened.
    func attach(player: AVPlayer, log: EventLog, inBook: @escaping (Double) -> Double) {
        self.inBook = inBook
        self.player = player
        self.log = log
        refresh()
    }

    func turn(_ on: Bool) {
        Settings.detailedLog = on
        write(on ? "detailed log on" : "detailed log off")
        refresh()
    }

    /// Starts or stops watching to match the setting.
    func refresh() {
        let wanted = Settings.detailedLog
        if wanted, beat == nil { start() } else if !wanted, beat != nil { stop() }
    }

    private func write(_ event: String, _ fields: [String: String] = [:]) {
        Task { [log] in await log?.write(event, fields) }
    }

    private func start() {
        guard let player, let log else { return }
        Self.on.store(true, ordering: .relaxed)
        write("route", Self.route())
        write("phone", Self.phone())
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ object: Any? = nil, _ action: @escaping @MainActor (Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { note in
                let note = UncheckedNote(note)
                MainActor.assumeIsolated { action(note.note) }
            })
        }
        on(AVAudioSession.routeChangeNotification) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init) ?? .unknown
            self?.write("route changed", Self.route().merging(["why": Self.words(reason)]) { $1 })
        }
        on(AVPlayerItem.playbackStalledNotification) { [weak self] note in
            guard let item = note.object as? AVPlayerItem, item === self?.player?.currentItem else { return }
            self?.write("stall", ["at": Self.time(item.currentTime().seconds)])
        }
        on(AVPlayerItem.newErrorLogEntryNotification) { [weak self] note in
            guard let item = note.object as? AVPlayerItem, item === self?.player?.currentItem, let entry = item.errorLog()?.events.last else { return }
            self?.write("player error", ["code": String(entry.errorStatusCode), "domain": entry.errorDomain, "said": entry.errorComment ?? ""])
        }
        on(AVPlayerItem.failedToPlayToEndTimeNotification) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
            self?.write("could not play on", ["code": String(error?.code ?? 0), "domain": error?.domain ?? ""])
        }
        on(ProcessInfo.thermalStateDidChangeNotification) { [weak self] _ in self?.write("phone", Self.phone()) }
        on(.NSProcessInfoPowerStateDidChange) { [weak self] _ in self?.write("phone", Self.phone()) }
        on(UIApplication.didReceiveMemoryWarningNotification) { [weak self] _ in self?.write("memory warning") }
        // The player reports this from its own queue.
        watching = player.observe(\.timeControlStatus) { @Sendable player, _ in
            guard player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
            let why = player.reasonForWaitingToPlay.map(Self.words) ?? "unknown"
            let at = Self.time(player.currentTime().seconds)
            Task { await log.write("waiting", ["why": why, "at": at]) }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let facts = Self.network(path)
            Task { @MainActor in DetailedLog.shared.networkChanged(facts) }
        }
        monitor.start(queue: DispatchQueue(label: "detailed log network"))
        path = monitor
        beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.heartbeat()
            }
        }
        freezes = Task.detached {
            // The main thread is asked to answer four times a second. A late answer means the app was too busy to.
            // An iPhone that puts the app to sleep makes it late too, so what it did meanwhile is written with it.
            var last = await MainActor.run { HeldUp.Answer.now() }
            while DetailedLog.on.load(ordering: .relaxed), !Task.isCancelled {
                let (held, answer) = await HeldUp.ask(since: last) { await MainActor.run { HeldUp.Answer.now() } }
                last = answer
                if held.seconds > 0.5 {
                    await log.write("froze", ["seconds": String(format: "%.2f", held.seconds), "worked": String(format: "%.2f", held.worked), "awake": String(format: "%.2f", held.awake), "why": held.kind])
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func stop() {
        Self.on.store(false, ordering: .relaxed)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        watching = nil
        beat?.cancel()
        beat = nil
        freezes?.cancel()
        freezes = nil
        path?.cancel()
        path = nil
        lastNetwork = nil
        last = nil
    }

    private func networkChanged(_ facts: [String: String]) {
        guard facts != lastNetwork else { return }
        lastNetwork = facts
        write("network", facts)
    }

    /// Every ten seconds while playing: how much of the book was heard against the clock. A stutter shows as less.
    private func heartbeat() {
        guard let player, player.timeControlStatus == .playing else { last = nil; return }
        let book = player.currentTime().seconds, now = ContinuousClock.now
        defer { last = (book, now) }
        guard let last, book.isFinite else { return }
        let clock = last.clock.duration(to: now)
        let seconds = Double(clock.components.seconds) + Double(clock.components.attoseconds) / 1e18
        let heard = book - last.book, expected = seconds * Double(player.rate)
        var fields = ["heard": String(format: "%.1f", heard), "expected": String(format: "%.1f", expected), "at": Self.time(inBook(book))]
        if let load = SoundTap.takeLoad() {
            fields["sound load"] = String(format: "%.0f%%", load.average * 100)
            fields["sound worst"] = String(format: "%.0f%%", load.worst * 100)
        }
        write("heard", fields)
    }

    // MARK: Words for the log

    private nonisolated static func time(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "?" }
        let whole = Int(seconds)
        return String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
    }

    /// Where the sound goes. A port name like "Guy's AirPods Pro" loses its owner's name.
    static func route() -> [String: String] {
        let session = AVAudioSession.sharedInstance()
        let output = session.currentRoute.outputs.first
        var name = output?.portName ?? ""
        if let owner = name.range(of: #"^.*?['\u{2019}]s "#, options: .regularExpression) { name.removeSubrange(owner) }
        return ["output": output.map { words($0.portType) } ?? "none", "device": name, "rate": String(Int(session.sampleRate)),
                "buffer ms": String(format: "%.1f", session.ioBufferDuration * 1000)]
    }

    private static func words(_ port: AVAudioSession.Port) -> String {
        switch port {
        case .bluetoothA2DP: "Bluetooth"
        case .bluetoothHFP: "Bluetooth, call quality"
        case .bluetoothLE: "Bluetooth LE"
        case .builtInSpeaker: "speaker"
        case .builtInReceiver: "earpiece"
        case .headphones: "wired headphones"
        case .carAudio: "car"
        case .airPlay: "AirPlay"
        case .usbAudio: "USB"
        default: port.rawValue
        }
    }

    private static func words(_ reason: AVAudioSession.RouteChangeReason) -> String {
        switch reason {
        case .newDeviceAvailable: "new device"
        case .oldDeviceUnavailable: "device gone"
        case .categoryChange: "category changed"
        case .override: "override"
        case .wakeFromSleep: "woke"
        case .noSuitableRouteForCategory: "no route"
        case .routeConfigurationChange: "configuration changed"
        default: "unknown"
        }
    }

    private nonisolated static func words(_ reason: AVPlayer.WaitingReason) -> String {
        switch reason {
        case .toMinimizeStalls: "buffer low"
        case .evaluatingBufferingRate: "measuring the buffer"
        case .noItemToPlay: "no item"
        case .interstitialEvent: "interstitial"
        case .waitingForCoordinatedPlayback: "coordinated playback"
        default: reason.rawValue
        }
    }

    private static func phone() -> [String: String] {
        let info = ProcessInfo.processInfo
        let heat = switch info.thermalState {
        case .nominal: "cool"
        case .fair: "warm"
        case .serious: "hot"
        case .critical: "too hot"
        @unknown default: "unknown"
        }
        return ["heat": heat, "low power": info.isLowPowerModeEnabled ? "on" : "off"]
    }

    private nonisolated static func network(_ path: NWPath) -> [String: String] {
        let kind = path.usesInterfaceType(.wifi) ? "Wi-Fi" : path.usesInterfaceType(.cellular) ? "mobile" : path.usesInterfaceType(.wiredEthernet) ? "wired" : path.status == .satisfied ? "other" : "none"
        let status = switch path.status {
        case .satisfied: "up"
        case .unsatisfied: "down"
        case .requiresConnection: "needs connecting"
        @unknown default: "unknown"
        }
        return ["via": kind, "status": status, "low data": path.isConstrained ? "yes" : "no"]
    }
}

/// Notifications cross from the main queue to the main actor here; they are read there and nowhere else.
private struct UncheckedNote: @unchecked Sendable {
    let note: Notification
    init(_ note: Notification) { self.note = note }
}
#else
/// The App Store build's stand-in: always off, and does nothing.
@MainActor final class DetailedLog {
    static let shared = DetailedLog()
    nonisolated static let on = Atomic<Bool>(false)
    func attach(player: AVPlayer, log: EventLog, inBook: @escaping (Double) -> Double) {}
    func turn(_ on: Bool) {}
}
#endif
