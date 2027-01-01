import Foundation

/// The network this phone is on, as far as an app can tell without the listener's location: by the range of addresses it gives out.
/// Two networks that give out the same range look like one.
public struct NetworkHere: Equatable, Sendable {
    /// One address the phone has.
    public struct Address: Sendable {
        var interface: String, address: String, mask: String
        public init(_ interface: String, _ address: String, _ mask: String) { (self.interface, self.address, self.mask) = (interface, address, mask) }
    }

    public static let mobile = "mobile data"

    /// Nil when there is no network.
    public let name: String?
    /// Tailscale is on. It says by itself who is at the other end.
    let tailscale: Bool

    public init(_ all: [Address]) {
        // Not the phone's own hotspot ("bridge"): that is others on this phone's network.
        let local = all.filter { $0.interface.hasPrefix("en") }
        func ranges(_ all: [Address]) -> [String] { Set(all.compactMap(Self.range)).sorted() }
        let four = ranges(local.filter { !$0.address.contains(":") }), any = four.isEmpty ? ranges(local) : four
        name = !any.isEmpty ? any.joined(separator: " ") : all.contains { $0.interface.hasPrefix("pdp_ip") } ? Self.mobile : nil
        tailscale = all.contains { $0.interface.hasPrefix("utun") && Self.isTailscale($0.address) }
    }

    /// Whether a sign-in may go to `base` from here: over https, over Tailscale, or on a network the listener said yes to.
    public func allows(_ base: URL, seen: [String]?) -> Bool {
        if base.scheme?.lowercased() == "https" { return true }
        if tailscale, let host = base.host()?.lowercased(), Self.isTailscale(host) || host.hasSuffix(".ts.net") { return true }
        return name.map { seen?.contains($0) == true } ?? false
    }

    /// Asked at each use, as the phone can have changed networks since.
    public static var now: NetworkHere {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return NetworkHere([]) }
        defer { freeifaddrs(first) }
        func said(_ at: UnsafeMutablePointer<sockaddr>?) -> String? {
            guard let at, [AF_INET, AF_INET6].contains(Int32(at.pointee.sa_family)) else { return nil }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let size = socklen_t(Int32(at.pointee.sa_family) == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(at, size, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            return String(cString: text).split(separator: "%").first.map(String.init)
        }
        var all: [Address] = [], next = first
        while let one = next {
            next = one.pointee.ifa_next
            guard one.pointee.ifa_flags & UInt32(IFF_UP) != 0, let address = said(one.pointee.ifa_addr) else { continue }
            // A mask does not always say which family it is of.
            var mask = ""
            if let at = one.pointee.ifa_netmask {
                if address.contains(":") { at.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { mask = text($0.pointee.sin6_addr, AF_INET6) } }
                else { at.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { mask = text($0.pointee.sin_addr, AF_INET) } }
            }
            all.append(Address(String(cString: one.pointee.ifa_name), address, mask))
        }
        return NetworkHere(all)
    }

    /// The range an address is of. Nil for one the phone made up for itself.
    private static func range(_ one: Address) -> String? {
        guard let bytes = bytes(one.address), let mask = Self.bytes(one.mask), mask.count == bytes.count else { return nil }
        if bytes.count == 4 { if bytes[0] == 169 && bytes[1] == 254 || bytes[0] == 192 && bytes[1] == 0 && bytes[2] == 0 || bytes[0] == 127 { return nil } }
        else if bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80 || bytes.dropLast().allSatisfy({ $0 == 0 }) { return nil }
        let start = zip(bytes, mask).map { $0 & $1 }, length = mask.reduce(0) { $0 + $1.nonzeroBitCount }
        return start.withUnsafeBytes { at in
            bytes.count == 4 ? text(at.loadUnaligned(as: in_addr.self), AF_INET) : text(at.loadUnaligned(as: in6_addr.self), AF_INET6)
        } + "/\(length)"
    }

    /// 100.64.0.0/10 and fd7a:115c:a1e0::/48.
    private static func isTailscale(_ host: String) -> Bool {
        guard let bytes = bytes(host.trimmingCharacters(in: ["[", "]"])) else { return false }
        return bytes.count == 4 ? bytes[0] == 100 && bytes[1] & 0xc0 == 64 : bytes.starts(with: [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0])
    }

    private static func bytes(_ text: String) -> [UInt8]? {
        var four = in_addr(), six = in6_addr()
        if inet_pton(AF_INET, text, &four) == 1 { return withUnsafeBytes(of: four) { Array($0) } }
        if inet_pton(AF_INET6, text, &six) == 1 { return withUnsafeBytes(of: six) { Array($0) } }
        return nil
    }

    private static func text<A>(_ address: A, _ family: Int32) -> String {
        var address = address, out = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(family, &address, &out, socklen_t(out.count)) != nil else { return "" }
        return String(cString: out)
    }
}

extension Shelf {
    /// Whether this is what VoxCarrel or Audiobookshelf says to a knock (`/ping`), and not the page of a hotel's Wi-Fi.
    public static func isServer(_ answer: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: answer)) as? [String: Any])?["success"] as? Bool == true
    }
}

extension Connection {
    /// What the listener said about using it on a network, the newest hundred of each.
    public mutating func say(yes: Bool, on network: String) {
        let used = (networks ?? []).filter { $0 != network }, not = (notOn ?? []).filter { $0 != network }
        networks = Array((yes ? used + [network] : used).suffix(100))
        notOn = Array((yes ? not : not + [network]).suffix(100))
    }
}

/// Tells a change of network from the same one said again: out on mobile data iOS says every few seconds that it is there.
public struct NetworkChanges: Sendable {
    private struct Seen: Equatable { var here: NetworkHere, wifi: Bool, costly: Bool }
    private var last: Seen?

    public init() {}

    /// Whether the phone is on another network than last time, or on one again after none. Being on none is not a change to act on.
    public mutating func changed(to here: NetworkHere, up: Bool, wifi: Bool, costly: Bool) -> Bool {
        guard up else { last = nil; return false }
        let seen = Seen(here: here, wifi: wifi, costly: costly)
        defer { last = seen }
        return seen != last
    }
}
