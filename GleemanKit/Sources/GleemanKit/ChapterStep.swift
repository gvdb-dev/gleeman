import Foundation

/// Where one VoiceOver swipe up or down on the timeline goes: a twentieth of the chapter, and never less than fifteen seconds.
/// It stays inside the chapter, as a finger on the timeline does. Nil when there is nowhere left to go.
public func chapterStep(from place: Double, start: Double, end: Double, forward: Bool) -> Double? {
    let step = max(15, (end - start) / 20)
    let target = forward ? min(place + step, end - 1) : max(place - step, start)
    return forward ? (target > place ? target : nil) : (target < place ? target : nil)
}
