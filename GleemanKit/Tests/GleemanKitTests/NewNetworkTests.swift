import Foundation
import Testing
@testable import GleemanKit

/// A server without https cannot show who it is, so the sign-in goes there only on networks the listener said yes to.
@MainActor struct NewNetworkTests {
    let home = NetworkHere([.init("en0", "192.168.1.23", "255.255.255.0"), .init("pdp_ip0", "10.4.5.6", "255.255.255.255")])
    let mac = URL(string: "http://192.168.1.20:8085")!

    @Test func aNetworkIsKnownByItsRangeOfAddresses() {
        #expect(home.name == "192.168.1.0/24")
        #expect(NetworkHere([.init("en0", "192.168.1.99", "255.255.255.0")]).name == home.name, "another number on the same network")
        #expect(NetworkHere([.init("en0", "10.0.7.9", "255.255.252.0")]).name == "10.0.4.0/22")
        #expect(NetworkHere([.init("pdp_ip0", "10.4.5.6", "255.255.255.255")]).name == NetworkHere.mobile)
        #expect(NetworkHere([.init("lo0", "127.0.0.1", "255.0.0.0")]).name == nil)
        #expect(NetworkHere([.init("en0", "fe80::1", "ffff:ffff:ffff:ffff::"), .init("en0", "2001:db8:1:2:aaaa::1", "ffff:ffff:ffff:ffff::")]).name == "2001:db8:1:2::/64")
        #expect(NetworkHere([.init("en0", "192.0.0.2", "255.255.255.255"), .init("en0", "2001:db8:1:2::9", "ffff:ffff:ffff:ffff::")]).name == "2001:db8:1:2::/64", "an address made up by the phone")
    }

    /// A cable to a Mac gives the phone a second address of its own making.
    @Test func aCableDoesNotMakeItANewNetwork() {
        #expect(NetworkHere([.init("en0", "192.168.1.23", "255.255.255.0"), .init("en2", "169.254.3.4", "255.255.0.0")]).name == home.name)
    }

    @Test func thePhonesOwnHotspotChangesNothing() {
        let shared = NetworkHere.Address("bridge100", "172.20.10.1", "255.255.255.240")
        #expect(NetworkHere([.init("en0", "192.168.1.23", "255.255.255.0"), shared]).name == home.name)
        #expect(NetworkHere([.init("pdp_ip0", "10.4.5.6", "255.255.255.255"), shared]).name == NetworkHere.mobile)
    }

    /// What was asked goes along with a redirect, a renewal and a password too.
    @Test func aRedirectStaysWithTheServer() {
        func follows(_ a: String, _ b: String) -> Bool { SignIns.mayFollow(from: URL(string: a)!, to: URL(string: b)!) }
        #expect(follows("http://books.example.com/login", "http://BOOKS.example.com/login/") && follows("https://a.com/x", "https://a.com:443/y"))
        #expect(follows("http://a.com/login", "https://a.com/login"), "to https at the same server")
        #expect(!follows("https://a.com/x", "http://a.com/x") && !follows("http://a.com/x", "http://b.com/x") && !follows("http://a.com:80/x", "http://a.com:81/x"))
        #expect(!follows("http://a.com/x", "https://b.com/x") && !follows("https://a.com/x", "https://a.com:8443/x"))
    }

    @Test func onlyAServerOfItsKindAnswersTheKnock() {
        #expect(Shelf.isServer(Data(#"{"success":true}"#.utf8)))
        #expect(!Shelf.isServer(Data("<html>Welcome to the hotel</html>".utf8)) && !Shelf.isServer(Data(#"{"success":false}"#.utf8)) && !Shelf.isServer(Data()))
    }

    @Test func withoutHttpsOnlyWhereTheListenerSaidYes() {
        #expect(!home.allows(mac, seen: nil) && !home.allows(mac, seen: ["10.0.4.0/22"]))
        #expect(home.allows(mac, seen: ["192.168.1.0/24"]))
        #expect(!home.allows(URL(string: "HTTP://books.example.com")!, seen: nil))
        #expect(home.allows(URL(string: "HTTPS://books.example.com")!, seen: nil), "https says who it is")
        #expect(!NetworkHere([]).allows(mac, seen: ["192.168.1.0/24"]), "no network at all")
    }

