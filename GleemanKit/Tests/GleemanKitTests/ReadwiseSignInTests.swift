import Foundation
import Testing
@testable import GleemanKit

struct ReadwiseSignInTests {
    /// The verifier and challenge printed in RFC 7636, appendix B.
    let one = ReadwiseSignIn(client: "app", verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", state: "s1")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func form(_ request: URLRequest) -> [String: String] {
        var parts = URLComponents()
        parts.percentEncodedQuery = request.httpBody.map { String(decoding: $0, as: UTF8.self) }
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    @Test func thePageAskedForCarriesTheChallengeAndNotTheVerifier() throws {
        let parts = try #require(URLComponents(url: one.page, resolvingAgainstBaseURL: false))
        let said = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value) })
        #expect(parts.host == "readwise.io" && parts.path == "/o/authorize/")
        #expect(said["code_challenge"] == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM" && said["code_challenge_method"] == "S256")
        #expect(said["client_id"] == "app" && said["redirect_uri"] == "gleeman://readwise" && said["response_type"] == "code")
        #expect(said["scope"] == "read write" && said["state"] == "s1")
        #expect(!one.page.absoluteString.contains(one.verifier))
    }

    @Test func eachSignInHasItsOwnSecrets() {
        let first = ReadwiseSignIn(client: "app"), second = ReadwiseSignIn(client: "app")
        #expect(first.verifier != second.verifier && first.state != second.state)
        #expect((43...128).contains(first.verifier.count))
    }

    @Test func theCodeIsTakenOnlyFromTheReplyToThisSignIn() throws {
        #expect(try one.code(in: #require(URL(string: "gleeman://readwise?code=abc&state=s1"))) == "abc")
        for wrong in ["gleeman://readwise?code=abc&state=other", "gleeman://readwise?code=abc", "gleeman://elsewhere?code=abc&state=s1", "gleeman://readwise?state=s1", "gleeman://readwise?code=&state=s1"] {
            #expect(throws: ReadwiseSignIn.Problem.notOurs) { try one.code(in: #require(URL(string: wrong))) }
        }
    }

    @Test func sayingNoOnReadwisesPageIsNotAnError() throws {
        #expect(throws: ReadwiseSignIn.Problem.declined) { try one.code(in: #require(URL(string: "gleeman://readwise?error=access_denied&state=s1"))) }
    }

    @Test func theCodeIsExchangedWithTheVerifier() {
        let request = one.exchange(code: "a+b/c=")
        #expect(request.url?.absoluteString == "https://readwise.io/o/token/" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(form(request) == ["grant_type": "authorization_code", "code": "a+b/c=", "client_id": "app", "redirect_uri": "gleeman://readwise", "code_verifier": one.verifier])
        // A bare plus in a form is read as a space.
        #expect(!String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("a+b"))
    }

    @Test func whatReadwiseGivesIsKeptWithWhenItRunsOut() throws {
        let pass = try ReadwisePass(Data(#"{"access_token":"A","expires_in":26280000,"token_type":"Bearer","scope":"read write","refresh_token":"R"}"#.utf8), now: now)
        #expect(pass.access == "A" && pass.renewal == "R" && pass.ends == now.addingTimeInterval(26_280_000))
        #expect(throws: (any Error).self) { try ReadwisePass(Data(#"{"error":"invalid_grant"}"#.utf8), now: now) }
    }

    @Test func aRenewalThatBringsNoNewRenewalKeepsTheOldOne() throws {
        let pass = try ReadwisePass(Data(#"{"access_token":"B","expires_in":60}"#.utf8), now: now, keeping: "R")
        #expect(pass.access == "B" && pass.renewal == "R")
    }

    @Test func itIsRenewedInItsLastMonth() {
        let day = 86_400.0, pass = ReadwisePass(access: "A", renewal: "R", ends: now.addingTimeInterval(40 * day))
        #expect(!pass.wantsRenewal(now: now) && pass.wantsRenewal(now: now.addingTimeInterval(11 * day)))
        #expect(!ReadwisePass(access: "A", renewal: nil, ends: now).wantsRenewal(now: now))
    }

    @Test func renewingAndCancellingSayWhichApp() {
        let renew = ReadwiseSignIn.renew("R", client: "app"), cancel = ReadwiseSignIn.cancel("A", client: "app")
        #expect(form(renew) == ["grant_type": "refresh_token", "refresh_token": "R", "client_id": "app"])
        #expect(cancel.url?.absoluteString == "https://readwise.io/o/revoke-token/" && form(cancel) == ["token": "A", "client_id": "app"])
    }

    @Test func aSignInAndAPastedTokenAreSaidDifferently() throws {
        #expect(ReadwiseKey.token("abc").header == "Token abc")
        #expect(ReadwiseKey.signedIn("abc").header == "Bearer abc")
        #expect(try Readwise.request(key: .signedIn("abc"), []).value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(Readwise.check(key: .token("abc")).value(forHTTPHeaderField: "Authorization") == "Token abc")
    }
}
