import Foundation
import Testing
@testable import GleemanKit

/// An Audiobookshelf server as its own source has it: an access token runs out, and each renewal works once, with no second chance.
private actor StrictServer {
    private(set) var renewals = 0
    private var made = 1
    private var access = "access-1", renewal = "renewal-1"
    /// What the next renewals answer in place of a new pass: a status, or 0 for no answer at all.
    private var instead: Int?

    func runOut() { access = "nobody has this" }
    func answerRenewals(with status: Int?) { instead = status }

    func answer(_ request: URLRequest) async -> (data: Data, status: Int)? {
        // Long enough for another asker to be refused meanwhile.
        try? await Task.sleep(for: .milliseconds(20))
        guard request.url?.path() == "/auth/refresh" else {
            return request.value(forHTTPHeaderField: "Authorization") == "Bearer \(access)" ? (Data("books".utf8), 200) : (Data("Unauthorized".utf8), 401)
        }
        renewals += 1
        if let instead { return instead == 0 ? nil : (Data("{}".utf8), instead) }
        guard request.httpMethod == "POST", request.value(forHTTPHeaderField: "x-refresh-token") == renewal else { return (Data(#"{"error":"Invalid refresh token"}"#.utf8), 401) }
        made += 1
        access = "access-\(made)"
        renewal = "renewal-\(made)"
        return (Data(#"{"user":{"id":"u","accessToken":"\#(access)","refreshToken":"\#(renewal)"}}"#.utf8), 200)
    }
}

/// Where passes are kept: the keychain, in the app.
@MainActor private final class Kept { var passes: [UUID: ShelfPass] = [:] }

@MainActor struct SignInsTests {
    private let server = StrictServer(), kept = Kept(), id = UUID(), base = URL(string: "http://shelf.test:13378")!
    private let signIns: SignIns

    init() {
        let kept = kept, server = server
        signIns = SignIns(read: { kept.passes[$0] }, write: { kept.passes[$1] = $0 }, send: { await server.answer($0) })
        kept.passes[id] = ShelfPass(access: "access-1", renewal: "renewal-1")
    }

    private func ask() async throws -> Int? {
        try await signIns.ask(id, at: base) { access in
            var request = URLRequest(url: base.appending(path: "api/me"))
            request.setValue(access.map { "Bearer \($0)" }, forHTTPHeaderField: "Authorization")
            return request
        }?.status
    }

    @Test func aPassThatRanOutIsRenewedAndTheQuestionAskedAgain() async throws {
        await server.runOut()
        #expect(try await ask() == 200)
        #expect(kept.passes[id] == ShelfPass(access: "access-2", renewal: "renewal-2"), "the new renewal is kept, as the old one is spent")
    }

    @Test func itGoesOnRenewingEachTimeThePassRunsOut() async throws {
        for _ in 0..<3 {
            await server.runOut()
            #expect(try await ask() == 200)
        }
        #expect(await server.renewals == 3)
    }

    @Test func questionsAskedTogetherShareOneRenewal() async throws {
        await server.runOut()
        async let one = ask(), two = ask(), three = ask()
        #expect(try await [one, two, three] == [200, 200, 200])
        #expect(await server.renewals == 1)
    }

    @Test func aQuestionRefusedWithAnOlderPassUsesTheNewerOne() async throws {
        await server.runOut()
        _ = try await ask()
        let pass = try await signIns.renew(id, after: "access-1", at: base)
        #expect(pass.access == "access-2")
        #expect(await server.renewals == 1)
    }

    @Test func anAskerWhoGivesUpDoesNotLoseTheNewPass() async throws {
        await server.runOut()
        let asker = Task { try await ask() }
        try await Task.sleep(for: .milliseconds(30))
        asker.cancel()
        _ = try? await asker.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(kept.passes[id]?.renewal == "renewal-2")
    }

    @Test func aServerThatIsBusyOrGoneIsNotASignOut() async throws {
        for status in [0, 429, 500, 502] {
            await server.runOut()
            await server.answerRenewals(with: status)
            await #expect(throws: StepTrouble.unreachable) { try await ask() }
            #expect(kept.passes[id]?.renewal != nil)
            await server.answerRenewals(with: nil)
            #expect(try await ask() == 200, "it is tried again later, and works")
        }
    }

    @Test func aRefusedRenewalIsASignOutAndIsNotAskedForAgain() async throws {
        await server.runOut()
        kept.passes[id]?.renewal = "spent"
        await #expect(throws: StepTrouble.refused) { try await ask() }
        await #expect(throws: StepTrouble.refused) { try await ask() }
        #expect(await server.renewals == 1, "a server only takes so many tries")
    }

    @Test func aTokenThatCannotBeRenewedIsRefusedAsBefore() async throws {
        await server.runOut()
        kept.passes[id]?.renewal = nil
        await #expect(throws: StepTrouble.refused) { try await ask() }
        #expect(await server.renewals == 0)
    }

    @Test func aConnectionLetGoWhileRenewingIsNotKept() async throws {
        await server.runOut()
        let asker = Task { try await ask() }
        try await Task.sleep(for: .milliseconds(30))
        kept.passes[id] = nil
        _ = try? await asker.value
        #expect(kept.passes[id] == nil)
    }

    @Test func signingInAgainWhileAnOldRenewalIsTurnedDownIsNotASignOut() async throws {
        await server.runOut()
        kept.passes[id]?.renewal = "spent"
        let asker = Task { try await signIns.renew(id, after: "access-1", at: base) }
        try await Task.sleep(for: .milliseconds(5))
        kept.passes[id] = ShelfPass(access: "signed in again", renewal: "new")
        #expect(try await asker.value.access == "signed in again")
    }

    @Test func aNewPassThatRunsOutBeforeItIsUsedIsNotASignOut() async throws {
        // Put to sleep between the renewal and the question: the renewal kept is still good.
        let kept = Kept(), id = UUID(), base = base
        kept.passes[id] = ShelfPass(access: "a", renewal: "r")
        let signIns = SignIns(read: { kept.passes[$0] }, write: { kept.passes[$1] = $0 }, send: { request in
            request.url?.path() == "/auth/refresh" ? (Data(#"{"user":{"accessToken":"b","refreshToken":"s"}}"#.utf8), 200) : (Data(), 401)
        })
        await #expect(throws: StepTrouble.unreachable) { try await signIns.ask(id, at: base) { _ in URLRequest(url: base) } }
        #expect(kept.passes[id]?.renewal == "s")
    }

    @Test func aTokenKeptByAnOlderGleemanIsStillRead() {
        #expect(ShelfPass(kept: Data("eyJhbGciOi.old.token".utf8)) == ShelfPass(access: "eyJhbGciOi.old.token", renewal: nil))
        let pass = ShelfPass(access: "a", renewal: "r")
        #expect(ShelfPass(kept: pass.kept) == pass)
        #expect(ShelfPass(kept: Data()) == nil)
    }

    @Test func aSignInsAnswerGivesTheRenewalToo() throws {
        let new = try Shelf.signIn(Data(#"{"user":{"token":"old","accessToken":"a","refreshToken":"r"},"userDefaultLibraryId":"lib"}"#.utf8))
        #expect(new.pass == ShelfPass(access: "a", renewal: "r") && new.library == "lib")
        let before226 = try Shelf.signIn(Data(#"{"user":{"token":"old"}}"#.utf8))
        #expect(before226.pass == ShelfPass(access: "old", renewal: nil))
        let cookieOnly = try Shelf.signIn(Data(#"{"user":{"accessToken":"a","refreshToken":null}}"#.utf8))
        #expect(cookieOnly.pass.renewal == nil)
    }

    @Test func addingAServerAgainFindsTheOneThatIsHere() {
        let home = URL(string: "http://shelf.test:13378")!
        let here = [Connection(kind: .voxcarrel, name: "Mac", addresses: [URL(string: "http://mac.local:8085")!], user: "guy"),
                    Connection(kind: .audiobookshelf, name: "shelf.test", addresses: [home], user: "guy")]
        #expect(Connecting.known(at: home, user: "Guy", in: here) == here[1].id)
        #expect(Connecting.known(at: home, user: "sam", in: here) == nil, "another person's books and places are their own")
        #expect(Connecting.known(at: URL(string: "http://other.test")!, user: "guy", in: here) == nil)
        for typed in ["Shelf.TEST:13378", "https://shelf.test:13378", " http://shelf.test:13378/ "] {
            #expect(Connecting.known(at: Connecting.address(typed, port: 13378)!, user: "guy", in: here) == here[1].id, "\(typed)")
        }
        #expect(Connecting.known(at: URL(string: "http://shelf.test:8080")!, user: "guy", in: here) == nil, "another port is another server")
    }
}
