import AVFoundation
import GleemanKit
import MediaToolbox
import Synchronization

/// Puts the sound chain between a book's file and the speaker: the preset's sliders, the lift for a car,
/// "Even out the volume" and "Louder". When the book plays as recorded with both switches off, nothing is attached and
/// the book plays exactly as it would without any of this.
enum SoundTap {
    /// What is wanted now, read by the sound thread, which must never wait for the main one.
    private static let wanted = Atomic<UInt64>(0)

    fileprivate static var now: UInt64 { wanted.load(ordering: .relaxed) }

    /// For the detailed log: time spent on the chain and the time it was allowed, in nanoseconds, and the worst
    /// block in thousandths of its allowance. Only counted while the detailed log is on.
    fileprivate static let spent = Atomic<UInt64>(0)
    fileprivate static let allowed = Atomic<UInt64>(0)
    fileprivate static let worst = Atomic<UInt64>(0)

    /// How hard the chain worked since last asked, as parts of the time it had: on average and in its worst block.
    static func takeLoad() -> (average: Double, worst: Double)? {
        let allowed = allowed.exchange(0, ordering: .relaxed), spent = spent.exchange(0, ordering: .relaxed), worst = worst.exchange(0, ordering: .relaxed)
        guard allowed > 0 else { return nil }
        return (Double(spent) / Double(allowed), Double(worst) / 1000)
    }

    /// Called with each book's item before it plays.
    @MainActor static func prepare(_ item: AVPlayerItem, state: SoundState, log: EventLog) async {
        wanted.store(state.packed, ordering: .relaxed)
        if !state.isIdle { await attach(to: item, log: log) }
    }

    /// The sound was changed, perhaps while a book plays.
    @MainActor static func changed(_ item: AVPlayerItem?, state: SoundState, log: EventLog) {
        wanted.store(state.packed, ordering: .relaxed)
        Task {
            guard let item else { return }
            if !state.isIdle {
                if item.audioMix == nil { await attach(to: item, log: log) }
            } else {
                // The chain lets go over a second. After that it is taken out of the way altogether.
                try? await Task.sleep(for: .seconds(2))
                if SoundState(packed: now).isIdle { item.audioMix = nil }
            }
        }
    }

    @MainActor private static func attach(to item: AVPlayerItem, log: EventLog) async {
        // An MP3 with its long pauses shortened is on two tracks, which play in turn.
        guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { return }
        var inputs: [AVMutableAudioMixInputParameters] = []
        let together = tracks.count > 1 ? Together() : nil
        for track in item.asset is AVComposition ? tracks : Array(tracks.prefix(1)) {
            guard let tap = makeTap(log: log, together: together) else {
                await log.write("sound failed", ["why": "no tap"])
                return
            }
            let input = AVMutableAudioMixInputParameters(track: track)
            input.audioTapProcessor = tap
            inputs.append(input)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = inputs
        item.audioMix = mix
    }

    /// A tap of its own for another item, such as Previously's, or nil when the book plays as recorded. It shares only the
    /// wanted settings with the book's tap. It works before the item's own volume (pre-effects), so a fade made with
    /// volume ramps is not lifted back up by "Even out the volume".
    @MainActor static func tap(log: EventLog) -> MTAudioProcessingTap? {
        SoundState(packed: now).isIdle ? nil : makeTap(log: log, flags: kMTAudioProcessingTapCreationFlag_PreEffects)
    }

    private nonisolated static func makeTap(log: EventLog, together: Together? = nil, flags: MTAudioProcessingTapCreationFlags = kMTAudioProcessingTapCreationFlag_PostEffects) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(Tap(log: log, together: together)).toOpaque(),
            init: tapStarted, finalize: tapEnded, prepare: tapPrepared, unprepare: nil, process: tapProcessed)
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, flags, &tap)
        return status == noErr ? tap : nil
    }
}

// The player calls these with each block of sound, from a thread of its own. They are plain functions because
// closures here crash the Swift 6.3 compiler.

private func kept(_ tap: MTAudioProcessingTap) -> Tap {
    Unmanaged<Tap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
}

private func tapStarted(_ tap: MTAudioProcessingTap, _ info: UnsafeMutableRawPointer?, _ storage: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
    storage.pointee = info
}

