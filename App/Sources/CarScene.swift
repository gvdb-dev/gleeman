import CarPlay
import GleemanKit
import UIKit

/// Gleeman in the car. Apple draws the screens; this fills them.
@MainActor final class CarScene: UIResponder, CPTemplateApplicationSceneDelegate, CPNowPlayingTemplateObserver {
    private var interface: CPInterfaceController?
    private let continuing = CPListTemplate(title: "Continue", sections: [])
    private let library = CPListTemplate(title: "Library", sections: [])
    private var chapters: CPListTemplate?
    /// The covers as the car shows them, each drawn once, and the rows that wait for theirs.
    private var pictures: [UUID: (title: String, picture: UIImage)] = [:]
    private var picturesOf = 0
    private var waiting: [(item: CPListItem, book: Book)] = []
    private var drawing: Task<Void, Never>?
    /// Whether Now Playing has been shown since the car connected.
    private var shown = false

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interface: CPInterfaceController) {
        self.interface = interface
        continuing.tabImage = UIImage(systemName: "play.circle.fill")
        library.tabImage = UIImage(systemName: "books.vertical.fill")
        let now = CPNowPlayingTemplate.shared
        now.add(self)
        now.isUpNextButtonEnabled = true
        now.upNextTitle = "Chapters"
        fill()
        watchBooks()
        watchPlaying()
        shown = false
        interface.setRootTemplate(CPTabBarTemplate(templates: [continuing, library]), animated: false) { [weak self] _, _ in self?.openOnTheBook() }
        BookPlayer.carConnected(true)
        Task { await Model.shared?.log.write("car connected") }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interface: CPInterfaceController) {
        CPNowPlayingTemplate.shared.remove(self)
        self.interface = nil
        chapters = nil
        drawing?.cancel()
        waiting = []
        pictures = [:]
        BookPlayer.carConnected(false)
        Task { await Model.shared?.log.write("car disconnected") }
    }

    /// Plugging in while a book is open goes straight to it. The book may be opened a moment after the car connects.
    private func openOnTheBook() {
        guard !shown, interface?.rootTemplate != nil, Model.shared?.player.book != nil else { return }
        showNowPlaying()
    }

    /// Fills the screens again whenever the books they show change.
    private func watchBooks() {
        guard interface != nil, let model = Model.shared else { return }
        withObservationTracking {
            _ = (model.books, model.away, model.progress, model.player.book?.id)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.fill()
                self?.openOnTheBook()
                self?.watchBooks()
            }
        }
    }

    /// A new chapter, a mark, the speed or the timer change only what is about the open book, not the whole library.
    private func watchPlaying() {
        guard interface != nil, let model = Model.shared else { return }
        withObservationTracking {
            _ = (model.openMarks, model.player.chapterNow, model.player.speed, model.player.sleepLength)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.interface != nil else { return }
                self.fillContinuing(model)
                self.fillPlaying(model)
                self.draw(model)
                self.watchPlaying()
            }
        }
    }

    private func fill() {
        guard let model = Model.shared else { return }
        let books = carBooks(model.books, away: model.away), none = books.isEmpty && !model.books.isEmpty
        for list in [continuing, library] {
            list.emptyViewTitleVariants = [none ? "No books on this iPhone" : "No books yet"]
            list.emptyViewSubtitleVariants = [none ? "Fetch books on your iPhone first." : "Add books on your iPhone."]
        }
        fillContinuing(model)
        let most = CPListTemplate.maximumItemCount
        library.updateSections([CPListSection(items: shelf(books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }).prefix(most).map { item in
            switch item {
            case .book(let book): return row(book, line: carLibraryLine(item), model)
            case .series(let series):
                let row = CPListItem(text: series.name, detailText: carLibraryLine(item), image: picture(series.top, model), accessoryImage: nil, accessoryType: .disclosureIndicator)
                if row.image == nil { waiting.append((row, series.top)) }
                row.handler = { [weak self] _, done in
                    self?.show(series)
                    done()
                }
                return row
            }
        })])
        fillPlaying(model)
        draw(model)
    }

    private func fillPlaying(_ model: Model) {
        if let chapters, let book = model.player.book { chapters.updateSections([chapterSection(book, model)]) }
        buttons(model)
    }

    private func fillContinuing(_ model: Model) {
        let books = carBooks(model.books, away: model.away)
        continuing.updateSections([CPListSection(items: inProgress(books).prefix(CPListTemplate.maximumItemCount).map { book in
            let item = row(book, line: continueLine(book, place: model.seconds(into: book), speed: model.speed(of: book)), model)
            item.playbackProgress = model.fraction(of: book)
            return item
        })])
    }

    /// Draws the covers that rows wait for, one at a time, so that a large library does not hold up the phone.
    private func draw(_ model: Model) {
        drawing?.cancel()
        waiting.removeAll { $0.item.image != nil }
        guard !waiting.isEmpty else { return }
        drawing = Task { [weak self] in
            while let self, !Task.isCancelled, !self.waiting.isEmpty {
                let next = self.waiting.removeFirst()
                next.item.setImage(self.picture(next.book, model) ?? self.drawn(next.book, model))
                await Task.yield()
            }
        }
    }

    private func row(_ book: Book, line: String, _ model: Model) -> CPListItem {
        let item = CPListItem(text: book.title, detailText: line, image: picture(book, model), accessoryImage: nil, accessoryType: .none)
        if item.image == nil { waiting.append((item, book)) }
        item.isPlaying = model.player.book?.id == book.id && model.player.isPlaying
        item.handler = { [weak self] _, done in
            Task { @MainActor in
                if carStarts(chosen: book.id, open: model.player.book?.id) { await model.play(book) }
                self?.showNowPlaying()
                done()
            }
        }
        return item
    }

    /// The picture of a book's cover, if it has been drawn.
    private func picture(_ book: Book, _ model: Model) -> UIImage? {
        if picturesOf != model.coversChanged {
            picturesOf = model.coversChanged
            pictures = [:]
        }
        return pictures[book.id].flatMap { $0.title == book.title ? $0.picture : nil }
    }

    /// The cover, filling a square. A book without one gets a plain cover in its own colour with its title.
    private func drawn(_ book: Book, _ model: Model) -> UIImage {
        let size = CPListItem.maximumImageSize
        let cover = model.cover(for: book, .row)
        let picture = UIGraphicsImageRenderer(size: size).image { context in
            if let cover, cover.size.width > 0, cover.size.height > 0 {
                let scale = max(size.width / cover.size.width, size.height / cover.size.height)
                let fitted = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
                cover.draw(in: CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height))
            } else {
                let ink = Look.ink(for: book.title)
                UIColor(red: ink.0, green: ink.1, blue: ink.2, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let serif = UIFont.systemFont(ofSize: size.height * 0.15, weight: .semibold).fontDescriptor.withDesign(.serif)
                let font = serif.map { UIFont(descriptor: $0, size: 0) } ?? .systemFont(ofSize: size.height * 0.15, weight: .semibold)
                let inset = size.width * 0.1
                (book.title as NSString).draw(in: CGRect(x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset * 2),
                                              withAttributes: [.font: font, .foregroundColor: UIColor.white])
            }
        }
        pictures[book.id] = (book.title, picture)
        return picture
    }

    private func show(_ series: Series) {
        guard let model = Model.shared else { return }
        let list = CPListTemplate(title: series.name, sections: [CPListSection(items: series.books.map { book in
            row(book, line: book.seriesNumber.map { "Book \(numberWords($0))" } ?? book.author, model)
        })])
        interface?.pushTemplate(list, animated: true, completion: nil)
        draw(model)
    }

    private func showNowPlaying() {
        shown = true
        guard let interface, interface.topTemplate !== CPNowPlayingTemplate.shared else { return }
        if interface.templates.contains(where: { $0 === CPNowPlayingTemplate.shared }) {
            interface.pop(to: CPNowPlayingTemplate.shared, animated: true, completion: nil)
        } else {
            interface.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
        }
    }

    /// Mark, speed and the sleep timer, above the timeline.
    private func buttons(_ model: Model) {
        let player = model.player
        let mark = CPNowPlayingImageButton(image: UIImage(systemName: "bookmark.fill")!) { _ in
            Task { @MainActor in await model.marking.mark(from: .car, pressed: .now) }
        }
        // Apple's own speed button reads 0× while paused, so the speed is drawn here.
        let speed = CPNowPlayingImageButton(image: words(Words.speed(player.speed))) { _ in
            player.setSpeed(nextCarSpeed(after: player.speed), forAllBooks: false)
        }
        let asleep = player.sleepLength != nil
        let sleep = CPNowPlayingImageButton(image: UIImage(systemName: asleep ? "moon.zzz.fill" : "moon")!) { _ in
            if player.sleepLength == nil { player.sleep(.minutes(Settings.sleepDefault)) } else { player.turnSleepOff() }
        }
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([mark, speed, sleep])
    }

    /// A few characters as a picture, for a button that can only hold one.
    private func words(_ text: String) -> UIImage {
        let size = CPNowPlayingButtonMaximumImageSize
        let font = UIFont.systemFont(ofSize: size.height * 0.62, weight: .semibold)
        let drawn = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white])
        let fits = drawn.size()
        return UIGraphicsImageRenderer(size: size).image { _ in
            drawn.draw(at: CGPoint(x: (size.width - fits.width) / 2, y: (size.height - fits.height) / 2))
        }.withRenderingMode(.alwaysTemplate)
    }

    private func chapterSection(_ book: Book, _ model: Model) -> CPListSection {
        let now = model.player.chapter
        return CPListSection(items: chapterRows(book, marksPressedAt: model.openMarks.map(\.pressed)).enumerated().map { index, chapter in
            let marks = chapter.marks == 0 ? "" : chapter.marks == 1 ? " · 1 mark" : " · \(chapter.marks) marks"
            let item = CPListItem(text: chapter.title, detailText: lengthWords(chapter.length) + marks)
            item.isPlaying = index == now
            item.playingIndicatorLocation = .leading
            item.handler = { [weak self] _, done in
                model.player.seek(to: chapter.start, why: "car chapter list")
                self?.interface?.popTemplate(animated: true, completion: nil)
                done()
            }
            return item
        })
    }

    nonisolated func nowPlayingTemplateUpNextButtonTapped(_ template: CPNowPlayingTemplate) {
        Task { @MainActor in
            guard let model = Model.shared, let book = model.player.book, let interface else { return }
            let list = CPListTemplate(title: "Chapters", sections: [chapterSection(book, model)])
            chapters = list
            interface.pushTemplate(list, animated: true, completion: nil)
        }
    }
}
