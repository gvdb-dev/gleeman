import Foundation

/// What is said of being in step through iCloud. AudioBar says the same.
public enum CloudWords {
    #if os(macOS)
    static let settings = "System Settings"
    #else
    static let settings = "the Settings app"
    #endif

    /// `here` is this app, `there` the other one.
    public static func line(_ state: CloudRound.State, here: String, there: String, now: Date) -> String {
        func at(_ last: Date) -> String {
            "Last in step \(Calendar.current.isDate(last, inSameDayAs: now) ? "" : last.formatted(.dateTime.day().month(.wide)) + " ")at \(last.formatted(date: .omitted, time: .shortened))."
        }
        switch state {
        case .off: return "Off"
        case .waiting: return "Waiting for \(there). Turn it on there too, with the same Apple account."
        case .inStep(let last, _, _): return now.timeIntervalSince(last) < 90 ? "In step just now" : at(last)
        case .removed: return "What was in iCloud was removed, so this is off. Nothing here is lost."
        case .otherAccount: return "You\u{2019}re signed in to another Apple account. Turn this on again to use it."
        case .damaged: return "What this keeps was damaged, so this is off. Nothing here is lost."
        case .trouble(let trouble, let last):
            let since = last.map { " " + at($0) } ?? ""
            switch trouble {
            case .signedOut: return "You\u{2019}re signed out of iCloud. Sign in with \(settings). Your place and marks are safe here."
            case .full: return "Your iCloud storage is full. New places and marks wait here until there is room."
            case .newer: return "A newer version on another device made what is in iCloud. Update \(here) to stay in step. Nothing here is lost."
            case .away, .reset, .oldToken, .removed, .otherAccount: return "iCloud is out of reach just now. Nothing here is lost." + since
            case .wait, .other: return "iCloud is busy just now. \(here) tries again by itself." + since
            }
        }
    }

    /// Why it could not be taken out of iCloud.
    public static func line(notRemoved trouble: CloudTrouble) -> String {
        switch trouble {
        case .otherAccount: "That is in another Apple account. Sign in to that one to remove it."
        case .signedOut: "You\u{2019}re signed out of iCloud. Sign in with \(settings) first. Nothing was removed."
        case .away: "iCloud is out of reach, so nothing was removed. Try again later."
        default: "iCloud couldn\u{2019}t remove it just now. Try again later."
        }
    }

    public static func books(_ state: CloudRound.State) -> String? {
        guard case .inStep(_, let books, _) = state else { return nil }
        return books == 0 ? "No book is in both yet" : books == 1 ? "1 book is in both" : "\(books) books are in both"
    }

    public static func doubts(_ state: CloudRound.State) -> String? {
        guard case .inStep(_, _, let titles) = state, let first = titles.first else { return nil }
        guard titles.count > 1 else { return "Two books fit \u{201C}\(first)\u{201D}, so it is left alone." }
        let named = titles.prefix(3).map { "\u{201C}\($0)\u{201D}" }, more = titles.count - 3
        return "More than one book fits \(more > 0 ? named.joined(separator: ", ") + " and \(more) more" : named.formatted(.list(type: .and))), so they are left alone."
    }

    /// For the log, which has no names in it.
    public static func kind(_ trouble: CloudTrouble) -> String {
        switch trouble {
        case .signedOut: "signed out"
        case .full: "full"
        case .away: "out of reach"
        case .removed: "removed"
        case .reset: "reset"
        case .oldToken: "old list"
        case .wait(let seconds): "wait \(Int(seconds))"
        case .newer: "made by a later version"
        case .otherAccount: "another account"
        case .other(let code): "code \(code)"
        }
    }
}

/// Another place of a book can come by two ways, a server and iCloud. The listener is asked once.
public enum OnePlace {
    public static func later(_ one: RemotePlace?, _ other: RemotePlace?) -> RemotePlace? { [one, other].compactMap(\.self).max { $0.at < $1.at } }
}
