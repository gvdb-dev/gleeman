import Foundation
import GleemanKit

/// Keeps each book's story (its people, scenes, links and whether to show Cast) beside its heard words, as `story.json`.
/// A story is made again when 2,000 or more words have been heard since it was made, when a chapter has been heard to its end,
/// or when there are fewer words than it was made from (they were taken away and are being made again).
/// The making is slow on a whole book, so it runs off the main thread, at most once at a time for a book: asked again while it runs,
/// it runs once more after. Like the making of the words, it waits while the battery is low or the phone is hot.
/// The log says how much was made and how long it took, never any words or names.
@MainActor final class StoryService {
    static let shared = StoryService()

    /// How many more heard words make a story worth making again.
    static let newWords = 2000

    /// The making in hand for each book, and the books asked for again while it runs.
    private var work: [UUID: Task<Void, Never>] = [:]
    private var again: Set<UUID> = []
    /// The chapters heard to their end when each book's story was last made, while the app has been running.
    private var doneSeen: [UUID: Set<Int>] = [:]
    /// True once the name model is on this phone.
    private var namesReady = false

    /// Makes the book's story again if enough has been heard since it was last made. Asked while the book's story is being
    /// made, it is made once more after; either way this returns when the making it asked for is over.
    func rebuild(_ model: Model, _ book: Book) async {
        let id = book.id
        if let running = work[id] {
            again.insert(id)
            await running.value
            return
        }
        let task = Task {
            repeat {
                again.remove(id)
                guard let fresh = await model.library.book(id) else { break }
                await once(model, fresh)
            } while again.contains(id)
            work[id] = nil
        }
        work[id] = task
        await task.value
    }

    /// Waits until no story is being made, which is at once when none is.
    func settled() async {
        while let next = work.values.first { await next.value }
    }

    private func once(_ model: Model, _ book: Book) async {
        // The same rule as the making of the words: a whole book's story is half a minute of work.
        if let why = model.readAlong.waiting(for: book) {
            await model.log.write("story waits", ["why": why])
            return
        }
        let folder = model.library.folder(for: book.id)
        let heardURL = folder.appending(path: HeardWords.fileName), storyURL = folder.appending(path: Story.fileName)
        let (heard, old) = await Task.detached { (HeardWords.read(heardURL), Story.read(storyURL)) }.value
        guard let heard, !heard.words.isEmpty else { return }
        // The first look at a book since the app started takes the chapters done as already in its story, if it has one.
        let seen = doneSeen[book.id] ?? (old == nil ? [] : heard.done)
        doneSeen[book.id] = seen
        let chapterDone = !heard.done.subtracting(seen).isEmpty
        let madeFrom = old?.madeFrom ?? 0
        // A story made the old way, without the spelling of each mention, is made again.
        let older = (old?.version ?? Story.currentVersion) < Story.currentVersion
        guard heard.words.count - madeFrom >= Self.newWords || heard.words.count < madeFrom || chapterDone || older else { return }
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
        // Measured until a measure gives a verdict, then kept.
        let music = await Task.detached { () -> (music: Bool, measured: Bool, read: Int?) in
            var read: Int?
            let kept = MusicMeasure.kept(old: old) {
                let votes = MusicMeasure.votes(book, folder: folder)
                read = votes.count
                return MusicMeasure.verdict(votes)
            }
            return (kept.music, kept.measured, read)
        }.value
        if let read = music.read {
            if music.measured {
                await model.log.write("music measured", ["music": String(music.music), "stretches read": String(read)])
            } else {
                await model.log.write("music not measured", ["why": "audio could not be read", "stretches read": String(read), "needed": String(MusicMeasure.fewest)])
            }
        }
        let chapters = book.chapters, words = heard.words, lined = epub
        let made: Result<(story: Story, spellings: Bool), Error> = await Task.detached {
            var hits = StoryNames.hits(in: StoryNames.lines(words)), spellings = false
            if let lined, let text = try? BookText(epub: lined.url) {
                hits = correctSpellings(hits, text: text, map: lined.map)
                spellings = true
            }
            let story = Story.build(words: words, hits: hits, chapters: chapters, music: music.music, musicMeasured: music.measured)
            do {
                try story.write(to: storyURL)
                return .success((story, spellings))
            } catch {
                return .failure(error)
            }
        }.value
        switch made {
        case .success(let (story, spellings)):
            doneSeen[book.id] = heard.done
            model.storyMade(book.id, kind: story.kind)
            if epub != nil, !spellings { await model.log.write("spellings skipped", ["why": "the EPUB could not be read"]) }
            await model.log.write("story made", ["words": String(story.madeFrom), "people": String(story.people.count), "scenes": String(story.scenes.count),
                                                 "links": String(story.links.count), "kind": story.kind.rawValue, "music": String(story.music),
                                                 "epub spellings": String(spellings), "took": String(format: "%.1f", Date.now.timeIntervalSince(began))])
        case .failure(let error):
            await model.log.write("story failed", ["why": "\(error)"])
        }
    }
}
