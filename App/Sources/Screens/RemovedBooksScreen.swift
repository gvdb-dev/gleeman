import GleemanKit
import SwiftUI

/// The Library's way to what was kept from books no longer here. Only there when there is one.
struct RemovedRow: View {
    let model: Model

    var body: some View {
        Button { model.stats.path.append(.removed) } label: {
            HStack(spacing: 12) {
                Text("Removed books").font(.system(size: 16.5, weight: .semibold))
                Spacer(minLength: 0)
                Text("\(model.removed.count)").font(.system(size: 14.5)).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 54).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Books no longer here whose marks or map were kept.
struct RemovedBooksScreen: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).background(Theme.field, in: .circle)
            }
            .buttonStyle(.plain).accessibilityLabel("Back").padding(.bottom, 8)
            Text("Removed books").font(.system(size: 25, weight: .bold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
            Text("What you kept from books no longer here").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 2).padding(.bottom, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.removed) { one in
                        Button { model.stats.path.append(.gone(one.id)) } label: {
                        HStack(spacing: 12) {
                            CoverView(book: one.book, model: model).frame(width: 54, height: 54).clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(one.book.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                Text(one.words(maps: model.bookMaps)).font(.system(size: 13.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 9).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                        Divider()
                    }
                    Text("Add the book again and they join it.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 12)
                }
                .padding(.bottom, 30)
            }
        }
        .padding(.horizontal, 22).padding(.top, 8)
        .background(Theme.ground)
        .toolbarVisibility(.hidden, for: .navigationBar)
    }
}
