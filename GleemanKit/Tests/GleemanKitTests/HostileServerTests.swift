import Foundation
import os
import Testing
@testable import GleemanKit

/// Answers without a network: as many pieces of a mebibyte as the address asks for.
private final class Pieces: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private var stopped = false
    override func startLoading() {
        if request.url!.host() == "sends-on" {
            let to = URLRequest(url: URL(string: "http://elsewhere/1")!)
            client?.urlProtocol(self, wasRedirectedTo: to, redirectResponse: HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil, headerFields: ["Location": "http://elsewhere/1"])!)
            return
        }
        let url = request.url!, count = Int(url.lastPathComponent)!
        let says = url.host() == "says" ? ["Content-Length": String(count << 20)] : [:]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: says)!, cacheStoragePolicy: .notAllowed)
        for _ in 0..<count where !stopped { client?.urlProtocol(self, didLoad: Data(count: 1 << 20)) }
        if !stopped { client?.urlProtocolDidFinishLoading(self) }
    }
    override func stopLoading() { stopped = true }
    static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [Pieces.self]
        return URLSession(configuration: setup)
    }()
}

/// Counts the redirects it is asked about.
private final class Asked: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let count = OSAllocatedUnfairLock(initialState: 0)
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        count.withLock { $0 += 1 }
        return request
    }
}

struct HostileServerTests {
    /// The session says whether a sign-in may follow to another place. An answer with a limit must not go past that.
    @Test func theSessionIsStillAskedAboutRedirects() async throws {
        let asked = Asked(), session = URLSession(configuration: Pieces.session.configuration, delegate: asked, delegateQueue: nil)
        let (data, _) = try await session.answer(for: URLRequest(url: URL(string: "http://sends-on/1")!))
        #expect(data.count == 1 << 20 && asked.count.withLock { $0 } == 1)
    }

    @Test func anAnswerWithinTheLimitComesWhole() async throws {
        let (data, answer) = try await Pieces.session.answer(for: URLRequest(url: URL(string: "http://quiet/3")!), most: 4 << 20)
        #expect(data.count == 3 << 20 && (answer as? HTTPURLResponse)?.statusCode == 200)
    }

    /// Whether the server says how much it sends or not.
    @Test(arguments: ["says", "quiet"]) func anAnswerWithoutEndIsLetGo(host: String) async {
        await #expect { try await Pieces.session.answer(for: URLRequest(url: URL(string: "http://\(host)/40")!), most: 4 << 20) } throws: { ($0 as? URLError)?.code == .dataLengthExceedsMaximum }
    }

    @Test func oneThatIsNoLongerWantedStops() async {
        let work = Task { try await Pieces.session.answer(for: URLRequest(url: URL(string: "http://quiet/40")!)) }
        work.cancel()
        await #expect(throws: (any Error).self) { try await work.value }
    }

    /// An address is made by putting the path behind the server's own, so a path that does not begin with "/" could name another server.
    @Test(arguments: [("/api/items/1/file/2", "/api/items/1/file/2"), ("@elsewhere.example/a", "/@elsewhere.example/a"), (".elsewhere.example/a", "/.elsewhere.example/a"),
                      ("http://elsewhere.example/a", "/http://elsewhere.example/a"), ("api/items/1", "/api/items/1")])
    func aFileIsOnTheServerThatListsIt(said: String, kept: String) throws {
        let item = try JSONSerialization.data(withJSONObject: ["id": "1", "media": ["metadata": ["title": "T"], "tracks": [["index": 1, "duration": 1, "contentUrl": said, "metadata": ["filename": "x.mp3"]]]]])
        let path = try #require(try Shelf.book(inItem: item).files.first?.path)
        #expect(path == kept)
        #expect(URL(string: "http://home.example:13378" + path)?.host() == "home.example")
    }

    @Test func aHugePictureBesideThePartsIsLeft() async throws {
        let folder = try emptyFolder(), library = try Library(folder: try emptyFolder())
        let parts = ["01.mp3", "02.mp3"].map { folder.appending(path: $0) }
        for (index, url) in parts.enumerated() { try Data("part \(index)".utf8).write(to: url) }
        FileManager.default.createFile(atPath: folder.appending(path: "cover.jpg").path, contents: nil)
        let huge = try FileHandle(forWritingTo: folder.appending(path: "cover.jpg"))
        try huge.truncate(atOffset: 60 << 20)
        try huge.close()
        try Data("small".utf8).write(to: folder.appending(path: "folder.jpg"))
        let book = try await Importer(library: library, reader: FakeReader()).add(together: parts, move: false)
        #expect(try Data(contentsOf: library.folder(for: book.id).appending(path: "cover.jpg")) == Data("small".utf8))
    }
}
