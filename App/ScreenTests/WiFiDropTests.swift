import Network
import XCTest

/// The page for a computer's browser runs only while its screen is open.
@MainActor final class WiFiDropTests: ScreenTest {
    private func openTheDrop() throws -> (host: String, port: UInt16, code: String) {
        button("Add books").tap()
        button(startingWith: "Any computer, over Wi-Fi").tap()
        let shown = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9.]+:[0-9]+")).firstMatch
        try XCTSkipUnless(shown.waitForExistence(timeout: 10), "This Mac is not on Wi-Fi")
        let parts = shown.label.split(separator: ":")
        let code = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Code '")).firstMatch.label.filter(\.isNumber)
        return (String(parts[0]), UInt16(parts[1])!, code)
    }

    func testAFileStillComingIsNotTakenOnceTheScreenIsClosed() throws {
        launchWithSample()
        let (host, port, code) = try openTheDrop()
        // One that comes whole is answered. It is no book, and that is said.
        let whole = Sending(host, port, code: code, name: "whole.m4b", length: 2000)
        whole.send(2000)
        until("the page answers") { whole.answer.contains("200 OK") && whole.answer.contains("refused:") }

        let half = Sending(host, port, code: code, name: "half.m4b", length: 200_000)
        half.send(100_000)
        see(app.staticTexts["half.m4b"], "the file on its way")
        button("Close").tap()
        until("the browser is sent away") { half.hasEnded }
        XCTAssertEqual(half.answer, "", "nothing was taken")

        // And the page opens again at once.
        see(app.staticTexts["All books"], "the library")
        let again = try openTheDrop()
        let next = Sending(again.host, again.port, code: again.code, name: "next.m4b", length: 2000)
        next.send(2000)
        until("the page answers again") { next.answer.contains("200 OK") }
    }
}

/// One file as a browser sends it, a part at a time.
@MainActor private final class Sending {
    private(set) var answer = "", hasEnded = false
    private let connection: NWConnection

    init(_ host: String, _ port: UInt16, code: String, name: String, length: Int) {
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: .main)
        let head = "PUT /files?name=\(name)&book=&part=1&of=1 HTTP/1.1\r\nHost: \(host)\r\nX-Gleeman-Code: \(code)\r\nContent-Length: \(length)\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .idempotent)
        listen()
    }

    func send(_ count: Int) { connection.send(content: Data(repeating: 7, count: count), completion: .idempotent) }

    private func listen() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, done, error in
            MainActor.assumeIsolated {
                if let data { self.answer += String(decoding: data, as: UTF8.self) }
                if done || error != nil { self.hasEnded = true } else { self.listen() }
            }
        }
    }
}
