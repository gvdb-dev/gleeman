import Foundation

/// What a server gives at a sign-in, kept in the keychain.
public struct ShelfPass: Codable, Equatable, Sendable {
    public var access: String
    /// What a new pass is asked for with, once this one has run out. Nil for a token that is only pasted, or from a server before 2.26.
    public var renewal: String?
    /// True when it was given over https: then it only goes out over https. Nil in one kept before this was noted.
    public var secure: Bool?

    public init(access: String, renewal: String? = nil, secure: Bool? = nil) {
        self.access = access
        self.renewal = renewal
        self.secure = secure
    }

    /// Reads what was kept. Up to 1.1 that was the token by itself.
    public init?(kept: Data) {
        if let pass = try? JSONDecoder().decode(ShelfPass.self, from: kept) { self = pass; return }
        guard let token = String(data: kept, encoding: .utf8), !token.isEmpty else { return nil }
        self.init(access: token)
    }

    public var kept: Data { (try? JSONEncoder().encode(self)) ?? Data(access.utf8) }
}

/// Asks servers things as the person signed in there, and renews a pass that has run out, once for everyone waiting on it.
/// A renewal is used up by asking: a 2.x server takes each only once, so two at a time, or an answer thrown away, would sign the listener out.
@MainActor public final class SignIns {
    public typealias Answer = (data: Data, status: Int)
    private let read: (UUID) -> ShelfPass?
    private let write: (ShelfPass, UUID) -> Void
    private let send: @Sendable (URLRequest) async -> Answer?
    private let allows: (UUID, URL) -> Bool
    private var renewing: [UUID: Task<ShelfPass, Error>] = [:]
    /// Renewals a server has turned down: not asked with again, as it only takes so many tries.
    private var spent: Set<String> = []

    /// `send` gives nil when nothing answered. `allows` is whether a connection's sign-in may go to an address from where the phone is now.
    public init(read: @escaping (UUID) -> ShelfPass?, write: @escaping (ShelfPass, UUID) -> Void, send: @escaping @Sendable (URLRequest) async -> Answer?,
                allows: @escaping (UUID, URL) -> Bool = { _, _ in true }) {
        self.read = read
        self.write = write
        self.send = send
        self.allows = allows
    }

    /// Sends what `make` builds with the pass there is. When that has run out, sends it once more with a new one. Nil when nothing answered.
    public func ask(_ id: UUID, at base: URL, _ make: (String?) -> URLRequest?) async throws -> Answer? {
        let pass = read(id), access = pass?.access
        guard mayGo(pass, of: id, to: base), let request = make(access), let first = await send(request) else { return nil }
        guard first.status == 401 else { return first }
        let new = try await renew(id, after: access, at: base)
        // Signed in again over https meanwhile, it may be one that is not sent here.
        guard mayGo(new, of: id, to: base), let again = make(new.access), let second = await send(again) else { return nil }
        // Renewed just now, so the sign-in is good: the phone slept in between, and the next question renews it again.
        if second.status == 401 { throw read(id)?.renewal == nil ? StepTrouble.refused : .unreachable }
        return second
    }

    /// A pass newer than the one that was refused. Throws `refused` when the listener has to sign in again, `unreachable` when it can be tried later.
    public func renew(_ id: UUID, after used: String?, at base: URL) async throws -> ShelfPass {
        if let task = renewing[id] { return try await task.value }
        guard let pass = read(id) else { throw StepTrouble.refused }
        guard mayGo(pass, of: id, to: base) else { throw StepTrouble.unreachable }
        if pass.access != used { return pass }
        guard let old = pass.renewal, !spent.contains(old) else { throw StepTrouble.refused }
        // A task of its own, so an asker that gives up does not throw the new pass away.
        let task = Task {
            defer { renewing[id] = nil }
            return try await fresh(id, old: old, at: base)
        }
        renewing[id] = task
        return try await task.value
    }

    /// One that was given over https is not said where anyone on the way can read it, or anyone at the address can take it.
    public static func mayGo(_ pass: ShelfPass?, to base: URL) -> Bool { pass?.secure != true || base.scheme?.lowercased() == "https" }

    /// Whether what was asked may be asked again where a server points to: at that server only, and never from https to http.
    public nonisolated static func mayFollow(from: URL, to: URL) -> Bool {
        guard let host = from.host()?.lowercased(), host == to.host()?.lowercased(), let was = from.scheme?.lowercased(), let now = to.scheme?.lowercased() else { return false }
        func port(_ url: URL, _ scheme: String) -> Int { url.port ?? (scheme == "https" ? 443 : 80) }
        return was == now ? port(from, was) == port(to, now) : now == "https"
    }

    /// That, and that its connection may be used from the network the phone is on now.
    public func mayGo(_ pass: ShelfPass?, of id: UUID, to base: URL) -> Bool { Self.mayGo(pass, to: base) && allows(id, base) }

    private func fresh(_ id: UUID, old: String, at base: URL) async throws -> ShelfPass {
        guard let url = URL(string: base.absoluteString + "/auth/refresh") else { throw StepTrouble.unreachable }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue(old, forHTTPHeaderField: "x-refresh-token")
        guard let answer = await send(request) else { throw StepTrouble.unreachable }
        if answer.status == 401 {
            spent.insert(old)
            if let now = read(id), now.renewal != old { return now }
            throw StepTrouble.refused
        }
        guard answer.status == 200, var new = try? Shelf.signIn(answer.data).pass else { throw StepTrouble.unreachable }
        new.renewal = new.renewal ?? old
        // Let go of, or signed in to again, while this was on its way: what is kept now stands.
        guard let now = read(id) else { throw StepTrouble.refused }
        guard now.renewal == old else { return now }
        new.secure = now.secure
        write(new, id)
        return new
    }
}
