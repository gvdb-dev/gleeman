import Foundation
import Testing
@testable import GleemanKit

/// A small EPUB of Walden, made for a test. The spine's order is not the files' order, and the contents page is in the spine.
func makeEPUB(locked: Bool = false, chapters: [(file: String, title: String, body: String)]? = nil) throws -> URL {
    let chapters = chapters ?? [
        ("b.xhtml", "Economy", "<h1 id=\"start\">Economy</h1><p>When I wrote the following pages, I lived alone, in the woods. I lived there two years and two months.</p><style>p{color:red}</style><script>var hidden = 1;</script>"),
        ("a.xhtml", "Solitude", "<h1>Solitude</h1><p>This is a delicious evening. Mr. Thoreau walks along the stony shore! Is it cool as well as cloudy?</p><p>The bullfrogs trump to usher in the night&mdash;don&rsquo;t they?</p>"),
    ]
    func page(_ body: String) -> Data { Data("<?xml version=\"1.0\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>Hidden title</title></head><body>\(body)</body></html>".utf8) }
    let items = chapters.enumerated().map { "<item id=\"c\($0.offset)\" href=\"text/\($0.element.file)\" media-type=\"application/xhtml+xml\"/>" }.joined()
    let spine = chapters.indices.map { "<itemref idref=\"c\($0)\"/>" }.joined()
    let opf = "<?xml version=\"1.0\"?><package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\"><manifest><item id=\"nav\" href=\"nav.xhtml\" properties=\"nav\" media-type=\"application/xhtml+xml\"/>\(items)</manifest><spine><itemref idref=\"nav\"/>\(spine)</spine></package>"
    let nav = "<nav><h2>Contents</h2><ol>" + chapters.map { "<li><a href=\"text/\($0.file)\">\($0.title)</a></li>" }.joined() + "</ol></nav>"
    var files: [(name: String, data: Data, stored: Bool)] = [
        ("mimetype", Data("application/epub+zip".utf8), true),
        ("META-INF/container.xml", Data("<?xml version=\"1.0\"?><container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\" version=\"1.0\"><rootfiles><rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>".utf8), false),
        ("OEBPS/content.opf", Data(opf.utf8), false),
        ("OEBPS/nav.xhtml", page(nav), false),
    ]
    files += chapters.map { ("OEBPS/text/\($0.file)", page($0.body), false) }
    if locked {
        files.append(("META-INF/encryption.xml", Data("<encryption xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><EncryptedData xmlns=\"http://www.w3.org/2001/04/xmlenc#\"><CipherData><CipherReference URI=\"OEBPS/text/b.xhtml\"/></CipherData></EncryptedData></encryption>".utf8), false))
    }
    return try makeZip(files)
}

struct BookTextTests {
    @Test func theWordsComeInReadingOrder() throws {
        let text = try BookText(epub: makeEPUB())
        #expect(Array(text.words.prefix(5)) == ["economy", "when", "i", "wrote", "the"])
        let months = try #require(text.words.firstIndex(of: "months")), solitude = try #require(text.words.firstIndex(of: "solitude"))
        #expect(solitude == months + 1)
        #expect(text.words.last == "they" && text.words.contains("dont"))
    }

