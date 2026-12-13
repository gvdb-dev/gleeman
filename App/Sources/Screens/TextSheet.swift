import GleemanKit
import SwiftUI
import UniformTypeIdentifiers

/// A book's text: choosing the file, what Gleeman made of it, and reading along.
/// The listener is never asked whether the text matches. Gleeman listens and says.
struct TextSheet: View {
    @Bindable var model: Model
    let book: Book
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var chosen: (name: String, size: Int64)?
    @State private var removing = false

    private var state: ReadAlong.State? { model.readAlong.state[book.id] ?? (book.text != nil && !made ? .same : nil) }
    /// True when the book's words were made from its audio, and no file was chosen since.
    private var made: Bool { book.text?.made == true && model.readAlong.state[book.id] == nil && chosen == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                CoverView(book: book, model: model).frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Text").font(.system(size: 28, weight: .bold)).tracking(-0.5)
                    Text(book.title).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
                }
                .accessibilityLabel("Close")
            }
            .padding(.top, 26)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let more = model.extensions.textCards.compactMap { $0(model, book) }
                    if made {
                        // Words made from the audio: how the making goes, then what they are.
                        ForEach(Array(more.enumerated()), id: \.offset) { $0.element.padding(.top, 4) }
                        TextCard.note("Made from the audio, so names and rare words can be wrong. It is not the book\u{2019}s own text.")
                            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.13)) }.padding(.top, 18)
                        if book.readsAlong != true { TextCard.button("Read along", filled: true) { Task { await model.readAlong.read(book); model.textSheet = nil } }.padding(.top, 14) }
                        TextCard.button("Choose an EPUB instead") { picking = true }.padding(.top, 12)
                    } else {
                        if let file { fileRow(file.name, file.line).padding(.top, 22) }
                        switch state {
                        case .checking:
                            TextCard {
                                HStack(spacing: 10) {
                                    ProgressView()
                                    Text("Checking it is the same edition").font(.system(size: 17, weight: .semibold))
                                }
                                TextCard.note("Gleeman is listening to a few minutes from the start, middle and end of the audiobook and looking for the words in this text.")
                            }
                        case .same:
                            TextCard {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.paper).frame(width: 22, height: 22).background(Color.primary, in: .circle)
                                    Text(book.text?.shorter == true ? "A shorter recording" : "The same edition").font(.system(size: 17, weight: .semibold))
                                }
                                TextCard.note(book.text?.shorter == true
                                    ? "Gleeman found the audiobook's words in this text, but the audiobook leaves parts of it out. Read-along follows what is read aloud and passes over the rest."
                                    : "Gleeman listened to a few minutes from the start, middle and end of the audiobook and found the words in this text. Read-along is ready.")
                            }
                            TextCard.button("Read along", filled: true) {
                                Task {
                                    await model.readAlong.read(book)
                                    model.textSheet = nil
                                }
                            }
                            .padding(.top, 14)
                            TextCard.button("Choose another file") { picking = true }.padding(.top, 14)
                        case .different:
                            TextCard {
                                Text("A different edition").font(.system(size: 17, weight: .semibold))
                                TextCard.note("Much of what is read aloud is not in this text, so the words would drift away from the voice. Read-along stays off with this file.")
                            }
                            TextCard.button("Choose another file") { picking = true }.padding(.top, 14)
                        case .otherLanguage:
                            TextCard {
                                Text("Another language").font(.system(size: 17, weight: .semibold))
                                TextCard.note("Gleeman cannot read along in this language yet.")
                            }
                            TextCard.button("Choose another file") { picking = true }.padding(.top, 14)
                        case .problem(let message):
                            TextCard {
                                Text("This file cannot be used").font(.system(size: 17, weight: .semibold))
                                TextCard.note(message)
                            }
                            TextCard.button("Choose another file") { picking = true }.padding(.top, 14)
                        case nil:
                            TextCard {
                                Text("Read along with the book\u{2019}s text").font(.system(size: 17, weight: .semibold))
                                TextCard.note("Choose an EPUB of this book. Gleeman checks by itself that it is the same edition, then shows the words as they are read. Nothing leaves this iPhone.")
                            }
                            TextCard.button("Choose an EPUB", filled: true) { picking = true }.padding(.top, 14)
                        }
                        if book.text == nil, state == nil {
                            ForEach(Array(more.enumerated()), id: \.offset) { $0.element }
                            if more.isEmpty {
                                // Without Pro the card says what Pro does, and starts nothing.
                                TextCard {
                                    TextCard.pro("Make the words from the audio")
                                    TextCard.note("For a book with no EPUB, Gleeman Pro listens to the audiobook and writes its words down, so you can read along all the same.")
                                }
                            }
                        }
                    }
                    if book.text != nil, state == .same || made {

                        Button("Remove the text", role: .destructive) { removing = true }
                            .font(.system(size: 16)).frame(maxWidth: .infinity).padding(.top, 26)
                    }
                }
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 24)
        .background(Theme.paper.ignoresSafeArea())
        .animation(.snappy(duration: 0.2), value: state)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.epub]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            chosen = (url.lastPathComponent, Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
            if scoped { url.stopAccessingSecurityScopedResource() }
            Task { await model.readAlong.add(url, to: book) }
        }
        .confirmationDialog("Remove the text of \u{201C}\(book.title)\u{201D}?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    await model.readAlong.remove(from: book)
                    chosen = nil
                    model.textSheet = nil
                }
            }
        } message: {
            Text("The book, your marks and your place are kept. Your own file is untouched.")
        }
        .onDisappear { model.readAlong.forget(book.id) }
    }

    /// The file on show: the one just chosen, or the one the book already has.
    private var file: (name: String, line: String)? {
        if let chosen, model.readAlong.state[book.id] != nil || book.text == nil {
            return (chosen.name, "Added from Files" + (chosen.size > 0 ? " · \(Self.size(chosen.size))" : ""))
        }
        guard let text = book.text else { return nil }
        let size = (try? model.library.folder(for: book.id).appending(path: text.name).resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
        return (text.from ?? "The book\u{2019}s text", "Added from Files" + (size > 0 ? " · \(Self.size(size))" : ""))
    }

    /// "390 KB", "1.2 MB".
    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func fileRow(_ name: String, _ line: String) -> some View {
        HStack(spacing: 12) {
            Text("EPUB").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 34, height: 42, alignment: .bottom).padding(.bottom, 5).frame(height: 42)
                .background(Color.primary.opacity(0.1), in: .rect(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(line).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.13)) }
    }
}

/// The pieces a card on the text sheet is made of, for the app's own cards and for any added to it.
struct TextCard<Inside: View>: View {
    @ViewBuilder var inside: () -> Inside

    var body: some View {
        VStack(alignment: .leading, spacing: 6, content: inside)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(Theme.field, in: .rect(cornerRadius: 18)).padding(.top, 18)
    }
}

extension TextCard where Inside == EmptyView {
    static func note(_ words: String) -> some View {
        Text(words).font(.system(size: 14.5)).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    /// A card's title with the PRO label beside it.
    static func pro(_ title: String) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text("PRO").font(.system(size: 10, weight: .bold)).tracking(0.6).padding(.horizontal, 5).padding(.vertical, 2)
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary, lineWidth: 1.3) }
        }
    }

    /// Dark when it is the thing to do next. Yellow is for marks only.
    static func button(_ name: String, filled: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.system(size: 16.5, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 50)
                .foregroundStyle(filled ? Theme.paper : Color.primary)
                .background(filled ? Color.primary : .clear, in: .capsule)
                .overlay { if !filled { Capsule().strokeBorder(Color.primary, lineWidth: 1.5) } }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}
