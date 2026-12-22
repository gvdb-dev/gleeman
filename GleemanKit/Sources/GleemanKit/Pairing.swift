import CryptoKit
import Foundation

// A Mac found on the same Wi-Fi asks to send books without the code. The phone shows a number and Allow; the Mac shows the same
// number, so the listener can see it is the request they just made. On Allow the Mac gets a key, sent from then on in place of the code.
//
// The page is announced as `_gleeman-drop._tcp`, with `name` and `id` (the phone's own id, made once and kept) in its TXT record.
//
// POST /pair   {"app","device","id"}         answered at once: {"request","number","id"}, or 429 for 10 minutes after Don't Allow
// GET /pair/<request>                         {"state":"pending"}, {"state":"refused"}, {"state":"lapsed"}, or once only
//                                             {"state":"allowed","key":<key>}; 404 for a request it does not know
// DELETE /pair/<request>                      the Mac took it back: the notice goes, and it can no longer be allowed
// POST /hello  {"id": <Mac id>, "nonce"}      {"proof": <hex HMAC-SHA256 of the nonce, keyed with that Mac's key>}, 404 for a Mac
//                                             not on the list. The Mac sends its key only once the proof checks out.
// PUT /files with X-Gleeman-Mac and X-Gleeman-Key, in place of X-Gleeman-Code

/// Who asks: the app, the device's name as the listener knows it, and the device's own id, the same each time it asks.
public struct PairAsker: Codable, Equatable, Sendable {
    public let app: String
    public let device: String
    public let id: String

    public init(app: String, device: String, id: String) {
        (self.app, self.device, self.id) = (app, device, id)
    }

    /// Reads the body of `POST /pair`. Nil if a part is missing, empty or too long to show.
    public init?(json: Data) {
        guard let said = try? JSONDecoder().decode([String: String].self, from: json) else { return nil }
        func part(_ name: String, longest: Int) -> String? {
            guard let value = said[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty, value.count <= longest,
                  !value.contains(where: { $0.isNewline }) else { return nil }
            return value
        }
        guard let app = part("app", longest: 40), let device = part("device", longest: 60), let id = part("id", longest: 100) else { return nil }
        self.init(app: app, device: device, id: id)
    }
}

/// One request waiting for the listener.
public struct PairRequest: Equatable, Identifiable, Sendable {
    public let id: String
    public let asker: PairAsker
    /// Shown on both: looked at, never typed.
    public let number: String
    public let made: Date
}

/// A Mac the listener allowed, and the key it was given.
public struct AllowedMac: Codable, Equatable, Identifiable, Sendable {
    /// The Mac's own id.
    public let id: String
    public let device: String
    public let app: String
    public let key: String
    public let allowed: Date

    public init(id: String, device: String, app: String, key: String, allowed: Date) {
        (self.id, self.device, self.app, self.key, self.allowed) = (id, device, app, key, allowed)
    }

    /// The Mac with this id, if the key is its key. Compared in full each time, so the time taken says nothing about the key.
    public static func with(id: String?, key given: String?, in macs: [AllowedMac]) -> AllowedMac? {
        guard let id, let given, !given.isEmpty, let mac = macs.first(where: { $0.id == id }) else { return nil }
        let key = Array(mac.key.utf8), wanted = Array(given.utf8)
        var differ = key.count ^ wanted.count
        for index in 0..<max(key.count, wanted.count) {
            differ |= Int((index < key.count ? key[index] : 0) ^ (index < wanted.count ? wanted[index] : 0))
        }
        return differ == 0 ? mac : nil
    }

