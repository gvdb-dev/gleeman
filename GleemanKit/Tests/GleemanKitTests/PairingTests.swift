import Foundation
import Testing
@testable import GleemanKit

/// A Mac on the same Wi-Fi allowed once on the phone, then sending with its key in place of the code.
struct PairingTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let mac = PairAsker(app: "AudioBar", device: "MacBook Pro", id: "mac-1")

    /// Python's hmac.new(b"the-key", b"00112233445566778899aabbccddeeff", hashlib.sha256).hexdigest()
    static let expectedProof = "bccfe2cc6d14a4d24243d2cfc7dfce1b3aa98ef1fe24c3592e9ce70282edd879"

    private func state(_ answer: (status: Int, body: Data)) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: answer.body)) ?? [:]
    }

    @Test func readsWhoAsks() throws {
        let asker = try #require(PairAsker(json: Data(#"{"app":"AudioBar","device":" MacBook Pro ","id":"A1B2"}"#.utf8)))
        #expect(asker == PairAsker(app: "AudioBar", device: "MacBook Pro", id: "A1B2"))
        #expect(PairAsker(json: Data(#"{"app":"AudioBar","device":"MacBook Pro"}"#.utf8)) == nil)
        #expect(PairAsker(json: Data(#"{"app":"AudioBar","device":"","id":"x"}"#.utf8)) == nil)
        #expect(PairAsker(json: Data(#"{"app":"AudioBar","device":"Two\nlines","id":"x"}"#.utf8)) == nil)
        #expect(PairAsker(json: Data(("{\"app\":\"AudioBar\",\"device\":\"" + String(repeating: "x", count: 61) + "\",\"id\":\"x\"}").utf8)) == nil)
        #expect(PairAsker(json: Data("nonsense".utf8)) == nil)
    }

    @Test func askedThenAllowedGivesTheKeyOnce() throws {
        var desk = PairDesk(me: "phone-1")
        let asked = desk.ask(mac, now: start, number: "4821", request: "r1")
        let answer = desk.answer(asked)
        #expect(answer.status == 200)
        #expect(state(answer) == ["request": "r1", "number": "4821", "id": "phone-1"])
        #expect(desk.waiting(start).map(\.id) == ["r1"])
        let pending = desk.look("r1", now: start)
        #expect(state(pending) == ["state": "pending"])

        let made = desk.allow("r1", now: start + 5, key: "k1")
        let allowed = try #require(made)
        #expect(allowed == AllowedMac(id: "mac-1", device: "MacBook Pro", app: "AudioBar", key: "k1", allowed: start + 5))
        #expect(desk.waiting(start + 5).isEmpty)
        let given = desk.look("r1", now: start + 6)
        #expect(state(given) == ["state": "allowed", "key": "k1"])
        let again = desk.look("r1", now: start + 7)
        #expect(again.status == 404)
        #expect(state(again)["key"] == nil)
    }

    @Test func anUnknownRequestIsNotFound() {
        var desk = PairDesk(me: "phone-1")
        let looked = desk.look("nope", now: start)
        #expect(looked.status == 404)
    }

    @Test func oneRequestWaitsForEachDevice() {
        var desk = PairDesk(me: "phone-1")
        let first = desk.ask(mac, now: start, number: "4821", request: "r1")
        let second = desk.ask(mac, now: start + 10, number: "1111", request: "r2")
        #expect(first == second)
        #expect(desk.waiting(start + 10).count == 1)
        let other = desk.ask(PairAsker(app: "AudioBar", device: "Mac mini", id: "mac-2"), now: start + 10, number: "2222", request: "r3")
        #expect(desk.answer(other).status == 200)
        #expect(desk.waiting(start + 10).map(\.id) == ["r1", "r3"])
    }

    @Test func aRequestLapsesAfterAMinute() {
        var desk = PairDesk(me: "phone-1")
        _ = desk.ask(mac, now: start, number: "4821", request: "r1")
        #expect(desk.waiting(start + 59).count == 1)
        #expect(desk.waiting(start + 60).isEmpty)
        let lapsed = desk.look("r1", now: start + 60)
        #expect(state(lapsed) == ["state": "lapsed"])
        let late = desk.allow("r1", now: start + 61)
        #expect(late == nil)
        // Lapsed, so the same Mac can ask again at once.
        let again = desk.ask(mac, now: start + 61, number: "1234", request: "r2")
        #expect(state(desk.answer(again)) == ["request": "r2", "number": "1234", "id": "phone-1"])
    }

    @Test func afterDontAllowTheSameDeviceIsNotAskedAboutForTenMinutes() {
        var desk = PairDesk(me: "phone-1")
        _ = desk.ask(mac, now: start, number: "4821", request: "r1")
        desk.refuse("r1", now: start + 3)
        let refused = desk.look("r1", now: start + 4)
        #expect(state(refused) == ["state": "refused"])
        #expect(desk.waiting(start + 4).isEmpty)
        let soon = desk.ask(mac, now: start + 3 + 599, request: "r2")
        #expect(soon == .turnedAway)
        #expect(desk.answer(soon).status == 429)
        #expect(desk.waiting(start + 3 + 599).isEmpty)
        // Another Mac is still asked about.
        let other = desk.ask(PairAsker(app: "AudioBar", device: "Mac mini", id: "mac-2"), now: start + 10)
        #expect(desk.answer(other).status == 200)
        let later = desk.ask(mac, now: start + 3 + 600, number: "5555", request: "r3")
        #expect(state(desk.answer(later)) == ["request": "r3", "number": "5555", "id": "phone-1"])
    }

    /// Closing the screen and opening it again does not forget a Don't Allow, but does end what was waiting.
    @Test func closingThePageKeepsTheNo() {
        var desk = PairDesk(me: "phone-1")
        _ = desk.ask(mac, now: start, number: "4821", request: "r1")
        desk.refuse("r1", now: start + 1)
        let other = PairAsker(app: "AudioBar", device: "Mac mini", id: "mac-2")
        _ = desk.ask(other, now: start + 2, number: "1111", request: "r2")
        desk.closed(now: start + 3)
        #expect(desk.waiting(start + 4).isEmpty)
        let lapsed = desk.look("r2", now: start + 4)
        #expect(state(lapsed) == ["state": "lapsed"])
        let again = desk.ask(mac, now: start + 5)
        #expect(again == .turnedAway)
        let fresh = desk.ask(other, now: start + 5, number: "2222", request: "r3")
        #expect(state(desk.answer(fresh)) == ["request": "r3", "number": "2222", "id": "phone-1"])
    }

    @Test func aCrowdedNetworkCannotFillTheScreen() {
        var desk = PairDesk(me: "phone-1")
        for index in 0..<PairDesk.most { _ = desk.ask(PairAsker(app: "x", device: "Mac \(index)", id: "id-\(index)"), now: start) }
        let more = desk.ask(PairAsker(app: "x", device: "One more", id: "id-more"), now: start)
        #expect(more == .turnedAway)
        #expect(desk.waiting(start).count == PairDesk.most)
    }

    @Test func aRequestAnsweredOnceCannotBeAnsweredAgain() {
        var desk = PairDesk(me: "phone-1")
        _ = desk.ask(mac, now: start, number: "4821", request: "r1")
        desk.refuse("r1", now: start + 1)
        let late = desk.allow("r1", now: start + 2)
        #expect(late == nil)
        let looked = desk.look("r1", now: start + 3)
        #expect(state(looked) == ["state": "refused"])
    }

    @Test func theNumberIsFourDigitsAndTheKeyIsLong() {
        var desk = PairDesk(me: "phone-1")
        guard case .asked(let request) = desk.ask(mac, now: start) else { Issue.record("not asked"); return }
        #expect(request.number.count == 4 && request.number.allSatisfy(\.isNumber))
        #expect(request.id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" })
        let key = AllowedMac.newKey()
        #expect(key.count == 64 && key.allSatisfy(\.isHexDigit))
        #expect(key != AllowedMac.newKey())
    }

    @Test func aKeyOpensOnlyForItsOwnMac() {
        let macs = [AllowedMac(id: "a", device: "A", app: "AudioBar", key: "aaaa", allowed: start), AllowedMac(id: "b", device: "B", app: "AudioBar", key: "bbbb", allowed: start)]
        #expect(AllowedMac.with(id: "b", key: "bbbb", in: macs)?.id == "b")
        #expect(AllowedMac.with(id: "a", key: "bbbb", in: macs) == nil)
        #expect(AllowedMac.with(id: "b", key: "bbb", in: macs) == nil)
        #expect(AllowedMac.with(id: "b", key: "bbbbb", in: macs) == nil)
        #expect(AllowedMac.with(id: "b", key: "", in: macs) == nil)
        #expect(AllowedMac.with(id: nil, key: "bbbb", in: macs) == nil)
        #expect(AllowedMac.with(id: "c", key: "bbbb", in: macs) == nil)
    }

    @Test func wrongKeysAndWrongCodesShareTheTenTries() {
        let macs = [AllowedMac(id: "a", device: "A", app: "AudioBar", key: "right-key", allowed: start)]
        var door = DropDoor(code: "4821")
        let first = door.check(mac: "a", key: "right-key", allowed: macs)
        #expect(first?.id == "a")
        for _ in 0..<5 { _ = door.check("0000") }
        for _ in 0..<4 { let wrong = door.check(mac: "a", key: "wrong", allowed: macs); #expect(wrong == nil) }
        #expect(!door.closed)
        let none = door.check(mac: "a", key: nil, allowed: macs)
        #expect(none == nil)
        #expect(door.closed)
        let shut = door.check(mac: "a", key: "right-key", allowed: macs)
        #expect(shut == nil)
        let late = door.check("4821")
        #expect(!late)
    }

    /// The Mac took its request back: the notice goes, and it can no longer be allowed.
    @Test func aRequestTakenBackIsGone() {
        var desk = PairDesk(me: "phone-1")
        _ = desk.ask(mac, now: start, number: "4821", request: "r1")
        let taken = desk.withdraw("r1", now: start + 2)
        #expect(taken)
        #expect(desk.waiting(start + 2).isEmpty)
        let allowed = desk.allow("r1", now: start + 3)
        #expect(allowed == nil)
        let looked = desk.look("r1", now: start + 3)
        #expect(looked.status == 404)
        let again = desk.withdraw("r1", now: start + 4)
        #expect(!again)
        // Taking it back is not a no: the same Mac can ask again at once.
        let fresh = desk.ask(mac, now: start + 5, number: "1111", request: "r2")
        #expect(state(desk.answer(fresh)) == ["request": "r2", "number": "1111", "id": "phone-1"])
        // An answered request cannot be taken back.
        desk.refuse("r2", now: start + 6)
        let late = desk.withdraw("r2", now: start + 7)
        #expect(!late)
    }

    /// The phone shows it holds the Mac's key without sending it, as AudioBar checks before sending.
    @Test func helloProvesTheKey() throws {
        let macs = [AllowedMac(id: "A1B2-MAC", device: "MacBook Pro", app: "AudioBar", key: "the-key", allowed: start)]
        let nonce = "00112233445566778899aabbccddeeff"
        let answer = AllowedMac.hello(Data(#"{"id":"A1B2-MAC","nonce":"\#(nonce)"}"#.utf8), in: macs)
        #expect(answer.status == 200)
        // HMAC-SHA256("the-key", "00112233445566778899aabbccddeeff"), worked out apart from this code.
        #expect(state(answer) == ["proof": Self.expectedProof])
        #expect(AllowedMac.hello(Data(#"{"id":"someone-else","nonce":"\#(nonce)"}"#.utf8), in: macs).status == 404)
        #expect(AllowedMac.hello(Data(#"{"id":"A1B2-MAC","nonce":"not hex"}"#.utf8), in: macs).status == 400)
        #expect(AllowedMac.hello(Data(#"{"id":"A1B2-MAC"}"#.utf8), in: macs).status == 400)
        #expect(AllowedMac.hello(Data("nonsense".utf8), in: macs).status == 400)
    }

    @Test func aRemovedMacsKeyNoLongerOpens() {
        var door = DropDoor(code: "4821")
        let gone = door.check(mac: "a", key: "right-key", allowed: [])
        #expect(gone == nil)
    }
}
