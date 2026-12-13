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
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        guard let tap = makeTap(log: log) else {
            await log.write("sound failed", ["why": "no tap"])
            return
        }
        let input = AVMutableAudioMixInputParameters(track: track)
        input.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        item.audioMix = mix
    }

    private nonisolated static func makeTap(log: EventLog) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(Tap(log: log)).toOpaque(),
            init: tapStarted, finalize: tapEnded, prepare: tapPrepared, unprepare: nil, process: tapProcessed)
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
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
    kept(tap).process(UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee, wanted: SoundTap.now)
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

    init(log: EventLog) { self.log = log }

    func prepare(largest: CMItemCount, format: AudioStreamBasicDescription) {
        let float = format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        woven = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : Int(format.mChannelsPerFrame)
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
        leveller!.begin(count)
        for buffer in buffers { if let data = buffer.mData { leveller!.look(UnsafePointer(data.assumingMemoryBound(to: Float.self))) } }
        leveller!.settle()
        for buffer in buffers { if let data = buffer.mData { leveller!.apply(data.assumingMemoryBound(to: Float.self)) } }
    }
}
