import GleemanKit
import SwiftUI

/// One place from the book's log: what happened, when, and where a tap goes.
struct PlaceRow: View {
    let visit: Visit
    let book: Book
    /// "Tonight " before the time, in the short list where days have no headings.
    var withDay = false
    let go: () -> Void

    var body: some View {
        let title = visitTitle(visit, chapters: book.chapters, bookTitle: book.title)
        let detail = (withDay ? visitDay(visit.began, now: .now) + " " : "") + visitDetail(visit, chapters: book.chapters, bookTitle: book.title)
        let target = visitTarget(visit, chapters: book.chapters)
        Button(action: go) {
            HStack(spacing: 12) {
                Image(systemName: visit.kind == .jumped ? "arrow.uturn.right" : visit.quiet ? "moon.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(visit.quiet ? Color(red: 0.27, green: 0.25, blue: 0.48) : .secondary)
                    .frame(width: 30, height: 30)
                    .background(visit.quiet ? Color(red: 0.27, green: 0.25, blue: 0.48).opacity(0.14) : Theme.field, in: .rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                    // Two lines when it must: the length comes last, and is what a small iPhone would cut off.
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .monospacedDigit()
                Spacer(minLength: 6)
                Text(target).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Theme.card, in: .capsule).overlay(Capsule().stroke(Theme.hair))
            }
            .padding(.vertical, 9).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityHint("Goes to \(target)")
    }
}

/// The newest three places, above the chapters. Left out while there are none.
struct RecentPlaces: View {
    let model: Model
    let book: Book
    let all: () -> Void
    let done: () -> Void

    var body: some View {
        let player = model.player
        let recent = player.playLog.newest(3, now: .now)
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Where you've been").font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("All", action: all).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                        .accessibilityLabel("All of where you've been")
                }
                .padding(.bottom, 2)
                ForEach(recent) { visit in
                    PlaceRow(visit: visit, book: book, withDay: true) { player.go(to: visit); done() }
                    if visit.id != recent.last?.id { Divider() }
                }
                Text("Chapters").font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).padding(.top, 14).accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 24).padding(.bottom, 4)
        }
    }
}

/// Every place of the last 30 days, under the day it was played.
struct AllPlaces: View {
    let model: Model
    let book: Book
    let back: () -> Void
    let done: () -> Void

    var body: some View {
        let player = model.player
        let visits = player.playLog.newest(nil, now: .now)
        let days = Dictionary(grouping: visits) { Calendar.current.startOfDay(for: $0.began) }.sorted { $0.key > $1.key }
        VStack(alignment: .leading, spacing: 0) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36).background(Theme.field, in: .circle)
            }
            .buttonStyle(.plain).accessibilityLabel("Back to the chapters").padding(.top, 22)
            Text("Where you've been").font(.system(size: 22, weight: .bold)).padding(.top, 8).accessibilityAddTraits(.isHeader)
            Text("\(book.title) · the last 30 days").font(.system(size: 14.5)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(days, id: \.key) { day, entries in
                        // The day's earliest entry names it, so a day with a morning stretch is "Today", not "Tonight".
                        Text(visitDay(entries.last?.began ?? day, now: .now))
                            .font(.system(size: 12.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(.secondary).padding(.top, 14).accessibilityAddTraits(.isHeader)
                        ForEach(entries) { visit in
                            PlaceRow(visit: visit, book: book) { player.go(to: visit); done() }
                            if visit.id != entries.last?.id { Divider() }
                        }
                    }
                    Text("Skips of 30 seconds and short scrubs are left out, as for the way back today.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 16).padding(.bottom, 30)
                }
            }
        }
        .padding(.horizontal, 24)
    }
}
