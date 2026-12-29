import GleemanKit
import SwiftUI
import UserNotifications

/// The two goals and what is shown, from the gear on Listening.
struct GoalsScreen: View {
    let model: Model
    @AppStorage("weekGoalHours") private var weekHours = 7.0
    @AppStorage("yearGoalBooks") private var yearBooks = 30
    @AppStorage("showGoals") private var showGoals = true
    @AppStorage("showBadges") private var showBadges = true
    @AppStorage("goalNote") private var goalNote = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                label("Each week")
                card {
                    row("Listening time", "Monday to Sunday") {
                        stepper(weekHours == weekHours.rounded() ? "\(Int(weekHours)) h" : String(format: "%.1f h", weekHours),
                                down: { weekHours = max(1, weekHours - 1) }, up: { weekHours = min(80, weekHours + 1) })
                    }
                    .adjusts("Listening time each week", Words.hours(weekHours * 3600), down: { weekHours = max(1, weekHours - 1) }, up: { weekHours = min(80, weekHours + 1) })
                }
                label("This year")
                card {
                    row("Books to finish", "Counts from 1 January") {
                        stepper("\(yearBooks)", down: { yearBooks = max(1, yearBooks - 1) }, up: { yearBooks = min(500, yearBooks + 1) })
                    }
                    .adjusts("Books to finish this year", yearBooks == 1 ? "1 book" : "\(yearBooks) books", down: { yearBooks = max(1, yearBooks - 1) }, up: { yearBooks = min(500, yearBooks + 1) })
                }
                Text("Goals are yours to change at any time. Missing one is shown plainly, with no warnings or reminders.")
                    .font(.system(size: 14)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 12)
                label("Show")
                card {
                    row("Goals", nil) { toggle("Goals", $showGoals) }
                    Divider().padding(.horizontal, 16)
                    row("Badges", nil) { toggle("Badges", $showBadges) }
                    Divider().padding(.horizontal, 16)
                    row("A note when a goal is met", "On the lock screen, once") {
                        toggle("A note when a goal is met", $goalNote).onChange(of: goalNote) {
                            if goalNote { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
                        }
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 30)
        }
        .background(Theme.ground)
        .navigationTitle("Goals")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { if model.stats.path.last == .goals { model.stats.path.removeLast() } }.fontWeight(.semibold)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 13)).kerning(0.6).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 22).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) { content() }.background(Theme.card, in: .rect(cornerRadius: 22))
    }

    private func row(_ title: String, _ note: String?, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .semibold))
                if let note { Text(note).font(.system(size: 14)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    private func stepper(_ value: String, down: @escaping () -> Void, up: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: down) { Image(systemName: "minus").frame(width: 44, height: 34) }.accessibilityLabel("Less")
            Text(value).font(.system(size: 17, weight: .bold)).monospacedDigit().frame(minWidth: 48)
            Button(action: up) { Image(systemName: "plus").frame(width: 44, height: 34) }.accessibilityLabel("More")
        }
        .font(.system(size: 15, weight: .semibold)).buttonStyle(.plain)
        .background(Theme.field, in: .rect(cornerRadius: 10))
    }

    private func toggle(_ name: String, _ value: Binding<Bool>) -> some View {
        Toggle(name, isOn: value).labelsHidden().tint(Color.primary.opacity(0.85))
    }
}

/// Every badge: earned ones as medals, ones still to earn grey with how close, hidden ones left out.
struct BadgesScreen: View {
    let model: Model

