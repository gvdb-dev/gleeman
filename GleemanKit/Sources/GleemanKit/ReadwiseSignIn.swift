import CryptoKit
import Foundation

/// How Gleeman shows Readwise who it is sending for: a token the listener pasted, or a sign-in on Readwise's own page.
public enum ReadwiseKey: Equatable, Sendable {
    case token(String), signedIn(String)

    var header: String {
        switch self {
        case .token(let token): "Token \(token)"
        case .signedIn(let access): "Bearer \(access)"
        }
    }
}

/// What Readwise gives after a sign-in, kept in the keychain.
public struct ReadwisePass: Codable, Equatable, Sendable {
    public var access: String
    /// What a new pass is asked for with, when this one is running out.
    public var renewal: String?
    public var ends: Date

    public init(access: String, renewal: String?, ends: Date) {
        self.access = access
        self.renewal = renewal
        self.ends = ends
    }

    /// Reads Readwise's answer. One that brings no new renewal keeps the one it was asked for with.
    public init(_ answer: Data, now: Date, keeping old: String? = nil) throws {
        struct Answer: Decodable { var access_token: String; var refresh_token: String?; var expires_in: Double }
        let said = try JSONDecoder().decode(Answer.self, from: answer)
        self.init(access: said.access_token, renewal: said.refresh_token ?? old, ends: now.addingTimeInterval(said.expires_in))
    }

    /// Readwise gives about ten months. Renewed in the last one, so someone who listens now and then is never signed out.
    public func wantsRenewal(now: Date) -> Bool {
        renewal != nil && ends.timeIntervalSince(now) < 30 * 86_400
    }
}

/// One sign-in on Readwise's own page: OAuth with PKCE, so the app holds no secret of its own.
public struct ReadwiseSignIn: Sendable {
    public enum Problem: Error, Equatable { case declined, notOurs }

    public static let scheme = "gleeman"
    static let back = "gleeman://readwise"

    let client: String
    let verifier: String
    let state: String

    public init(client: String) {
        self.init(client: client, verifier: Self.random(), state: Self.random())
    }

    init(client: String, verifier: String, state: String) {
        self.client = client
        self.verifier = verifier
        self.state = state
    }

    /// The page to show.
    public var page: URL {
        var parts = URLComponents(string: "https://readwise.io/o/authorize/")!
        parts.queryItems = [.init(name: "response_type", value: "code"), .init(name: "client_id", value: client), .init(name: "redirect_uri", value: Self.back),
                            .init(name: "scope", value: "read write"), .init(name: "state", value: state),
                            .init(name: "code_challenge", value: Self.plain(Data(SHA256.hash(data: Data(verifier.utf8))))), .init(name: "code_challenge_method", value: "S256")]
        return parts.url!
    }

    /// The code in the address Readwise sends back, when it answers this sign-in and no other.
    public func code(in reply: URL) throws -> String {
        guard let parts = URLComponents(url: reply, resolvingAgainstBaseURL: false), parts.scheme == Self.scheme, parts.host == "readwise" else { throw Problem.notOurs }
        func said(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        guard said("state") == state else { throw Problem.notOurs }
        if said("error") == "access_denied" { throw Problem.declined }
        guard let code = said("code"), !code.isEmpty else { throw Problem.notOurs }
        return code
    }

    public func exchange(code: String) -> URLRequest {
        Self.post("token", ["grant_type": "authorization_code", "code": code, "client_id": client, "redirect_uri": Self.back, "code_verifier": verifier])
    }

    public static func renew(_ renewal: String, client: String) -> URLRequest {
        post("token", ["grant_type": "refresh_token", "refresh_token": renewal, "client_id": client])
    }

    /// Asks Readwise to forget a sign-in.
    public static func cancel(_ token: String, client: String) -> URLRequest {
        post("revoke-token", ["token": token, "client_id": client])
    }

    private static func post(_ path: String, _ form: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://readwise.io/o/\(path)/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.httpBody = Data(form.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }.joined(separator: "&").utf8)
        return request
    }

    private static func random() -> String {
        plain(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    /// Base 64 as addresses take it.
    private static func plain(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
