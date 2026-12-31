import Foundation
import GleemanKit
import Synchronization
import UIKit

/// Keeps each book's story (its people, scenes, links and whether to show Cast) beside its heard words, as `story.json`.
/// While a book's words are being made, a piece at a time, its story is made again for 2,000 new words or a chapter heard to its
/// end, counted only inside what was listened to, and at most every 10 minutes. When the making ends or pauses, or the words come
/// from a Mac, it is made again for any new words. A story with fewer words than it was made from (they were taken away and are
/// being made again), or made the old way, is made again too. See `StoryRebuild`.
/// The making is slow on a whole book, so it runs off the main thread, at most once at a time for a book: asked again while it runs,
/// it runs once more after. With the app away it rests longer than it works (see `StoryWork`).
/// Like the making of the words, it waits while the battery is low or the phone is hot.
/// The log says how much was made and how long it took, never any words or names.
@MainActor final class StoryService {
    static let shared = StoryService()

    /// The making in hand for each book, and why each book was asked for again while it runs.
    private var work: [UUID: Task<Void, Never>] = [:]
    private var again: [UUID: StoryRebuild.Ask] = [:]
    /// The chapters heard to their end when each book's story was last made, while the app has been running.
    private var doneSeen: [UUID: Set<Int>] = [:]
    /// When each book's story was last made, while the app has been running.
    private var lastMade: [UUID: Date] = [:]
    /// The books whose story waits for the battery, the heat or the name model.
    private var waits: [UUID: Task<Void, Never>] = [:]
    /// The making under way or asked for last: a whole book takes a lot of memory, so there is one at a time, whichever book it is for.
    private var line: Task<Void, Never>?
    /// Looking for the people in the books listened to while maps were off.
    private var catchingUp: Task<Void, Never>?
    /// True once the name model is on this phone.
    private var namesReady = false
    /// Whether the app is away, behind a locked screen or another app, where iOS ends one that works too hard for a minute.
    private nonisolated static let away = Atomic(false)

    private init() {
        for (name, isAway) in [(UIApplication.didEnterBackgroundNotification, true), (UIApplication.willEnterForegroundNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in Self.away.store(isAway, ordering: .relaxed) }
        }
        Self.away.store(UIApplication.shared.applicationState == .background, ordering: .relaxed)
    }

    /// Asks for the book's story to be made again, if it is due (see `StoryRebuild`). Asked while the book's story is being
    /// made, it is looked at once more after. The making is in hand when this returns: the task it gives ends when it is over.
    @discardableResult func ask(_ model: Model, _ book: Book, _ why: StoryRebuild.Ask) -> Task<Void, Never> {
        let id = book.id
        if let running = work[id] {
            again[id] = max(again[id] ?? why, why)
            return running
        }
        let task = Task {
            var next: StoryRebuild.Ask? = why
            while let now = next {
                again[id] = nil
                guard let fresh = await model.library.book(id) else { break }
                await alone { await self.once(model, fresh, now) }
                next = again[id]
            }
            again[id] = nil
            work[id] = nil
        }
        work[id] = task
        return task
    }

    /// A book with words and no story, or one made the old way, gets its story when it is opened: its words may have been finished
    /// by a Gleeman from before stories, and nothing else would ask.
    func opened(_ model: Model, _ book: Book) {
        let folder = model.library.folder(for: book.id), behind = Settings.bookMaps && Settings.mapsBehind.contains(book.id)
        Task {
            let due = await Task.detached {
                guard FileManager.default.fileExists(atPath: folder.appending(path: HeardWords.fileName).path) else { return false }
                return (Story.read(folder.appending(path: Story.fileName))?.version ?? 0) < Story.currentVersion
            }.value
            if due || behind { ask(model, book, .ended) }
        }
    }

    /// Does this when everything asked for before it is done.
    private func alone(_ make: @escaping @MainActor () async -> Void) async {
        let before = line
        let mine = Task {
            await before?.value
            await make()
        }
        line = mine
        await mine.value
    }

    /// Book maps were turned on: the people in what was heard while they were off are looked for, the open book first, then one
    /// book after another. A low battery or a hot phone holds up the rest. One whose audio is not here, or that was not reached, is
    /// made when it is next opened; one that was removed stays on the list for when it comes back.
    func catchUp(_ model: Model) {
        guard catchingUp == nil else { return }
        catchingUp = Task {
            let open = model.player.book?.id
            for id in Settings.mapsBehind.sorted(by: { $0 == open && $1 != open }) {
                guard let book = await model.library.book(id) else { continue }
                while Settings.bookMaps, model.library.hasAudio(book), model.readAlong.waiting(for: book, listening: false) != nil { try? await Task.sleep(for: .seconds(300)) }
                guard Settings.bookMaps else { break }
                if model.library.hasAudio(book) { await rebuild(model, book, .ended) }
            }
            catchingUp = nil
        }
    }