private func tapEnded(_ tap: MTAudioProcessingTap) {
    Unmanaged<Tap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private func tapPrepared(_ tap: MTAudioProcessingTap, _ largest: CMItemCount, _ format: UnsafePointer<AudioStreamBasicDescription>) {
    kept(tap).prepare(largest: largest, format: format.pointee)
}

private func tapProcessed(
    _ tap: MTAudioProcessingTap, _ frames: CMItemCount, _ flags: MTAudioProcessingTapFlags, _ buffers: UnsafeMutablePointer<AudioBufferList>,
    _ framesOut: UnsafeMutablePointer<CMItemCount>, _ flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
) {
    guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
    let tapped = kept(tap)
    guard DetailedLog.on.load(ordering: .relaxed), tapped.rate > 0 else {
        tapped.process(UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee, wanted: SoundTap.now)
        return
    }
    let began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    tapped.process(UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee, wanted: SoundTap.now)
    let spent = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began
    let allowed = UInt64(Double(framesOut.pointee) / tapped.rate * 1e9)
    guard allowed > 0 else { return }
    SoundTap.spent.add(spent, ordering: .relaxed)
    SoundTap.allowed.add(allowed, ordering: .relaxed)
    let share = spent * 1000 / allowed
    if share > SoundTap.worst.load(ordering: .relaxed) { SoundTap.worst.store(share, ordering: .relaxed) }
}

/// What the taps of two tracks that play in turn have learned of how loud the reading is, so that the volume goes on evenly from one to the other.
private final class Together: Sendable {
    let learned = Mutex(Leveller.Learned())
}

/// What one book's tap keeps. Only the sound thread touches the chain.
private final class Tap: @unchecked Sendable {
    private let log: EventLog
    private var equaliser: Equaliser?
    private var lift: Lift?
    private var leveller: Leveller?
    /// How many samples make a frame in each buffer: more than one when the channels come woven together.
    private var woven = 1
    private var set: UInt64?
    /// Frames a second, once known. Read by the detailed log's measuring.
    private(set) var rate = 0.0

    private let together: Together?

    init(log: EventLog, together: Together?) { (self.log, self.together) = (log, together) }

    func prepare(largest: CMItemCount, format: AudioStreamBasicDescription) {
        let float = format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        woven = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : Int(format.mChannelsPerFrame)
        rate = format.mSampleRate
        if float {
            // Woven channels are followed as one stream running that many times faster, which comes to the same
            // for loudness. The sliders need the channels apart, so woven sound with more than one goes without.
            let rate = format.mSampleRate * Double(woven)
            leveller = Leveller(sampleRate: rate, largestBlock: largest * woven)
            lift = Lift(sampleRate: rate, largestBlock: largest * woven)
            if woven == 1 { equaliser = Equaliser(sampleRate: format.mSampleRate, channels: Int(format.mChannelsPerFrame)) }
            set = nil
        }
        let facts = ["works": float ? "yes" : "no", "sliders": equaliser != nil ? "yes" : "no", "rate": String(Int(format.mSampleRate)), "channels": String(format.mChannelsPerFrame)]
        Task { [log] in await log.write("sound ready", facts) }
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: CMItemCount, wanted: UInt64) {
        guard leveller != nil, lift != nil, frames > 0 else { return }
        if set != wanted {
            set = wanted
            var shaped = SoundState.lifts(wanted)
            for band in soundBands.indices {
                let gain = SoundState.gain(band, in: wanted)
                equaliser?.aim(band, gain)
                if gain != 0 { shaped = true }
            }
            lift!.on = SoundState.lifts(wanted)
            leveller!.on = SoundState.evens(wanted)
            leveller!.louder = SoundState.louder(wanted)
            leveller!.guards = shaped
        }
        let count = frames * woven
        if equaliser != nil {
            equaliser!.begin(count)
            for (channel, buffer) in buffers.enumerated() {
                guard let data = buffer.mData else { return }
                equaliser!.run(data.assumingMemoryBound(to: Float.self), channel: channel)
            }
        }
        if lift!.on || lift!.gain != 0 {
            lift!.begin(count)
            for buffer in buffers { if let data = buffer.mData { lift!.look(UnsafePointer(data.assumingMemoryBound(to: Float.self))) } }
            lift!.settle()
            for buffer in buffers { if let data = buffer.mData { lift!.apply(data.assumingMemoryBound(to: Float.self)) } }
        }
        let before = leveller!.learned
        leveller!.begin(count)
        for buffer in buffers { if let data = buffer.mData { leveller!.look(UnsafePointer(data.assumingMemoryBound(to: Float.self))) } }
        leveller!.settle()
        for buffer in buffers { if let data = buffer.mData { leveller!.apply(data.assumingMemoryBound(to: Float.self)) } }
        guard let together else { return }
        // The one that is reading tells, the silent one takes over. Neither ever waits.
        let after = leveller!.learned
        if after.heard > before.heard {
            _ = together.learned.withLockIfAvailable { $0 = after }
        } else if let known = together.learned.withLockIfAvailable({ $0 }), known.heard > 0 {
            leveller!.learned = known
        }
    }
}
