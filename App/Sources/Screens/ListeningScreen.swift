import GleemanKit
import SwiftUI

/// The card at the bottom of the Library: the week against its goal, Quill and the weekly fact, a new badge, the year's books.
struct ListeningCard: View {
    let model: Model

    var body: some View {
        let stats = model.stats, week = stats.week(), goals = Stats.goals, showGoals = Stats.showGoals && goals.weekSeconds > 0
        VStack(alignment: .leading, spacing: 0) {
            Button { stats.path.append(.listening(.week)) } label: {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .center, spacing: 22) {
                        if showGoals { GoalRing(fraction: goals.weekFraction(week.total), size: 80, line: 9) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("THIS WEEK").font(.system(size: 13, weight: .medium)).kerning(0.6).foregroundStyle(.white.opacity(0.65))
                            BigTime(seconds: week.total, size: 44)
                            if showGoals { Text("of your \(Words.hours(goals.weekSeconds))").font(.system(size: 15)).foregroundStyle(.white.opacity(0.7)) }
                        }
                        Spacer(minLength: 0)
                    }
                    StatsBars(bars: week.bars, current: today(week), height: 40, gap: 5)
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Stats.quill ? "\(Stats.name) says" : "Did you know").font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                        Text(stats.weekFact(week.total)).font(.system(size: 16)).foregroundStyle(.white).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 22)
                .background { StatsCardBackground(corner: 28) }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).padding(20)
                }
                .padding(.top, Stats.quill ? 70 : 0)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Listening this week, \(Words.span(week.total))")
            // Over the button and not in it, so a tap on Quill is Quill's.
            .overlay(alignment: .topTrailing) {
                if Stats.quill {
                    LiveQuill(mood: stats.cardMood(playing: model.player.isPlaying), covered: model.showingCover).frame(width: 104, height: 104).offset(x: -58, y: -10)
                }
            }

            if Stats.showBadges, let badge = stats.fresh, let when = stats.earned[badge] {
                Button { stats.path.append(.badges) } label: {
                    HStack(spacing: 12) {
                        MedalView(badge: badge).frame(width: 42, height: 42)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(badge.name).font(.system(size: 16, weight: .semibold))
                            Text("New badge \(Words.day(when))").font(.system(size: 14)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .background(Theme.card, in: .rect(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                .padding(.top, 12)
            }

            let finished = stats.finishedThisYear(), yearGoal = Stats.showGoals ? goals.yearBooks : 0
            if !finished.isEmpty || yearGoal > 0 {
                Button { stats.path.append(.listening(.year)) } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(String(Stats.calendar.component(.year, from: .now))).font(.system(size: 18, weight: .bold))
                            Spacer()
                            Text(yearGoal > 0 ? "\(finished.count) of \(yearGoal) books" : "\(finished.count) \(finished.count == 1 ? "book" : "books") finished")
                                .font(.system(size: 15)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        HStack(spacing: 7) {
                            let shown = Array(finished.prefix(finished.count < yearGoal ? 5 : 6))
                            ForEach(shown) { book in spine(book) }
                            if finished.count < yearGoal {
                                RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary.opacity(0.45), style: .init(lineWidth: 1, dash: [3, 3]))
                                    .aspectRatio(0.75, contentMode: .fit)
                            }
                            ForEach(0..<max(0, 5 - shown.count), id: \.self) { _ in Color.clear.aspectRatio(0.75, contentMode: .fit) }
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 20)
            }
        }
    }

    private func spine(_ book: Book) -> some View {
        Color.clear.aspectRatio(0.75, contentMode: .fit)
            .overlay { CoverView(book: book, model: model) }
            .clipShape(.rect(cornerRadius: 4))
            .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
    }

    private func today(_ period: ListeningPeriod) -> Int? {
        let i = Stats.calendar.dateComponents([.day], from: period.start, to: .now).day ?? -1
        return i >= 0 && i < period.bars.count ? i : nil
    }
}

/// Week, month and year of listening.
struct ListeningScreen: View {
    let model: Model
    @State var period: StatsPeriod

    var body: some View {
        let stats = model.stats
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Picker("", selection: $period) { ForEach(StatsPeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).controlSize(.large).padding(.bottom, 18)
                switch period {
                case .week: daily(stats.week(), month: false)
                case .month: daily(stats.month(), month: true)
                case .year: year(stats.year())
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 30)
        }
        .background(Theme.ground)
        .navigationTitle("Listening")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { stats.path.append(.goals) } label: { Image(systemName: "gearshape") }.accessibilityLabel("Goals")
            }
        }
    }

    // MARK: A week or a month

    @ViewBuilder private func daily(_ p: ListeningPeriod, month: Bool) -> some View {
        let stats = model.stats, goals = Stats.goals, calendar = Stats.calendar
        let length = Double(p.bars.count), goal = Stats.showGoals ? goals.weekSeconds * length / 7 : 0
        let interval = DateInterval(start: p.start, end: calendar.date(byAdding: .day, value: p.bars.count, to: p.start) ?? p.start)
        let current = index(of: p)
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 20) {
                if goal > 0 { GoalRing(fraction: min(1, p.total / goal), size: 92, line: 10) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(heading(p, month: month)).font(.system(size: 13, weight: .medium)).kerning(0.6).foregroundStyle(.white.opacity(0.65))
                    BigTime(seconds: p.total, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        if goal > 0 {
                            Text(p.total >= goal ? "Your \(Words.hours(goal)), done" : "\(Words.span(goal - p.total)) to your \(Words.hours(goal))")
                        }
                        Text(compared(p.total, p.previous, month ? "last month" : "last week"))
                    }
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
            }
            StatsBars(bars: p.bars, current: current, goal: goal > 0 ? goal / length : nil, labels: labels(p, month: month), height: 130, gap: month ? 3 : 10, spoken: spoken(p, month: month))
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
            QuillSays(mood: .hello, line: month ? stats.weekFact(p.total, at: p.start, period: "this month") : stats.weekFact(p.total))
        }
        .padding(20)
        .background { StatsCardBackground() }
        .padding(.bottom, 14)

        let finished = stats.finished(in: interval)
        let soFar = min(p.bars.count, (calendar.dateComponents([.day], from: p.start, to: .now).day ?? 0) + 1)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            FigureTile(figure: "\(p.daysListened) of \(soFar)", label: "days you listened")
            FigureTile(figure: "\(finished.count)", label: finished.count == 1 ? "book finished" : "books finished")
            FigureTile(figure: "\(stats.marksMade(in: interval))", label: "marks made", mark: true)
            FigureTile(figure: Words.span(p.average), label: "a day, on average")
        }
        if !p.books.isEmpty {
            Text(month ? "Books this month" : "Books this week").font(.system(size: 20, weight: .bold)).padding(.top, 26).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            ForEach(p.books, id: \.book) { entry in bookRow(entry.book, entry.seconds, in: interval) }
        }
    }

    @ViewBuilder private func bookRow(_ id: UUID, _ seconds: Double, in interval: DateInterval) -> some View {
        let book = model.stats.books.first { $0.id == id }, marks = model.stats.marksMade(in: interval, book: id)
        HStack(spacing: 14) {
            Group {
                if let book { CoverView(book: book, model: model) } else { Color.secondary.opacity(0.2) }
            }
            .frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 6)).shadow(color: .black.opacity(0.15), radius: 3, y: 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(book?.title ?? "A removed book").font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text([state(book, in: interval), marks > 0 ? "\(marks) \(marks == 1 ? "mark" : "marks")" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Words.bookTime(seconds)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hair).frame(height: 1) }
    }

    private func state(_ book: Book?, in interval: DateInterval) -> String? {
        guard let book else { return nil }
        guard book.finished, let at = book.finishedAt else { return "Under way" }
        return interval.contains(at) ? "Finished \(at.formatted(.dateTime.weekday(.wide)))" : "Finished"
    }

    // MARK: A year

    @ViewBuilder private func year(_ p: ListeningPeriod) -> some View {
        let stats = model.stats, goals = Stats.goals, now = Date.now
        let finished = stats.finishedThisYear(), yearGoal = Stats.showGoals ? goals.yearBooks : 0
        let yearNumber = Stats.calendar.component(.year, from: now)
        let interval = DateInterval(start: p.start, end: Stats.calendar.date(byAdding: .year, value: 1, to: p.start) ?? now)
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text(yearGoal > 0 ? "\(String(yearNumber)) READING GOAL" : String(yearNumber)).font(.system(size: 13, weight: .medium)).kerning(0.6).foregroundStyle(.white.opacity(0.65))
                (Text("\(finished.count)").font(.system(size: 46, weight: .bold))
                    + Text(yearGoal > 0 ? " / \(yearGoal)" : "").font(.system(size: 24, weight: .semibold)).foregroundColor(.white.opacity(0.75)))
                    .tracking(-1).foregroundStyle(.white).monospacedDigit()
                Text(yearGoal > 0 ? "books finished · \(goals.yearLine(finished: finished.count, on: now))" : (finished.count == 1 ? "book finished" : "books finished"))
                    .font(.system(size: 15)).foregroundStyle(.white.opacity(0.75))
                if yearGoal > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.16))
                            Capsule().fill(LinearGradient(colors: [Color(red: 0.725, green: 0.788, blue: 0.769), .white], startPoint: .leading, endPoint: .trailing))
                                .frame(width: geo.size.width * min(1, Double(finished.count) / Double(yearGoal)))
                        }
                    }
                    .frame(height: 8).padding(.top, 14)
                }
            }
            StatsBars(bars: p.bars, current: Stats.calendar.component(.month, from: now) - 1, labels: Stats.calendar.veryShortStandaloneMonthSymbols, height: 120, gap: 9, spoken: spokenMonths(p, now: now))
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
            QuillSays(mood: .book, line: OddFacts.year(seconds: p.total, name: Stats.name))
        }
        .padding(20)
        .background { StatsCardBackground() }
        .padding(.bottom, 14)

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            FigureTile(figure: "\(Int((p.total / 3600).rounded())) h", label: "listened this year")
            FigureTile(figure: "\(stats.marksMade(in: interval))", label: "marks made", mark: true)
            FigureTile(figure: "\(p.daysListened)", label: "days you listened")
            if Stats.showBadges {
                Button { stats.path.append(.badges) } label: {
                    FigureTile(figure: "\(stats.earned.count) of \(Badge.allCases.count)", label: "badges")
                }
                .buttonStyle(.plain)
            } else {
                FigureTile(figure: Words.span(p.average), label: "a week, on average")
            }
        }
        if !finished.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text("Finished in \(String(yearNumber))").font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Newest first").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            .padding(.top, 26).padding(.bottom, 12)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                ForEach(finished) { book in
                    Color.clear.aspectRatio(0.75, contentMode: .fit)
                        .overlay { CoverView(book: book, model: model) }
                        .clipShape(.rect(cornerRadius: 4)).shadow(color: .black.opacity(0.15), radius: 3, y: 2)
                        .accessibilityLabel(book.title)
                }
            }
        }
    }

    // MARK: Words

    private func index(of p: ListeningPeriod) -> Int? {
        let i = Stats.calendar.dateComponents([.day], from: p.start, to: .now).day ?? -1
        return i >= 0 && i < p.bars.count ? i : nil
    }

    private func heading(_ p: ListeningPeriod, month: Bool) -> String {
        if month { return p.start.formatted(.dateTime.month(.wide)).uppercased() }
        let end = p.start.addingTimeInterval(6 * 86_400 + 3600)
        let sameMonth = Stats.calendar.isDate(p.start, equalTo: end, toGranularity: .month)
        let from = sameMonth ? p.start.formatted(.dateTime.day()) : p.start.formatted(.dateTime.day().month(.wide))
        return "\(from) to \(end.formatted(.dateTime.day().month(.wide)))".uppercased()
    }

    private func labels(_ p: ListeningPeriod, month: Bool) -> [String] {
        let calendar = Stats.calendar, today = index(of: p)
        return p.bars.indices.map { i in
            if i == today { return month ? "\(i + 1)" : "Today" }
            if month { return [0, 7, 14, 21, 28].contains(i) && (today.map { abs($0 - i) > 2 } ?? true) ? "\(i + 1)" : "" }
            let date = calendar.date(byAdding: .day, value: i, to: p.start) ?? p.start
            return calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
        }
    }

    /// "Monday, 1 hour 20 minutes", or "3 December, nothing" in a month.
    private func spoken(_ p: ListeningPeriod, month: Bool) -> [String] {
        let today = index(of: p)
        return p.bars.indices.map { i in
            let date = Stats.calendar.date(byAdding: .day, value: i, to: p.start) ?? p.start
            let name = i == today ? "Today" : month ? date.formatted(.dateTime.day().month(.wide)) : date.formatted(.dateTime.weekday(.wide))
            return spokenBar(name, p.bars[i], underWay: i == today, toCome: today.map { i > $0 } ?? false)
        }
    }

    /// "January, 12 hours 5 minutes".
    private func spokenMonths(_ p: ListeningPeriod, now: Date) -> [String] {
        let names = Stats.calendar.standaloneMonthSymbols, current = Stats.calendar.component(.month, from: now) - 1
        return p.bars.indices.map { i in
            spokenBar(names.indices.contains(i) ? names[i] : "", p.bars[i], underWay: i == current, toCome: i > current)
        }
    }

    private func compared(_ now: Double, _ before: Double, _ last: String) -> String {
        let difference = now - before
        if abs(difference) < 60 { return "The same as \(last)" }
        return "\(Words.span(abs(difference))) \(difference > 0 ? "more" : "less") than \(last)"
    }
}

extension Words {
    /// "today", "yesterday", "on Thursday", or "on 3 December".
    static func day(_ date: Date) -> String {
        let calendar = Stats.calendar
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInYesterday(date) { return "yesterday" }
        if let days = calendar.dateComponents([.day], from: date, to: .now).day, days < 7 { return "on \(date.formatted(.dateTime.weekday(.wide)))" }
        return "on \(date.formatted(.dateTime.day().month(.wide)))"
    }
}
