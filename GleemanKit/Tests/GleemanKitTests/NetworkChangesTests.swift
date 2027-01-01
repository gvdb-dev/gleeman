import Testing
@testable import GleemanKit

struct NetworkChangesTests {
    private let mobile = NetworkHere([.init("pdp_ip0", "10.1.2.3", "255.255.255.255")])
    private let home = NetworkHere([.init("en0", "192.168.1.20", "255.255.255.0"), .init("pdp_ip0", "10.1.2.3", "255.255.255.255")])

    /// Out on mobile data iOS says every few seconds that the network is there. That is not a change of network.
    @Test func theSameNetworkSaidAgainIsNoChange() {
        var seen = NetworkChanges()
        let said1 = seen.changed(to: mobile, up: true, wifi: false, costly: true); #expect(said1)
        for _ in 0..<200 { let said2 = seen.changed(to: mobile, up: true, wifi: false, costly: true); #expect(!said2) }
    }

    @Test func comingHomeIsAChange() {
        var seen = NetworkChanges()
        _ = seen.changed(to: mobile, up: true, wifi: false, costly: true)
        let said3 = seen.changed(to: home, up: true, wifi: true, costly: false); #expect(said3)
        let said4 = seen.changed(to: home, up: true, wifi: true, costly: false); #expect(!said4)
        let said5 = seen.changed(to: mobile, up: true, wifi: false, costly: true); #expect(said5)
    }

    /// The phone can say it is on Wi-Fi before its addresses are there, or the other way round.
    @Test func wiFiIsAChangeBeforeItsAddressIsKnown() {
        var seen = NetworkChanges()
        _ = seen.changed(to: mobile, up: true, wifi: false, costly: true)
        let said6 = seen.changed(to: mobile, up: true, wifi: true, costly: false); #expect(said6)
        let said7 = seen.changed(to: home, up: true, wifi: true, costly: false); #expect(said7)
    }

    /// What failed for want of a network is tried again as soon as there is one, and not while there is none.
    @Test func theSameNetworkBackAfterNoneIsAChange() {
        var seen = NetworkChanges()
        _ = seen.changed(to: home, up: true, wifi: true, costly: false)
        let said8 = seen.changed(to: NetworkHere([]), up: false, wifi: false, costly: false); #expect(!said8)
        let said9 = seen.changed(to: home, up: true, wifi: true, costly: false); #expect(said9)
    }

    @Test func tailscaleTurnedOnIsAChange() {
        var seen = NetworkChanges()
        _ = seen.changed(to: mobile, up: true, wifi: false, costly: true)
        let on = NetworkHere([.init("pdp_ip0", "10.1.2.3", "255.255.255.255"), .init("utun4", "100.100.1.2", "255.255.255.255")])
        let said10 = seen.changed(to: on, up: true, wifi: false, costly: true); #expect(said10)
    }
}
