import AVFoundation
import AudioToolbox
import UIKit

/// Tells the listener a mark was kept: always something felt, and a sound while the book plays.
@MainActor enum Confirmation {
    private static var sound: AVAudioPlayer?

    static func give(playing: Bool) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        guard playing, Settings.markSound else { return }
        sound = try? AVAudioPlayer(data: tick)
        sound?.play()
    }

    /// Two short rising notes, as a WAV file.
    private static let tick: Data = {
        let rate = 22050.0, count = Int(rate * 0.18)
        let samples = (0..<count).map { i -> Int16 in
            let t = Double(i) / rate, note = t < 0.09 ? t : t - 0.09
            return Int16(9000 * sin(2 * .pi * (t < 0.09 ? 880 : 1175) * t) * exp(-note * 30))
        }
        var wav = Data()
        func add(_ value: some FixedWidthInteger) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        wav += "RIFF".utf8; add(UInt32(36 + count * 2)); wav += "WAVEfmt ".utf8
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate) * 2); add(UInt16(2)); add(UInt16(16))
        wav += "data".utf8; add(UInt32(count * 2)); samples.forEach { add($0) }
        return wav
    }()
}
