import Foundation
import Testing
@testable import GleemanKit

/// Answers with as many bytes as the address says, or never.
private final class ByteServer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let count = Int(url.lastPathComponent), let answer = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
        for _ in 0..<4 { client?.urlProtocol(self, didLoad: Data(count: count / 4)) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite struct LimitedAnswerTests {
    private func session() -> URLSession {
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [ByteServer.self]
        return URLSession(configuration: setup)
    }
    private func ask(_ path: String) -> URLRequest { URLRequest(url: URL(string: "http://test.invalid/\(path)")!) }

    @Test func anAnswerWithinTheLimitComesWhole() async throws {
        #expect(try await session().answer(for: ask("4000"), most: 4000).0.count == 4000)
    }

    @Test func aLargerOneIsAnError() async throws {
        await #expect(throws: URLError.self) { try await session().answer(for: ask("4004"), most: 4000) }
    }

    /// Whenever it is cancelled, it ends, once.
    @Test(.timeLimit(.minutes(1))) func aCancelledOneAlwaysEnds() async {
        let session = session()
        await withTaskGroup(of: Void.self) { group in
            for number in 0..<400 {
                let request = ask(number.isMultiple(of: 2) ? "never" : "4000")
                group.addTask {
                    let task = Task { _ = try? await session.answer(for: request, most: 4000) }
                    for _ in 0..<(number % 7) { await Task.yield() }
                    task.cancel()
                    await task.value
                }
            }
        }
    }
}

@Suite struct LongTitleTests {
    @Test func aTitleOfOddCharactersTakesNoTime() {
        let began = ContinuousClock.now
        _ = BookTitle(String(repeating: "(", count: 20_000))
        #expect(ContinuousClock.now - began < .seconds(1))
        #expect(BookTitle("A " + String(repeating: "long ", count: 200) + "title 2").numbers == ["2"])
    }
}

@Suite struct FarPressTests {
    /// Pressed, moved to another part of the book, and pressed again within five seconds.
    @Test func aPressFarFromTheLastIsAMarkOfItsOwn() async throws {
        let store = MarkStore(folder: try emptyFolder()), book = UUID()
        _ = try await store.press(book: book, place: 9_000, at: midday)
        let far = try await store.press(book: book, place: 100, at: midday.addingTimeInterval(4))
        #expect(far.isNew && far.mark.end == 100)
        #expect(try await store.press(book: book, place: 104, at: midday.addingTimeInterval(8)).isNew == false)
        #expect(try await store.marks(for: book).count == 2)
    }
}
