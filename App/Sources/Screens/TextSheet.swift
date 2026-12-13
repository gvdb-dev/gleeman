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

    private var state: ReadAlong.State? { model.readAlong.state[book.id] ?? (book.text != nil ? .same : nil) }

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
                    if let file { fileRow(file.name, file.line).padding(.top, 22) }
                    switch state {
                    case .checking:
                        card {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Checking it is the same edition").font(.system(size: 17, weight: .semibold))
                            }
                            note("Gleeman is listening to a few minutes from the start, middle and end of the audiobook and looking for the words in this text.")
                        }
                    case .same:
                        card {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.paper).frame(width: 22, height: 22).background(Color.primary, in: .circle)
                                Text("The same edition").font(.system(size: 17, weight: .semibold))
                            }
                            note("Gleeman listened to a few minutes from the start, middle and end of the audiobook and found the words in this text. Read-along is ready.")
                        }
                        button("Read along", filled: true) {
                            Task {
                                await model.readAlong.read(book)
                                model.textSheet = nil
                            }
                        }
                        .padding(.top, 14)
                        button("Choose another file") { picking = true }.padding(.top, 14)
                    case .different:
                        card {
                            Text("A different edition").font(.system(size: 17, weight: .semibold))
                            note("Much of what is read aloud is not in this text, so the words would drift away from the voice. Read-along stays off with this file.")
                        }
                        button("Choose another file") { picking = true }.padding(.top, 14)
                    case .otherLanguage:
                        card {
                            Text("Another language").font(.system(size: 17, weight: .semibold))
                            note("Gleeman cannot read along in this language yet.")
                        }
                        button("Choose another file") { picking = true }.padding(.top, 14)
                    case .problem(let message):
                        card {
                            Text("This file cannot be used").font(.system(size: 17, weight: .semibold))
                            note(message)
                        }
                        button("Choose another file") { picking = true }.padding(.top, 14)
                    case nil:
                        card {
                            Text("Read along with the book\u{2019}s text").font(.system(size: 17, weight: .semibold))
                            note("Choose an EPUB of this book. Gleeman checks by itself that it is the same edition, then shows the words as they are read. Nothing leaves this iPhone.")
                        }
                        button("Choose an EPUB", filled: true) { picking = true }.padding(.top, 14)
                    }
                    ForEach(Array(model.extensions.textCards.enumerated()), id: \.offset) { _, make in
                        if let more = make(model, book) { more.padding(.top, 18) }
                    }
                    if book.text != nil, state == .same {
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

    private func card(@ViewBuilder _ inside: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6, content: inside)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(Theme.field, in: .rect(cornerRadius: 18)).padding(.top, 18)
    }

    private func note(_ words: String) -> some View {
        Text(words).font(.system(size: 14.5)).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    /// Dark when it is the thing to do next. Yellow is for marks only.
    private func button(_ name: String, filled: Bool = false, _ action: @escaping () -> Void) -> some View {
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
