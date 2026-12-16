import Foundation
import GleemanKit

/// Keeps each book's story (its people, scenes, links and whether to show Cast) beside its heard words, as `story.json`.
/// A story is made again when 2,000 or more words have been heard since it was made, or when a chapter has been heard to its end.
/// The making is slow on a whole book, so it runs off the main thread, at most once at a time for a book: asked again while it runs,
/// it runs once more after. The log says how much was made and how long it took, never any words or names.
@MainActor final class StoryService {
    static let shared = StoryService()

    /// How many more heard words make a story worth making again.
    static let newWords = 2000
    /// Music under the voice is measured once for each book, on this many stretches of this many seconds spread through it.
    nonisolated static let musicStretches = 10
    nonisolated static let musicSeconds = 60.0

    private var running: Set<UUID> = []
    private var again: Set<UUID> = []
    /// The chapters heard to their end when each book's story was last made, while the app has been running.
    private var doneSeen: [UUID: Set<Int>] = [:]
    /// True once the name model is on this phone.
    private var namesReady = false

    /// Makes the book's story again if enough has been heard since it was last made. Returns at once when the book's story
    /// is being made already: it is then made once more after.
    func rebuild(_ model: Model, _ book: Book) async {
        let id = book.id
        if running.contains(id) {
            again.insert(id)
            return
        }
        running.insert(id)
        repeat {
            again.remove(id)
            guard let fresh = await model.library.book(id) else { break }
            await once(model, fresh)
        } while again.contains(id)
        running.remove(id)
    }

    private func once(_ model: Model, _ book: Book) async {
        let folder = model.library.folder(for: book.id)
        let heardURL = folder.appending(path: HeardWords.fileName), storyURL = folder.appending(path: Story.fileName)
        let (heard, old) = await Task.detached { (HeardWords.read(heardURL), Story.read(storyURL)) }.value
        guard let heard, !heard.words.isEmpty else { return }
        // The first look at a book since the app started takes the chapters done as already in its story, if it has one.
        let seen = doneSeen[book.id] ?? (old == nil ? [] : heard.done)
        doneSeen[book.id] = seen
        let chapterDone = !heard.done.subtracting(seen).isEmpty
        guard heard.words.count - (old?.madeFrom ?? 0) >= Self.newWords || chapterDone else { return }
        if !namesReady { namesReady = await prepareNames() }
        guard namesReady else {
            await model.log.write("story waits", ["why": "name model not ready"])
            return
        }
        // For a book whose EPUB is lined up, the names take the EPUB's spellings.
        var epub: (url: URL, map: TextMap)?
        if let file = book.text, !file.made, let map = await model.readAlong.savedMap(book.id), !map.anchors.isEmpty {
            epub = (folder.appending(path: file.name), map)
        }
        let began = Date.now
        let music: Bool
        if let old {
            music = old.music
        } else {
            let measured = await Task.detached { Self.measureMusic(book, folder: folder) }.value
            music = measured.music
            if measured.read == 0 {
                await model.log.write("music not measured", ["why": "audio could not be read", "stretches": String(Self.musicStretches)])
            } else {
                await model.log.write("music measured", ["music": String(music), "stretches read": String(measured.read)])
            }
        }
        let chapters = book.chapters, words = heard.words, lined = epub
        let made: Result<Story, Error> = await Task.detached {
            var hits = StoryNames.hits(in: StoryNames.lines(words))
            if let lined, let text = try? BookText(epub: lined.url) { hits = correctSpellings(hits, text: text, map: lined.map) }
            let story = Story.build(words: words, hits: hits, chapters: chapters, music: music)
            do {
                try story.write(to: storyURL)
                return .success(story)
            } catch {
                return .failure(error)
            }
        }.value
        switch made {
        case .success(let story):
            doneSeen[book.id] = heard.done
            await model.log.write("story made", ["words": String(story.madeFrom), "people": String(story.people.count), "scenes": String(story.scenes.count),
                                                 "links": String(story.links.count), "kind": story.kind.rawValue, "music": String(story.music),
                                                 "epub spellings": String(epub != nil), "took": String(format: "%.1f", Date.now.timeIntervalSince(began))])
        case .failure(let error):
            await model.log.write("story failed", ["why": "\(error)"])
        }
    }

    /// Whether music or sound plays under the voice: a majority of `musicStretches` stretches of `musicSeconds`, spread evenly
    /// through the book, each judged on its own quietest moments. `read` is how many stretches could be read; with none, it is false.
    nonisolated static func measureMusic(_ book: Book, folder: URL) -> (music: Bool, read: Int) {
        let duration = book.duration
        guard duration > 0 else { return (false, 0) }
        var votes: [Bool] = []
        for i in 0..<musicStretches {
            let middle = duration * (Double(i) + 0.5) / Double(musicStretches)
            let range = max(0, middle - musicSeconds / 2)...min(duration, middle + musicSeconds / 2)
            // A stretch across two files is read from the file holding more of it.
            guard let part = book.stretches(of: range).max(by: { $0.to - $0.from < $1.to - $1.from }) else { continue }
            let url = folder.appending(path: book.files[part.file].name)
            guard let read = try? readSamples(url, from: part.from, to: part.to), !read.samples.isEmpty else { continue }
            votes.append(Pauses.musicBed(Pauses.find(in: read.samples, rate: read.rate, offset: 0).loudness))
        }
        return (votes.filter { $0 }.count * 2 > votes.count, votes.count)
    }
}