    /// Tailscale says who is at the other end by itself, but only while it is on.
    @Test func overTailscaleNothingIsAsked() {
        let on = NetworkHere([.init("en0", "10.0.7.9", "255.255.252.0"), .init("utun4", "100.80.1.2", "255.255.255.255")])
        let off = NetworkHere([.init("en0", "10.0.7.9", "255.255.252.0")]), other = NetworkHere([.init("en0", "10.0.7.9", "255.255.252.0"), .init("utun4", "10.9.0.2", "255.255.255.255")])
        for there in ["http://100.64.0.7:8085", "http://mac.tail1234.ts.net:8085", "http://[fd7a:115c:a1e0::7]:8085"] {
            let url = URL(string: there)!
            #expect(on.allows(url, seen: nil) && !off.allows(url, seen: nil) && !other.allows(url, seen: nil), "\(there)")
        }
        #expect(!on.allows(mac, seen: nil), "a home address does not go through it")
        #expect(!on.allows(URL(string: "http://100.200.0.7")!, seen: nil) && !on.allows(URL(string: "http://100.64.0.7.example.com")!, seen: nil) && !on.allows(URL(string: "http://evilts.net")!, seen: nil))
        #expect(!NetworkHere([.init("en0", "100.80.1.2", "255.255.0.0")]).allows(URL(string: "http://100.64.0.7")!, seen: nil), "a network with such numbers is not Tailscale")
    }

    @Test func neitherThePassNorItsRenewalGoesOutWhereItMayNot() async throws {
        var asked = 0, allowed = false
        let pass = ShelfPass(access: "a", renewal: "long")
        let sent = Count()
        let signIns = SignIns(read: { _ in pass }, write: { _, _ in }, send: { _ in await sent.add(); return (Data(), 401) }, allows: { _, _ in asked += 1; return allowed })
        let request = URLRequest(url: mac)
        #expect(try await signIns.ask(UUID(), at: mac) { _ in request } == nil)
        await #expect(throws: StepTrouble.unreachable) { try await signIns.renew(UUID(), after: "a", at: mac) }
        #expect(await sent.n == 0 && asked == 2)
        allowed = true
        await #expect(throws: StepTrouble.refused) { try await signIns.ask(UUID(), at: mac) { _ in request } }
        #expect(await sent.n == 2)
    }

    /// The phone changed networks between the question and the renewal.
    @Test func itIsLookedAtAgainBeforeTheRenewal() async throws {
        let sent = Count()
        var times = 0
        let pass = ShelfPass(access: "a", renewal: "long")
        let signIns = SignIns(read: { _ in pass }, write: { _, _ in }, send: { _ in await sent.add(); return (Data(), 401) }, allows: { _, _ in times += 1; return times == 1 })
        let request = URLRequest(url: mac)
        await #expect(throws: StepTrouble.unreachable) { try await signIns.ask(UUID(), at: mac) { _ in request } }
        #expect(await sent.n == 1)
    }

    @Test func aConnectionKeepsWhereItIsUsed() throws {
        var one = Connection(kind: .voxcarrel, name: "Mac", addresses: [mac], user: "")
        one.say(yes: true, on: "a"); one.say(yes: false, on: "b")
        #expect(one.networks == ["a"] && one.notOn == ["b"])
        one.say(yes: true, on: "b"); one.say(yes: true, on: "b")
        #expect(one.networks == ["a", "b"] && one.notOn == [])
        one.say(yes: false, on: "a")
        #expect(one.networks == ["b"] && one.notOn == ["a"])
        for n in 0..<200 { one.say(yes: true, on: "n\(n)") }
        #expect(one.networks?.count == 100 && one.networks?.last == "n199")
        #expect(try JSONDecoder().decode(Connection.self, from: JSONEncoder().encode(one)) == one)
    }

    private actor Count { var n = 0; func add() { n += 1 } }
}