    /// Asks again in a while for a story that had to wait.
    private func later(_ model: Model, _ id: UUID, _ why: StoryRebuild.Ask) {
        guard waits[id] == nil else { return }
        waits[id] = Task {
            try? await Task.sleep(for: .seconds(300))
            waits[id] = nil
            if let book = await model.library.book(id) { ask(model, book, why) }
        }
    }

    /// Asks for the book's story, and returns when the making it asked for is over.
    func rebuild(_ model: Model, _ book: Book, _ why: StoryRebuild.Ask) async {
        await ask(model, book, why).value
    }

    /// Waits until no story is being made, which is at once when none is.
    func settled() async {
        while let next = work.values.first { await next.value }
    }

    /// What a look at a book's files found: its words, its old story, and what is new since that story was made.
    private struct Look: Sendable {
        var heard: HeardWords
        var old: Story?
        var seen: Set<Int>
        var newListened: Int
        var doneListened: Bool
        var newAll: Int
        var doneAny: Bool
    }

    private func once(_ model: Model, _ book: Book, _ why: StoryRebuild.Ask) async {
        // The same rule as the making of the words: a whole book's story is half a minute of work.
        let ask = why
        let maps = Settings.bookMaps
        if !maps {
            Settings.mapsBehind.insert(book.id)
            // Only the music is measured, once for each book, as Previously goes by it.
            guard why == .ended else { return }
            let url = model.library.folder(for: book.id).appending(path: Story.fileName)
            if await Task.detached(operation: { Story.read(url)?.musicMeasured == true }).value { return }
        }
        if let why = model.readAlong.waiting(for: book, listening: false) {
            await model.log.write("story waits", ["why": why])
            later(model, book.id, ask)
            return
        }
        let folder = model.library.folder(for: book.id)
        let heardURL = folder.appending(path: HeardWords.fileName), storyURL = folder.appending(path: Story.fileName)
        let listenedURL = folder.appending(path: Listened.fileName)
        guard maps else { return await measureOnly(model, book, folder: folder, storyURL: storyURL) }
        let seenBefore = doneSeen[book.id], chapters = book.chapters, duration = book.duration
        // The words being made are held in memory and written now and then: those are the newest. Else the file, after any write in hand.
        let memory = WordsFromAudio.shared.held(book.id)
        if memory == nil { await WordsFromAudio.shared.flush(model, book.id) }
        let look: Look? = await Task.detached {
            guard let heard = memory ?? HeardWords.read(heardURL), !heard.words.isEmpty else { return nil }
            let old = Story.read(storyURL)
            let listened = (Listened.read(listenedURL) ?? Listened()).stretches
            // The first look at a book since the app started takes the chapters done as already in its story, if it has one.
            let seen = seenBefore ?? (old == nil ? [] : heard.done)
            let newly = heard.done.subtracting(seen)
            // With no story yet, every word is new.
            let madeOver = old == nil ? [] : old?.madeOver, madeFrom = old?.madeFrom ?? 0
            return Look(heard: heard, old: old, seen: seen,
                        newListened: StoryRebuild.newWords(heard.words, madeOver: madeOver, madeFrom: madeFrom, inside: listened),
                        doneListened: StoryRebuild.chapterDone(newly, chapters: chapters, duration: duration, inside: listened),
                        newAll: StoryRebuild.newWords(heard.words, madeOver: madeOver, madeFrom: madeFrom),
                        doneAny: StoryRebuild.chapterDone(newly, chapters: chapters, duration: duration, inside: nil))
        }.value
        guard let look else { Settings.mapsBehind.remove(book.id); return }
        let heard = look.heard, old = look.old
        doneSeen[book.id] = look.seen
        let madeFrom = old?.madeFrom ?? 0
        // A story made the old way, without the spelling of each mention, is made again.
        let older = (old?.version ?? Story.currentVersion) < Story.currentVersion
        let since = lastMade[book.id].map { Date.now.timeIntervalSince($0) }
        guard StoryRebuild.due(why, sinceLast: since, newListened: look.newListened, doneListened: look.doneListened, newAll: look.newAll,
                               doneAny: look.doneAny, fewer: heard.words.count < madeFrom, older: older) else {
            // Nothing new at all since its people were last looked for.
            if why == .ended { Settings.mapsBehind.remove(book.id) }
            return
        }
        if !namesReady { namesReady = await prepareNames() }
        guard namesReady else {
            await model.log.write("story waits", ["why": "name model not ready"])
            later(model, book.id, why)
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
        // Maps were turned off meanwhile: only the music is kept.
        guard Settings.bookMaps else {
            Settings.mapsBehind.insert(book.id)
            if let failed = await Task.detached(operation: { Self.keep(music.music, measured: music.measured, old: old, at: storyURL) }).value {
                await model.log.write("music not kept", ["why": failed])
            }
            return
        }
        let words = heard.words, lined = epub, edited = model.library.map(for: book.id)
        let work = await StoryWork.run(mayRest: { Self.away.load(ordering: .relaxed) }) { () -> (Story, Bool, [String: String]) in
            var hits = StoryNames.hits(in: StoryNames.lines(words)), spellings = false, changed: [String: String] = [:]
            if let lined, let text = try? BookText(epub: lined.url) {
                let heardAs = hits
                hits = correctSpellings(hits, text: text, map: lined.map)
                changed = respellings(heardAs, hits)
                spellings = true
            }
            var story = Story.build(words: words, hits: hits, chapters: chapters, music: music.music, musicMeasured: music.measured)
            story.madeOver = heard.made(chapters: chapters, duration: duration)
            return (story, spellings, changed)
        }
        let (story, spellings, changed) = work.made
        // Fixes made on a map of the old kind go to who they were made on, before that map goes. Those made on a map from elsewhere
        // are by its names, which stay as they are.
        if older, let was = old?.people, await Task.detached(operation: { !MapDoor(book, folder: folder, map: edited).isMade }).value {
            let moves = await Task.detached {
                switch SavedFile.read(CastEdits.self, from: edited) {
                case .kept(let edits): edits.carried(from: was, to: story.people) != edits
                case .missing: false
                case .unreadable: true
                }
            }.value
            if moves {
                let kept = await CastLoad.change(model, book, ownOnly: true) { $0 = $0.carried(from: was, to: story.people) }
                await model.log.write("map fixes carried", ["kept": String(kept)])
                // The old map stays, and with it who they were made on, until this can be done.
                guard kept else { return }
            }
        }
        let made = await Task.detached { Result { try story.write(to: storyURL) } }.value
        switch made {
        case .success:
            doneSeen[book.id] = heard.done
            lastMade[book.id] = .now
            let wasBehind = Settings.mapsBehind.contains(book.id)
            if wasBehind { Settings.mapsBehind.remove(book.id) }
            // With a map from the Mac the people show whatever the phone's own rule says.
            let door = MapDoor(book, in: model.library)
            model.storyMade(book.id, kind: await Task.detached { door.kind }.value ?? story.kind)
            // What the listener kept goes with a name to its spelling in the book.
            if !changed.isEmpty {
                await MapPlaces.shared.respelled(changed, folder: folder)
                let url = model.library.map(for: book.id)
                let moves = await Task.detached { let edits = CastEdits.read(url); return edits.following(changed, people: story.people) != edits }.value
                if moves { await CastLoad.change(model, book, ownOnly: true) { $0 = $0.following(changed, people: story.people) } }
            }
            if epub != nil, !spellings { await model.log.write("spellings skipped", ["why": "the EPUB could not be read"]) }
            await model.log.write("story made", ["why": why == .ended ? "making ended" : "words made", "words": String(story.madeFrom), "people": String(story.people.count), "scenes": String(story.scenes.count),
                                                 "links": String(story.links.count), "kind": story.kind.rawValue, "music": String(story.music),
                                                 "epub spellings": String(spellings), "took": String(format: "%.1f", Date.now.timeIntervalSince(began)),
                                                 "worked": String(format: "%.1f", work.worked), "rested": String(format: "%.1f", work.rested)])
            // What shows the book was made before its people were found.
            if wasBehind || older { model.mapsUsed += 1 }
            if wasBehind {
                if let open = model.player.book, open.id == book.id { await model.comeback.prepare(model, open, again: true) }
            }
        case .failure(let error):
            await model.log.write("story failed", ["why": "\(error)"])
        }
    }

    /// With maps off: whether music plays under the voice, where that is not known yet. The people already found are left as they are.
    private func measureOnly(_ model: Model, _ book: Book, folder: URL, storyURL: URL) async {
        let failed = await Task.detached { () -> String? in
            let old = Story.read(storyURL)
            guard old?.musicMeasured != true else { return nil }
            let found = MusicMeasure.kept(old: old) { MusicMeasure.verdict(MusicMeasure.votes(book, folder: folder)) }
            return Self.keep(found.music, measured: found.measured, old: old, at: storyURL)
        }.value
        if let failed { await model.log.write("music not kept", ["why": failed]) }
    }

    /// Writes what was measured, where it is new. Why it could not be, or nil.
    private nonisolated static func keep(_ music: Bool, measured: Bool, old: Story?, at url: URL) -> String? {
        do { try Story.keepingMusic(old: old, music: music, measured: measured)?.write(to: url); return nil } catch { return "\(error)" }
    }
}
