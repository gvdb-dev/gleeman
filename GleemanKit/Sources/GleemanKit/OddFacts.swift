import Foundation

/// One odd, true thing about the time someone spent listening. A new one each week.
public enum OddFacts {
    public enum Kind: CaseIterable, Sendable { case heart, blinks, hair, bamboo, earth, paint, birthday, eggs }

    /// The fact for a week, chosen by the week's number so it changes every week.
    /// `period` is how the line names the time, "this week" or "this month".
    public static func week(seconds: Double, week: Int, name: String = "Quill", period: String = "this week") -> String {
        guard seconds >= 60 else { return "Nothing yet \(period). \(name) is saving a fact for you." }
        let kinds = Kind.allCases
        return line(kinds[((week % kinds.count) + kinds.count) % kinds.count], seconds: seconds, period: period)
    }

    /// The fact for a year.
    public static func year(seconds: Double, name: String = "Quill") -> String {
        guard seconds >= 60 else { return "Nothing yet this year. \(name) is saving a fact for you." }
        return "Your hair grew \(number(0.35 * seconds / 86_400)) mm this year. All of it to stories."
    }

    public static func line(_ kind: Kind, seconds: Double, period: String = "this week") -> String {
        let minutes = seconds / 60, hours = seconds / 3600
        switch kind {
        case .heart: return "Your heart beat about \(number(72 * minutes)) times to a story \(period)."
        case .blinks: return "You blinked around \(number(20 * minutes)) times and missed nothing."
        case .hair: return "Your hair grew \(number(0.35 * seconds / 86_400)) mm. Entirely to stories."
        case .bamboo: return "A bamboo plant grew \(number(91 * seconds / 86_400)) cm while you listened. Show-off."
        case .earth: return "The Earth carried you \(number(107_000 * hours)) km around the Sun, and you didn't even notice."
        case .paint:
            let times = Int(hours.rounded())
            return times < 1 ? "Long enough to watch paint start to dry. You chose better."
                : "Long enough to watch paint dry \(times == 1 ? "once" : "\(times) times"). You chose better."
        case .birthday: return "That's \(number(seconds / 10)) rounds of Happy Birthday. You're welcome."
        case .eggs:
            let eggs = Int((minutes / 10).rounded())
            return eggs < 1 ? "Not quite long enough to boil an egg. Nearly." : "You could have boiled \(number(Double(eggs))) \(eggs == 1 ? "egg" : "eggs"), and forgotten every one."
        }
    }

    /// As people say numbers: 27,000 not 27,360; 3 not 3.1; 0.6 when it is under one.
    static func number(_ value: Double) -> String {
        if value < 0.05 { return "0.1" }
        if value < 0.95 { return String(format: "%.1f", (value * 10).rounded() / 10) }
        var whole = value.rounded()
        if whole >= 1000 {
            let digits = Double(Int(log10(whole)) - 1)
            let step = pow(10, digits)
            whole = (whole / step).rounded() * step
        }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_GB")
        return f.string(from: NSNumber(value: whole)) ?? String(Int(whole))
    }
}
