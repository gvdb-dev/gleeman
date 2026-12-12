import AVFoundation
import GleemanKit
import MediaToolbox
import Synchronization

/// "Even out the volume": puts the leveller between a book's file and the speaker while the switch is on.
/// With the switch off nothing is attached, and the book plays exactly as it did before this existed.
enum EvenVolume {
    /// Read by the sound thread, which must never wait for the main one.
    private static let on = Atomic<Bool>(false)

    /// Called with each book's item before it plays.
    @MainActor static func prepare(_ item: AVPlayerItem, log: EventLog) async {
        on.store(Settings.evenVolume, ordering: .relaxed)
        if Settings.evenVolume { await attach(to: item, log: log) }
    }

    /// The switch was changed, perhaps while a book plays.
    @MainActor static func changed(_ item: AVPlayerItem?, log: EventLog) {
        let wanted = Settings.evenVolume
        on.store(wanted, ordering: .relaxed)
        Task {
            await log.write("even volume", ["on": wanted ? "yes" : "no"])
            guard let item else { return }
            if wanted {
                if item.audioMix == nil { await attach(to: item, log: log) }
            } else {
                // The leveller lets go over a second. After that it is taken out of the way altogether.
                try? await Task.sleep(for: .seconds(2))
                if !Settings.evenVolume { item.audioMix = nil }
            }
        }
    }

    @MainActor private static func attach(to item: AVPlayerItem, log: EventLog) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        guard let tap = makeTap(log: log) else {
            await log.write("even volume failed", ["why": "no tap"])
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

    fileprivate static var isOn: Bool { on.load(ordering: .relaxed) }
}

// The player calls these with each block of sound, from a thread of its own.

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
    kept(tap).process(UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee, on: EvenVolume.isOn)
}

/// What one book's tap keeps. Only the sound thread touches the leveller.
private final class Tap: @unchecked Sendable {
    private let log: EventLog
    private var leveller: Leveller?
    /// How many samples make a frame in each buffer: more than one when the channels come woven together.
    private var woven = 1

    init(log: EventLog) { self.log = log }

    func prepare(largest: CMItemCount, format: AudioStreamBasicDescription) {
        let float = format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        woven = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : Int(format.mChannelsPerFrame)
        if float {
            // Woven channels are followed as one stream running that many times faster, which comes to the same.
            var made = Leveller(sampleRate: format.mSampleRate * Double(woven), largestBlock: largest * woven)
            made.on = true
            leveller = made
        }
        let facts = ["works": float ? "yes" : "no", "rate": String(Int(format.mSampleRate)), "channels": String(format.mChannelsPerFrame)]
        Task { [log] in await log.write("even volume ready", facts) }
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: CMItemCount, on: Bool) {
        guard leveller != nil, frames > 0 else { return }
        if leveller!.on != on { leveller!.on = on }
        leveller!.begin(frames * woven)
        for buffer in buffers {
            guard let data = buffer.mData else { return }
            leveller!.look(UnsafePointer(data.assumingMemoryBound(to: Float.self)))
        }
        leveller!.settle()
        for buffer in buffers {
            guard let data = buffer.mData else { return }
            leveller!.apply(data.assumingMemoryBound(to: Float.self))
        }
    }
}