    /// What `POST /hello` answers: proof that this phone holds the Mac's key, without sending it. 404 for a Mac not on the list.
    public static func hello(_ body: Data, in macs: [AllowedMac]) -> (status: Int, body: Data) {
        guard let said = try? JSONDecoder().decode([String: String].self, from: body), let id = said["id"], let nonce = said["nonce"],
              (1...128).contains(nonce.count), nonce.allSatisfy(\.isHexDigit) else { return (400, Data(#"{"error":"hello"}"#.utf8)) }
        guard let mac = macs.first(where: { $0.id == id }) else { return (404, Data(#"{"error":"unknown"}"#.utf8)) }
        return (200, Data(#"{"proof":"\#(proof(nonce, key: mac.key))"}"#.utf8))
    }

    /// Lowercase hex of HMAC-SHA256 of the nonce's text, keyed with the key's text.
    public static func proof(_ nonce: String, key: String) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: Data(nonce.utf8), using: SymmetricKey(data: Data(key.utf8)))).map { String(format: "%02x", $0) }.joined()
    }

    /// 32 random bytes, as hex.
    public static func newKey() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }
}

/// The requests the phone has been asked, and what was said to each. Kept only while From a computer is open.
public struct PairDesk: Sendable {
    /// How long a request waits for the listener.
    public static let lapse: TimeInterval = 60
    /// After Don't Allow, how long the same device is not asked about again.
    public static let quiet: TimeInterval = 600
    /// Requests waiting at once, from all devices: more are turned away, so a crowded network cannot fill the screen.
    public static let most = 3

    private enum State: Equatable { case pending, refused, allowed(String), given, lapsed }
    /// The phone's own id, as in its TXT record.
    public let me: String
    private var requests: [String: (request: PairRequest, state: State)] = [:]
    private var refused: [String: Date] = [:]

    public init(me: String) { self.me = me }

    public enum Asked: Equatable, Sendable {
        /// Answered with this request: a new one, or the one already waiting for that device.
        case asked(PairRequest)
        /// Said no to a moment ago, or too many waiting: not asked again.
        case turnedAway
    }

    public mutating func ask(_ asker: PairAsker, now: Date, number: String = String(format: "%04d", Int.random(in: 0...9999)), request: String = UUID().uuidString.lowercased()) -> Asked {
        settle(now)
        if let when = refused[asker.id], now.timeIntervalSince(when) < Self.quiet { return .turnedAway }
        if let waiting = requests.values.first(where: { $0.state == .pending && $0.request.asker.id == asker.id }) { return .asked(waiting.request) }
        guard waiting(now).count < Self.most else { return .turnedAway }
        let made = PairRequest(id: request, asker: asker, number: number, made: now)
        requests[request] = (made, .pending)
        return .asked(made)
    }

    /// The requests the listener has yet to answer, oldest first.
    public func waiting(_ now: Date) -> [PairRequest] {
        requests.values.filter { $0.state == .pending && now.timeIntervalSince($0.request.made) < Self.lapse }.map(\.request).sorted { $0.made < $1.made }
    }

    /// Allow said on the phone. The Mac to keep, with its new key; nil if the request is no longer waiting.
    public mutating func allow(_ id: String, now: Date, key: String = AllowedMac.newKey()) -> AllowedMac? {
        settle(now)
        guard let entry = requests[id], entry.state == .pending else { return nil }
        requests[id]?.state = .allowed(key)
        let asker = entry.request.asker
        return AllowedMac(id: asker.id, device: asker.device, app: asker.app, key: key, allowed: now)
    }

    /// Don't Allow said on the phone.
    public mutating func refuse(_ id: String, now: Date) {
        settle(now)
        guard let entry = requests[id], entry.state == .pending else { return }
        requests[id]?.state = .refused
        refused[entry.request.asker.id] = now
    }

    /// The page closed: what was waiting lapses, as no Mac can reach it. A Don't Allow is still remembered for its ten minutes.
    public mutating func closed(now: Date) {
        for (id, entry) in requests where entry.state == .pending { requests[id]?.state = .lapsed }
        settle(now)
    }

    /// `DELETE /pair/<request>`: the Mac took it back before it was answered. False for a request not waiting.
    public mutating func withdraw(_ id: String, now: Date) -> Bool {
        settle(now)
        guard requests[id]?.state == .pending else { return false }
        requests[id] = nil
        return true
    }

    /// What `GET /pair/<request>` answers: the status and the JSON. The key is given once only.
    public mutating func look(_ id: String, now: Date) -> (status: Int, body: Data) {
        settle(now)
        guard let entry = requests[id] else { return (404, Self.json(["state": "unknown"])) }
        switch entry.state {
        case .pending: return (200, Self.json(["state": "pending"]))
        case .refused: return (200, Self.json(["state": "refused"]))
        case .lapsed: return (200, Self.json(["state": "lapsed"]))
        case .given: return (404, Self.json(["state": "unknown"]))
        case .allowed(let key):
            requests[id]?.state = .given
            return (200, Self.json(["state": "allowed", "key": key]))
        }
    }

    /// What `POST /pair` answers.
    public func answer(_ asked: Asked) -> (status: Int, body: Data) {
        switch asked {
        case .asked(let request): (200, Self.json(["request": request.id, "number": request.number, "id": me]))
        case .turnedAway: (429, Self.json(["state": "refused"]))
        }
    }

    /// Requests left too long lapse.
    private mutating func settle(_ now: Date) {
        for (id, entry) in requests where entry.state == .pending && now.timeIntervalSince(entry.request.made) >= Self.lapse {
            requests[id]?.state = .lapsed
        }
        refused = refused.filter { now.timeIntervalSince($0.value) < Self.quiet }
    }

    private static func json(_ object: [String: String]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)) ?? Data("{}".utf8)
    }
}
