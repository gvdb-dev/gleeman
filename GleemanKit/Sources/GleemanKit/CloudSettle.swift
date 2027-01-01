import Foundation

/// How a mark that changed in two places is settled. Whichever device does it, the outcome is the same, and nothing anybody wrote is lost.
public enum CloudSettle {
    public enum Clock: Sendable {
        case same
        /// The book here was joined or split since, so only the times here are right.
        case mine
    }

    /// What the mark should be in both places. `base` is how both last had it, `tried` what this device sent last without hearing back.
    public static func settle(base: CloudBase?, tried: CloudBase?, mine: CloudMark, theirs: CloudMark, clock: Clock = .same) -> CloudMark {
        let my = CloudBase(mine), their = CloudBase(theirs)
        // What was sent did arrive, only the answer was lost.
        let base = tried?.whole == their.whole ? tried : base
        if my.whole == their.whole || base?.whole == their.whole { return mine }
        if base?.whole == my.whole { return clock == .same ? theirs : settled(base, mine, theirs, my, their, clock) }
        return settled(base, mine, theirs, my, their, clock)
    }

    private static func settled(_ base: CloudBase?, _ mine: CloudMark, _ theirs: CloudMark, _ my: CloudBase, _ their: CloudBase, _ clock: Clock) -> CloudMark {
        switch (mine.emptied, theirs.emptied) {
        case (let one?, let two?): return one != two ? (one < two ? mine : theirs) : my.whole < their.whole ? mine : theirs
        case (_?, nil): return changed(theirs, after: mine.binned) ? theirs : mine
        case (nil, _?): return changed(mine, after: theirs.binned) ? mine : theirs
        case (nil, nil): break
        }
        // From here on the order of the two is by what they are, not by whose they are.
        let mineIsLater = mine.changed != theirs.changed ? mine.changed > theirs.changed : my.whole > their.whole
        let movedHere = base?.passage != my.passage, movedThere = base?.passage != their.passage

        let takesMine: Bool = if clock == .mine { true }
            else if my.passage == their.passage { mineIsLater }
            else if movedHere != movedThere { movedHere }
            else if rank(mine) != rank(theirs) { rank(mine) > rank(theirs) }
            else { mineIsLater }
        var out = takesMine ? mine : theirs
        var left: String?
        if clock == .mine {
            // The stretch set there is in another clock, but words edited there are words.
            if movedThere, theirs.textFrom == .edited, theirs.text != mine.text {
                if mine.textFrom == .edited { left = mineIsLater ? theirs.text : mine.text }
                if mine.textFrom != .edited || !mineIsLater { (out.text, out.textFrom) = (theirs.text, .edited) }
            }
        } else if movedHere, movedThere, mine.textFrom == .edited, theirs.textFrom == .edited, mine.text != theirs.text {
            left = takesMine ? theirs.text : mine.text
        }

        out.note = note(base, mine, theirs, my, their, mineIsLater)
        if let left, !left.isEmpty, !out.note.contains(left) { out.note = out.note.isEmpty ? left : out.note + "\n\n" + left }

        out.binned = switch (mine.binned, theirs.binned) {
        case (let one?, let two?): max(one, two)
        case (let one?, nil): changed(theirs, after: one) ? nil : one
        case (nil, let two?): changed(mine, after: two) ? nil : two
        case (nil, nil): nil
        }
        out.reviewed = mine.reviewed || theirs.reviewed
        out.made = min(mine.made, theirs.made)
        out.changed = max(mine.changed, theirs.changed)
        if clock == .same, mine.home != theirs.home || mine.homeLength != theirs.homeLength {
            let fromMine = base?.home == theirs.home ? true : base?.home == mine.home ? false : (mine.home, mine.homeLength) < (theirs.home, theirs.homeLength)
            (out.home, out.homeLength) = fromMine ? (mine.home, mine.homeLength) : (theirs.home, theirs.homeLength)
        }
        return out
    }

    private static func note(_ base: CloudBase?, _ mine: CloudMark, _ theirs: CloudMark, _ my: CloudBase, _ their: CloudBase, _ mineIsLater: Bool) -> String {
        if mine.note == theirs.note { return mine.note }
        let movedHere = base?.note != my.note, movedThere = base?.note != their.note
        if movedHere != movedThere { return movedHere ? mine.note : theirs.note }
        if theirs.note.isEmpty || mine.note.contains(theirs.note) { return mine.note }
        if mine.note.isEmpty || theirs.note.contains(mine.note) { return theirs.note }
        let mineFirst = mine.changed != theirs.changed ? !mineIsLater : mine.note < theirs.note
        return mineFirst ? mine.note + "\n\n" + theirs.note : theirs.note + "\n\n" + mine.note
    }

    /// Changed by the listener after it was binned. The app wrote both dates at one moment until 1.2.2, a few milliseconds apart.
    private static func changed(_ mark: CloudMark, after binned: Date?) -> Bool { mark.changed > (binned ?? .distantFuture).addingTimeInterval(1) }

    /// What the listener did to the words or the stretch comes before the book's own words, and those before words that were heard.
    private static func rank(_ mark: CloudMark) -> Int {
        switch mark.textFrom {
        case .edited: 4
        case _ where mark.trimmed: 3
        case .book: 2
        case .phone: 1
        default: 0
        }
    }
}

/// A note being written on the screen, over the one that is kept. When that came from another device meanwhile neither is lost.
/// `shown` is the note as it was before the listener began.
public func noteKept(typed: String, over kept: String, shown: String) -> String {
    if kept == shown || kept.isEmpty || typed.contains(kept) { return typed }
    // Cleared, or nothing new in it.
    if typed.isEmpty || kept.contains(typed) { return kept }
    return kept + "\n\n" + typed
}
