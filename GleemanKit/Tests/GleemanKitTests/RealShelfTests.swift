import Foundation
import Testing
@testable import GleemanKit

/// The same against a real Audiobookshelf, when there is one to try: started with ACCESS_TOKEN_EXPIRY=3, a user "tester" and one book.
/// SHELF_URL=http://127.0.0.1:13381 SHELF_PASSWORD=... swift test --filter RealShelfTests
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["SHELF_URL"] != nil))
struct RealShelfTests {
    private final class Kept { var pass: ShelfPass?; var renewals = 0 }

    @Test func placesAndFilesGoOnAfterThePassRunsOut() async throws {
        let said = ProcessInfo.processInfo.environment
        let base = try #require(URL(string: said["SHELF_URL"] ?? "")), id = UUID(), kept = Kept()
        func request(_ method: String, _ path: String, _ access: String?, _ body: [String: Any]? = nil) -> URLRequest {
            var request = URLRequest(url: URL(string: base.absoluteString + path)!)
            request.httpMethod = method
            if let access { request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization") }
            if let body {
                request.httpBody = try? JSONSerialization.data(withJSONObject: body)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            return request
        }
        let send: @Sendable (URLRequest) async -> SignIns.Answer? = { request in
            guard let (data, answer) = try? await URLSession.shared.data(for: request) else { return nil }
            return (data, (answer as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let signIns = SignIns(read: { _ in kept.pass }, write: { new, _ in kept.pass = new; kept.renewals += 1 }, send: send)

        var signIn = request("POST", "/login", nil, ["username": "tester", "password": said["SHELF_PASSWORD"] ?? ""])
        signIn.setValue("true", forHTTPHeaderField: "x-return-tokens")
        let signedIn = try Shelf.signIn(#require(await send(signIn)).data), first = signedIn.pass
        kept.pass = first
        #expect(first.renewal != nil)
        let library = try #require(signedIn.library)
        let listed = try #require(await signIns.ask(id, at: base) { request("GET", "/api/libraries/\(library)/items?limit=0&minified=1", $0) })
        let item = try #require(try Shelf.books(inList: listed.data).first?.id)

        func status(_ method: String, _ path: String, at seconds: Int? = nil) async throws -> Int? {
            let body = seconds.map { ["currentTime": $0, "duration": 900, "progress": Double($0) / 900] as [String: Any] }
            return try await signIns.ask(id, at: base) { request(method, path, $0, body) }?.status
        }
        for round in 1...3 {
            try await Task.sleep(for: .seconds(4))
            async let place = status("PATCH", "/api/me/progress/\(item)", at: 60 * round)
            async let me = status("GET", "/api/me")
            async let book = status("GET", "/api/items/\(item)?expanded=1")
            #expect(try await [place, me, book] == [200, 200, 200])
            #expect(kept.renewals == round, "one renewal for all three")
        }
        let me = try #require(await signIns.ask(id, at: base) { request("GET", "/api/me", $0) })
        #expect(try Shelf.places(inSignIn: me.data)[item]?.seconds == 180)

        try await Task.sleep(for: .seconds(4))
        let answer = try #require(await signIns.ask(id, at: base) { request("GET", "/api/items/\(item)?expanded=1", $0) })
        let file = try #require(try Shelf.book(inItem: answer.data).files.first)
        try await Task.sleep(for: .seconds(4))
        let sound = try #require(await signIns.ask(id, at: base) { request("GET", file.path, $0) })
        #expect(sound.status == 200 && sound.data.count > 1_000_000)

        // Signed out on the server: said as that, not as a server that is away.
        _ = await send({ var out = request("POST", "/logout", kept.pass?.access); out.setValue(kept.pass?.renewal, forHTTPHeaderField: "x-refresh-token"); return out }())
        try await Task.sleep(for: .seconds(4))
        await #expect(throws: StepTrouble.refused) { try await signIns.ask(id, at: base) { request("GET", "/api/me", $0) } }
    }
}
