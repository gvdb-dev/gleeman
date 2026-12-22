import Foundation
import GleemanKit
import Network
import Observation
import Security
import UIKit

/// Books sent from a browser on any computer on the same Wi-Fi. The phone serves one page; nothing goes through anyone else's server.
/// Runs only while its screen is open, behind a four-digit code shown on the phone. While open it is announced on the Wi-Fi as
/// `_gleeman-drop._tcp`, so a Mac can find it, ask once to be allowed, and then send with the key it was given in place of the code.
@MainActor @Observable final class WiFiDrop {
    struct Item: Identifiable, Equatable {
        enum State: Equatable { case coming, adding, added, refused(String) }
        let id: String
        let name: String
        var fraction: Double
        var state: State
    }

    private(set) var address: String?
    private(set) var items: [Item] = []
    /// Why it could not start, in words.
    private(set) var problem: String?
    private(set) var door = DropDoor()
    /// Macs allowed to send without the code, kept in the keychain.
    private(set) var allowed: [AllowedMac] = []
    /// The request the listener is asked about now: the oldest waiting.
    private(set) var asking: PairRequest?
    /// Kept while the app runs, so closing the screen does not forget a Don't Allow.
    private static var desk = PairDesk(me: phoneID)

    /// This phone's own id on the Wi-Fi, made once and kept: what a Mac knows it by, as a name can be taken by anyone.
    static var phoneID: String {
        if let kept = UserDefaults.standard.string(forKey: "wifiDropID") { return kept }
        let made = UUID().uuidString
        UserDefaults.standard.set(made, forKey: "wifiDropID")
        return made
    }
    private var lapsing: Task<Void, Never>?
    private var listener: NWListener?
    private var shelf = DropShelf()
    private let model: Model
    private let queue = DispatchQueue(label: "Wi-Fi drop")

    init(model: Model) { self.model = model }

    var code: String { door.code }

    func start() {
        guard listener == nil else { return }
        guard let ip = Self.wifiAddress() else { problem = "This iPhone is not on Wi-Fi. Join the same Wi-Fi as your computer, then come back here."; return }
        problem = nil
        door = DropDoor()
        allowed = DropKeys.all()
        let made = (try? NWListener(using: .tcp, on: 8080)) ?? (try? NWListener(using: .tcp))
        guard let listener = made else { problem = "Gleeman could not open the page. Try again in a moment."; return }
        self.listener = listener
        // Found by a Mac on the same Wi-Fi. The announcement says only the phone's name and its own id, nothing about the library.
        listener.service = NWListener.Service(type: "_gleeman-drop._tcp", txtRecord: NWTXTRecord(["name": UIDevice.current.name, "id": Self.phoneID]))
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            DropConnection(connection: connection, drop: self, queue: self.queue).start()
        }
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    let port = self.listener?.port?.rawValue ?? 8080
                    self.address = port == 80 ? ip : "\(ip):\(port)"
                case .failed:
                    self.problem = "The page stopped. Close this and open it again."
                    self.stop()
                default: break
                }
            }
        }
        listener.start(queue: queue)
        UIApplication.shared.isIdleTimerDisabled = true
        Task { await model.log.write("wi-fi drop opened") }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        address = nil
        Self.desk.closed(now: .now)
        asking = nil
        lapsing?.cancel()
        lapsing = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: From the connections

    /// The code from a browser, or an allowed Mac's id and key. Both count toward the same ten wrong tries.
    func check(_ head: RequestHead) -> (ok: Bool, closed: Bool) {
        let ok = head.header("x-gleeman-key") != nil
            ? door.check(mac: head.header("x-gleeman-mac"), key: head.header("x-gleeman-key"), allowed: allowed) != nil
            : door.check(head.header("x-gleeman-code"))
        return (ok, door.closed)
    }

    // MARK: Allowing a Mac

    /// `POST /pair`: answered at once. The listener is asked on the phone.
    func pair(_ body: Data) -> (status: Int, body: Data) {
        guard let asker = PairAsker(json: body) else { return (400, Data(#"{"state":"unknown"}"#.utf8)) }
        let asked = Self.desk.ask(asker, now: .now)
        if case .asked = asked { show() }
        return Self.desk.answer(asked)
    }

    /// `DELETE /pair/<request>`: the Mac took it back.
    func withdraw(_ request: String) -> (status: Int, body: Data) {
        let taken = Self.desk.withdraw(request, now: .now)
        show()
        return taken ? (200, Data("{}".utf8)) : (404, Data(#"{"state":"unknown"}"#.utf8))
    }

    /// `POST /hello`: proof that this phone holds the Mac's key, before the Mac sends anything.
    func hello(_ body: Data) -> (status: Int, body: Data) { AllowedMac.hello(body, in: allowed) }

    /// `GET /pair/<request>`.
    func look(_ request: String) -> (status: Int, body: Data) {
        let answer = Self.desk.look(request, now: .now)
        show()
        return answer
    }

    func allow(_ request: PairRequest) {
        if let mac = Self.desk.allow(request.id, now: .now) {
            DropKeys.keep(mac)
            allowed = DropKeys.all()
            Task { await model.log.write("wi-fi drop allowed a mac") }
        }
        show()
    }

    func refuse(_ request: PairRequest) {
        Self.desk.refuse(request.id, now: .now)
        show()
    }

    /// Taken off the list: its key no longer opens the page.
    func remove(_ mac: AllowedMac) {
        DropKeys.remove(mac.id)
        allowed = DropKeys.all()
    }

    /// Shows the oldest request still waiting, and takes it away when it lapses.
    private func show() {
        asking = Self.desk.waiting(.now).first
        lapsing?.cancel()
        guard let asking else { lapsing = nil; return }
        let left = PairDesk.lapse - Date.now.timeIntervalSince(asking.made)
        lapsing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(left, 0.1)))
            guard !Task.isCancelled else { return }
            self?.show()
        }
    }

    func progress(_ id: String, name: String, fraction: Double) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].fraction = fraction } else { items.append(Item(id: id, name: name, fraction: fraction, state: .coming)) }
    }

    func failed(_ id: String) {
        items.removeAll { $0.id == id && $0.state == .coming }
    }

    /// A file is whole on the phone. Once its book is whole too, the book is added. Answers what the page should say.
    func arrived(_ file: URL, id: String, name: String, book: String, part: Int, of count: Int) async -> String {
        progress(id, name: name, fraction: Double(part) / Double(max(count, 1)))
        guard let files = shelf.arrived(file, book: book, part: part, of: count) else { return "waiting" }
        set(id, to: .adding)
        let refusal = await model.add(files, move: true, quietly: true)
        // Short words, to fit beside the name on the phone and on the page.
        let why = refusal.map { $0.title == "Already in your library" ? $0.title : $0.title == "This file is protected" ? "Copy protected" : "Not a book Gleeman can play" }
        set(id, to: why.map { .refused($0) } ?? .added)
        try? FileManager.default.removeItem(at: files[0].deletingLastPathComponent())
        await model.log.write("wi-fi drop", ["files": String(files.count), "added": refusal == nil ? "yes" : "no"])
        return why.map { "refused:" + ($0 == "Already in your library" ? "Already on your iPhone" : $0) } ?? "added"
    }

    private func set(_ id: String, to state: Item.State) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].state = state }
    }

    /// Where the files go while they come in: a folder of their own for each book.
    nonisolated static var incoming: URL { URL.temporaryDirectory.appending(path: "Wi-Fi drop") }

    /// This phone's address on the Wi-Fi.
    nonisolated static func wifiAddress() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let start = first else { return nil }
        defer { freeifaddrs(first) }
        for pointer in sequence(first: start, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET), String(cString: entry.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return nil
    }
}