    var body: some View {
        let stats = model.stats, now = Date.now
        let earned = Badge.allCases.filter { stats.earned[$0] != nil }
        let open = Badge.allCases.filter { stats.earned[$0] == nil && !$0.hidden }
        let hiddenLeft = Badge.allCases.filter { stats.earned[$0] == nil && $0.hidden }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(earned.count) of \(Badge.allCases.count)\(stats.fresh.map { " · \($0.name) is new" } ?? "")")
                    .font(.system(size: 16)).foregroundStyle(.secondary).padding(.bottom, 22)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3), spacing: 22) {
                    ForEach(earned, id: \.self) { badge in cell(badge, earned: true, line: badge.line) }
                    ForEach(open, id: \.self) { badge in
                        let progress = BadgeRules.progress(badge, days: stats.days, books: stats.books, marks: stats.marks, goals: Stats.goals, now: now, calendar: Stats.calendar)
                        cell(badge, earned: false, progress: progress, line: closeness(badge) ?? badge.line)
                    }
                }
                Text(hiddenLeft == 0 ? "Every badge found. \(Stats.name) is in awe." : "\(Words.number(hiddenLeft)) more to find. Some say what they ask; some are a surprise.")
                    .font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.top, 28)
            }
            .padding(.horizontal, 22).padding(.bottom, 30)
        }
        .background(Theme.ground)
        .navigationTitle("Badges")
        .navigationBarTitleDisplayMode(.large)
        .onDisappear { stats.openedBadges() }
    }

    private func cell(_ badge: Badge, earned: Bool, progress: Double? = nil, line: String) -> some View {
        VStack(spacing: 4) {
            MedalView(badge: badge, earned: earned, progress: progress).frame(width: 96, height: 96).padding(.bottom, 8)
            Text(badge.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Text(line).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// "74 of 100 h", "23 of 30 books", for a badge that counts up.
    private func closeness(_ badge: Badge) -> String? {
        let stats = model.stats
        switch badge {
        case .hundredHours: return "\(Int(stats.days.values.reduce(0) { $0 + $1.total } / 3600)) of 100 h"
        case .goalMet: return Stats.goals.yearBooks > 0 ? "\(stats.finishedThisYear().count) of \(Stats.goals.yearBooks) books" : nil
        case .tenBooks: return "\(stats.finishedThisYear().count) of 10 this year"
        case .marginalia: return "\(stats.marks.filter { $0.binned == nil }.count) of 100 marks"
        default: return nil
        }
    }
}

/// A new badge, full screen, once, the next time Gleeman is opened.
struct BadgeEarned: View {
    let model: Model
    let badge: Badge
    @State private var shown = false

    var body: some View {
        let stats = model.stats
        ZStack {
            // The rays sit in an overlay, so their size does not widen the screen.
            LinearGradient(colors: [Color(red: 0.11, green: 0.2, blue: 0.19), Color(red: 0.07, green: 0.09, blue: 0.09)], startPoint: .top, endPoint: .bottom)
                .overlay(alignment: .top) {
                    Rays().fill(.white.opacity(0.05)).frame(width: 1000, height: 1000)
                        .mask(RadialGradient(colors: [.white, .white.opacity(0.4), .clear], center: .center, startRadius: 40, endRadius: 420))
                        .offset(y: -170)
                        .rotationEffect(.degrees(shown ? 8 : 0)).animation(.easeOut(duration: 6), value: shown)
                }
                .clipped()
                .ignoresSafeArea()
            VStack(spacing: 0) {
                // Less room above on a short screen, so the words below are not cut.
                Spacer(minLength: 24).frame(maxHeight: 70)
                Text("NEW BADGE").font(.system(size: 15, weight: .medium)).kerning(2.4).foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 16).frame(maxHeight: 40)
                MedalView(badge: badge).frame(width: 180, height: 180)
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                    .scaleEffect(shown ? 1 : 0.6).opacity(shown ? 1 : 0)
                if Stats.quill { LiveQuill(mood: .cheer).frame(width: 96, height: 96).padding(.top, 6) }
                Text(badge.name).font(.system(size: 34, weight: .bold)).foregroundStyle(.white).padding(.top, Stats.quill ? 8 : 30).accessibilityAddTraits(.isHeader)
                Text(stats.story(badge)).font(.system(size: 17)).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 40).padding(.top, 8)
                if let when = stats.earned[badge] {
                    Text(when.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.55)).padding(.top, 10)
                }
                Spacer(minLength: 16)
                Button { stats.seen(badge) } label: {
                    Text("Lovely").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color(red: 0.07, green: 0.09, blue: 0.09))
                        .frame(maxWidth: .infinity).frame(height: 54).background(.white, in: .capsule)
                }
                .buttonStyle(.plain).padding(.horizontal, 30)
                Button {
                    stats.seen(badge)
                    model.showingCover = false
                    stats.path = [.listening(.year), .badges]
                } label: {
                    Text("See all badges").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).frame(height: 44)
                }
                .buttonStyle(.plain).padding(.top, 14).padding(.bottom, 12)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.rating.notThisVisit(); withAnimation(.spring(duration: 0.6, bounce: 0.35)) { shown = true } }
    }
}

/// Soft rays from a point above the middle.
private struct Rays: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY), r = rect.width / 2, count = 18
        for i in 0..<count {
            let a = Double(i) / Double(count) * 2 * .pi, w = 0.07
            path.move(to: c)
            path.addLine(to: CGPoint(x: c.x + r * cos(a - w), y: c.y + r * sin(a - w)))
            path.addLine(to: CGPoint(x: c.x + r * cos(a + w), y: c.y + r * sin(a + w)))
            path.closeSubpath()
        }
        return path
    }
}

extension Words {
    /// "Six", for small counts said in words.
    static func number(_ n: Int) -> String {
        let words = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten"]
        return n < words.count ? words[n] : "\(n)"
    }
}