    @Test func scriptsStylesAndTheContentsPageAreLeftOut() throws {
        let words = try BookText(epub: makeEPUB()).words
        for hidden in ["color", "red", "var", "hidden", "title", "contents"] { #expect(!words.contains(hidden)) }
        #expect(words.filter { $0 == "economy" }.count == 1)
    }

    @Test func aSentenceEndsAtAFullStopQuestionOrExclamationMark() throws {
        let text = try BookText(epub: makeEPUB())
        let all = text.sentences.indices.map { text.string(ofSentence: $0) }
        #expect(all.contains("This is a delicious evening."))
        #expect(all.contains("Mr. Thoreau walks along the stony shore!"))
        #expect(all.contains("Is it cool as well as cloudy?"))
        #expect(all.contains("I lived there two years and two months."))
        #expect(all.last == "The bullfrogs trump to usher in the night\u{2014}don\u{2019}t they?")
        #expect(text.sentences.map(\.count).reduce(0, +) == text.words.count)
    }

    @Test func paragraphsFollowTheBlocksOfTheBook() throws {
        let text = try BookText(epub: makeEPUB())
        #expect(text.paragraphs.count == 5)
        #expect(text.paragraphs.map(\.count) == [1, 2, 1, 3, 1])
    }

    @Test func chaptersAreNamedFromTheContents() throws {
        let text = try BookText(epub: makeEPUB())
        #expect(text.chapters == [.init(title: "Economy", word: 0), .init(title: "Solitude", word: text.words.firstIndex(of: "solitude")!)])
    }

    @Test func aLockedBookSaysSo() throws {
        #expect(throws: BookTextFailure("This book is locked, so Gleeman cannot read its text.")) { try BookText(epub: makeEPUB(locked: true)) }
    }

    @Test func aFileThatIsNotAnEPUBSaysSo() throws {
        let plain = URL.temporaryDirectory.appending(path: "plain-\(UUID().uuidString).epub")
        try Data("Just words.".utf8).write(to: plain)
        #expect(throws: BookTextFailure.self) { try BookText(epub: plain) }
        let zip = try makeZip([("notes.txt", Data("No book here.".utf8), false)])
        #expect(throws: BookTextFailure.self) { try BookText(epub: zip) }
    }

    @Test func aPlainTextHasWordsSentencesAndTheirPlaces() {
        let text = BookText(text: "Simplify, simplify. Our life is frittered away by detail.\nI say, let your affairs be as two or three.")
        #expect(text.sentences.count == 3 && text.paragraphs.count == 2)
        #expect(text.sentence(atWord: 0) == 0 && text.sentence(atWord: 2) == 1 && text.sentence(atWord: text.words.count - 1) == 2)
        #expect(text.sentence(atWord: text.words.count) == nil)
    }

    @Test func aSentenceKnowsWhereItIsInTheText() {
        let text = BookText(text: "Simplify, simplify. Our life is frittered away by detail.\nI say, let your affairs be as two or three.")
        let whole = text.text as NSString
        #expect(whole.substring(with: NSRange(location: text.range(ofSentence: 1).lowerBound, length: text.range(ofSentence: 1).count)) == "Our life is frittered away by detail.")
        #expect(whole.substring(with: NSRange(location: text.range(ofSentence: 2).lowerBound, length: text.range(ofSentence: 2).count)) == "I say, let your affairs be as two or three.")
    }

    @Test func sentencesWidenToWholeParagraphs() {
        let text = BookText(text: "Simplify, simplify. Our life is frittered away by detail.\nI say, let your affairs be as two or three.\nA third paragraph. With two sentences.")
        #expect(text.wholeParagraphs(around: 1...1) == 0...1)
        #expect(text.wholeParagraphs(around: 1...3) == 0...4)
        #expect(text.wholeParagraphs(around: 2...2) == 2...2)
    }

    @Test func aPageFullOfAmpersandsIsReadQuickly() {
        let began = Date.now
        let odd = String(repeating: "& ", count: 150_000) + "Simplify;"
        #expect(Markup.decode(odd).hasSuffix("Simplify;"))
        #expect(Date.now.timeIntervalSince(began) < 5)
    }

    @Test func aBookWithFarMoreTextThanAnyBookIsRefused() throws {
        let page = "<p>" + String(repeating: "Simplify, simplify. ", count: 500) + "</p>"
        let epub = try makeEPUB(chapters: [("one.xhtml", "One", page), ("two.xhtml", "Two", page), ("three.xhtml", "Three", page)])
        #expect(try BookText(epub: epub, most: 100_000).words.count == 3000)
        #expect(throws: BookTextFailure.self) { try BookText(epub: epub, most: 15_000) }
    }

    @Test func aSoftHyphenOrUnseenBreakDoesNotSplitAWord() {
        let text = BookText(text: "An exam\u{00AD}ple of delib\u{200B}erate living.")
        #expect(text.words == ["an", "example", "of", "deliberate", "living"])
    }

    @Test func softHyphensAreLeftOutOfAnEPUBsText() throws {
        let epub = try makeEPUB(chapters: [("one.xhtml", "One", "<p>I wished to live de\u{00AD}lib\u{00AD}er\u{00AD}ate\u{00AD}ly, I say.</p>")])
        let text = try BookText(epub: epub)
        #expect(text.text.trimmingCharacters(in: .newlines) == "I wished to live deliberately, I say.")
        #expect(text.words.contains("deliberately"))
    }

    /// Each note's number copied the whole book so far: a thousand of them took most of a minute.
    @Test func aBookWithThousandsOfNotesIsReadAtOnce() {
        let page = Data(String(repeating: "<p>It\u{2019}s a book of many notes, and this is a line of it that goes on a while.<sup>1</sup> The 4<sup>th</sup>.</p>", count: 4_000).utf8)
        var text = "", length = 0
        let took = ContinuousClock().measure { Markup.read(page, into: &text, length: &length) { _, _ in } }
        #expect(length == text.utf16.count && text.hasSuffix("goes on a while. The 4th.\n"))
        #expect(took < .seconds(10))
    }

    @Test func footnoteNumbersAndFootnotesAreLeftOut() throws {
        let body = "<p>I lived alone<sup><a href=\"#n1\">1</a></sup> in the woods.<a epub:type=\"noteref\" href=\"#n2\">[2]</a> It was the 4<sup>th</sup> of July<sup>*</sup>.</p>"
            + "<aside epub:type=\"footnote\" id=\"n1\"><p>A note nobody reads aloud.</p></aside><p>The next day I began.<a role=\"doc-noteref\" href=\"#n3\">3</a></p>"
        let text = try BookText(epub: makeEPUB(chapters: [("one.xhtml", "One", body)]))
        #expect(text.text.trimmingCharacters(in: .newlines) == "I lived alone in the woods. It was the 4th of July.\nThe next day I began.")
        #expect(text.words == ["i", "lived", "alone", "in", "the", "woods", "it", "was", "the", "4th", "of", "july", "the", "next", "day", "i", "began"])
    }

    @Test func aPasswordLockedFileSaysItIsLocked() throws {
        let folder = URL.temporaryDirectory.appending(path: "locked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Simplify, simplify.".utf8).write(to: folder.appending(path: "page.txt"))
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", "-P", "walden", "locked.epub", "page.txt"]
        try zip.run()
        zip.waitUntilExit()
        #expect(throws: BookTextFailure("This book is locked, so Gleeman cannot read its text.")) { try BookText(epub: folder.appending(path: "locked.epub")) }
    }
}