/// One request from the browser: the page, the code, or one file.
private final class DropConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let drop: WiFiDrop
    private let queue: DispatchQueue
    private var buffer = Data()

    init(connection: NWConnection, drop: WiFiDrop, queue: DispatchQueue) {
        self.connection = connection
        self.drop = drop
        self.queue = queue
    }

    func start() {
        connection.start(queue: queue)
        readHead()
    }

    private func readHead() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, done, error in
            if let data { buffer.append(data) }
            if let end = RequestHead.end(in: buffer), let head = RequestHead(buffer.prefix(end)) {
                let rest = buffer.dropFirst(end)
                route(head, rest: Data(rest))
            } else if done || error != nil || buffer.count > 64 * 1024 {
                connection.cancel()
            } else {
                readHead()
            }
        }
    }

    private func route(_ head: RequestHead, rest: Data) {
        switch (head.method, head.path) {
        case ("GET", "/"):
            reply(200, type: "text/html; charset=utf-8", body: Data(DropPage.html.utf8))
        case ("POST", "/code"):
            Task { @MainActor in
                let (ok, closed) = self.drop.check(head)
                self.reply(ok ? 200 : closed ? 423 : 403, body: Data((ok ? "ok" : closed ? "closed" : "wrong").utf8))
            }
        case ("PUT", "/files"):
            Task { @MainActor in
                let (ok, closed) = self.drop.check(head)
                guard ok else { self.reply(closed ? 423 : 403, body: Data("code".utf8)); return }
                self.queue.async { self.receiveFile(head, rest: rest) }
            }
        case ("POST", "/pair"):
            readBody(head, rest: rest) { body in
                Task { @MainActor in
                    let (status, answer) = self.drop.pair(body)
                    self.reply(status, type: "application/json", body: answer)
                }
            }
        case ("GET", let path) where path.hasPrefix("/pair/"):
            let request = String(path.dropFirst("/pair/".count))
            Task { @MainActor in
                let (status, answer) = self.drop.look(request)
                self.reply(status, type: "application/json", body: answer)
            }
        case ("DELETE", let path) where path.hasPrefix("/pair/"):
            let request = String(path.dropFirst("/pair/".count))
            Task { @MainActor in
                let (status, answer) = self.drop.withdraw(request)
                self.reply(status, type: "application/json", body: answer)
            }
        case ("POST", "/hello"):
            readBody(head, rest: rest) { body in
                Task { @MainActor in
                    let (status, answer) = self.drop.hello(body)
                    self.reply(status, type: "application/json", body: answer)
                }
            }
        default:
            reply(404, body: Data("not here".utf8))
        }
    }

    /// A short body, such as the JSON of `POST /pair`. Anything longer than a few kilobytes is turned away.
    private func readBody(_ head: RequestHead, rest: Data, then: @escaping (Data) -> Void) {
        let total = head.length
        guard total <= 4096 else { reply(413, body: Data("too long".utf8)); return }
        var body = rest
        func more() {
            guard body.count < total else { then(body.prefix(total)); return }
            connection.receive(minimumIncompleteLength: 1, maximumLength: total - body.count) { [self] data, _, done, error in
                if let data { body.append(data) }
                if body.count >= total { then(body.prefix(total)) } else if done || error != nil { connection.cancel() } else { more() }
            }
        }
        more()
    }

    private func receiveFile(_ head: RequestHead, rest: Data) {
        guard let name = DropName.safe(head.query["name"] ?? ""), DropName.isAudio(name) else { reply(415, body: Data("not audio".utf8)); return }
        let book = DropName.safe(head.query["book"] ?? "") ?? ""
        let part = Int(head.query["part"] ?? "") ?? 1, count = Int(head.query["of"] ?? "") ?? 1
        let total = head.length
        // A folder's files are one book, so one line on the phone; a file on its own is its own line.
        let grouped = !book.isEmpty && count > 1
        let id = grouped ? "folder|\(book)" : "file|\(name)|\(UUID().uuidString)"
        let folder = WiFiDrop.incoming.appending(path: book.isEmpty ? UUID().uuidString : book)
        let file = folder.appending(path: name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: nil)
        } catch { reply(500, body: Data("disk".utf8)); return }
        guard let handle = try? FileHandle(forWritingTo: file) else { reply(500, body: Data("disk".utf8)); return }
        var got = 0, told = -1.0
        let shown = grouped ? "\(book) (\(count) files)" : name
        func tell() {
            let inFile = total > 0 ? Double(got) / Double(total) : 0
            let fraction = grouped ? (Double(part - 1) + inFile) / Double(count) : inFile
            guard fraction - told >= 0.01 || got == total else { return }
            told = fraction
            let drop = self.drop
            Task { @MainActor in drop.progress(id, name: shown, fraction: fraction) }
        }
        func write(_ data: Data) -> Bool {
            do { try handle.write(contentsOf: data) } catch { return false }
            got += data.count
            tell()
            return true
        }
        func finish() {
            try? handle.close()
            Task { @MainActor in
                let said = await self.drop.arrived(file, id: id, name: shown, book: book, part: part, of: count)
                self.reply(200, body: Data(said.utf8))
            }
        }
        func fail() {
            try? handle.close()
            try? FileManager.default.removeItem(at: file)
            Task { @MainActor in self.drop.failed(id) }
            connection.cancel()
        }
        func more() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: min(1 << 20, max(1, total - got))) { [self] data, _, done, error in
                if let data, !data.isEmpty, !write(data) { fail(); return }
                if got >= total { finish() } else if done || error != nil { fail() } else { more() }
            }
        }
        guard rest.isEmpty || write(rest) else { fail(); return }
        if got >= total { finish() } else { more() }
    }

    private func reply(_ status: Int, type: String = "text/plain; charset=utf-8", body: Data) {
        let words = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 413: "Content Too Large", 429: "Too Many Requests", 415: "Unsupported Media Type", 423: "Locked", 500: "Server Error"][status] ?? "OK"
        var data = Data("HTTP/1.1 \(status) \(words)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }
}

/// The keys of Macs allowed to send, one keychain item for each Mac's id, on this iPhone only.
enum DropKeys {
    private static let service = "app.gvdb.Gleeman.wifi-drop"

    static func all() -> [AllowedMac] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnData as String: true]
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let items = found as? [Data] else { return [] }
        return items.compactMap { try? JSONDecoder().decode(AllowedMac.self, from: $0) }.sorted { $0.allowed < $1.allowed }
    }

    static func keep(_ mac: AllowedMac) {
        guard let data = try? JSONEncoder().encode(mac) else { return }
        remove(mac.id)
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: mac.id,
                                   kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func remove(_ id: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id]
        SecItemDelete(query as CFDictionary)
    }
}
