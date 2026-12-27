import GleemanKit
import SwiftUI

/// The Walden sample: five minutes of the LibriVox recording, public domain, offered on an empty library so Gleeman can be
/// tried before a book of one's own is added. Its words come with it, made once, so Read along and marks work at once.
extension Model {
    var sampleBook: Book? { books.first { $0.sample == true } }

    /// Whether the card offering to remove the sample, once a book of one's own is in, has been answered.
    static var sampleCardDone: Bool {
        get { UserDefaults.standard.bool(forKey: "sampleCardDone") }
        set { UserDefaults.standard.set(newValue, forKey: "sampleCardDone") }
    }

    /// Adds the sample if it is not here, and opens it playing with its words showing.
    func trySample() async {
        guard let audio = Bundle.main.url(forResource: "Walden sample", withExtension: "m4a") else { return }
        var id = sampleBook?.id
        if id == nil {
            do {
                id = try await Importer(library: library, reader: AVBookReader()).add(audio, move: false).id
            } catch ImportError.alreadyHere(let twin) {
                id = twin
            } catch {
                await log.write("sample refused", ["why": "\(error)"])
                return
            }
        }
        guard let id else { return }
        try? await library.update(id) { book in
            book.sample = true
            book.chapters = [Chapter(title: "Economy", start: 0)]
            book.readsAlong = true
            book.hasCover = true
            // Its words are the ones heard in its audio, which come with it.
            book.text = BookTextFile(name: HeardWords.fileName, made: true)
        }
        let cover = library.folder(for: id).appending(path: "cover.jpg")
        if !FileManager.default.fileExists(atPath: cover.path), let art = Bundle.main.url(forResource: "Walden sample cover", withExtension: "jpg") {
            try? FileManager.default.copyItem(at: art, to: cover)
            forgetCover(id)
        }
        let heard = library.folder(for: id).appending(path: HeardWords.fileName)
        if !FileManager.default.fileExists(atPath: heard.path), let words = Bundle.main.url(forResource: "Walden sample words", withExtension: "json") {
            try? FileManager.default.copyItem(at: words, to: heard)
        }
        await log.write("sample tried")
        await refresh()
        guard let book = books.first(where: { $0.id == id }) else { return }
        await open(book)
        player.setText(book.text ?? BookTextFile(name: HeardWords.fileName, made: true), readsAlong: true, why: "sample")
        player.play()
        WordsFromAudio.shared.wordsOpened(self)
    }

    /// Takes the sample away with its marks, which were practice.
    func removeSample() async {
        Model.sampleCardDone = true
        guard let book = sampleBook else { return }
        await remove(book)
        try? await marks.forget(book.id)
        await refreshMarks()
        await log.write("sample removed")
    }
}

/// The empty library's offer of the sample, under its own Add books.
struct SampleOffer: View {
    let model: Model
    static let cover = Bundle.main.path(forResource: "Walden sample cover", ofType: "jpg").flatMap(UIImage.init(contentsOfFile:)) ?? UIImage()

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Rectangle().fill(Theme.hair).frame(height: 1)
                Text("or try Gleeman first").font(.system(size: 13)).foregroundStyle(.secondary).fixedSize()
                Rectangle().fill(Theme.hair).frame(height: 1)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 13) {
                    Image(uiImage: Self.cover).resizable().scaledToFill().frame(width: 74, height: 74).clipShape(.rect(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Walden").font(.system(size: 18, weight: .semibold))
                        Text("Henry David Thoreau").font(.system(size: 13.5)).foregroundStyle(.secondary)
                        Text("A 5-minute sample, read for LibriVox").font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                Text("Its words are ready: play it, open Read along, and press Mark when a line catches you.")
                    .font(.system(size: 14.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button { Task { await model.trySample() } } label: {
                    Text("Try the sample").font(.system(size: 15.5, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 46)
                        .background(Color.primary, in: .capsule).foregroundStyle(Theme.ground)
                }
            }
            .padding(14)
            .background(Theme.card, in: .rect(cornerRadius: 22))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 6)
        }
    }
}

/// Once a book of one's own is in: one quiet card, once, offering to remove the sample.
struct SampleCard: View {
    let model: Model
    let sample: Book
    @State private var done = Model.sampleCardDone

    var body: some View {
        if !done {
            HStack(spacing: 12) {
                CoverView(book: sample, model: model).frame(width: 40, height: 40).clipShape(.rect(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your first book is in.").font(.system(size: 15, weight: .semibold))
                    Text("Keep the Walden sample, or remove it and its marks?").font(.system(size: 14)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                VStack(spacing: 6) {
                    Button("Remove") { Task { await model.removeSample() } }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.red)
                    Button("Keep") { Model.sampleCardDone = true; withAnimation { done = true } }.font(.system(size: 14)).foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 15).padding(.vertical, 13)
            .background(Theme.card, in: .rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.06), radius: 8, y: 4)
            .padding(.bottom, 16)
        }
    }
}
