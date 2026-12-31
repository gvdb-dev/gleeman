import Foundation
import Testing
@testable import GleemanKit

struct WiFiDropTests {
    @Test func readsTheRequestLineTheQueryAndTheHeaders() throws {
        let raw = "PUT /files?name=Walden%20One.m4b&book=&part=1&of=1 HTTP/1.1\r\nHost: 192.168.1.24:8080\r\nContent-Length: 1200\r\nX-Gleeman-Code: 4821\r\n\r\n"
        let head = try #require(RequestHead(Data(raw.utf8)))
        #expect(head.method == "PUT")
        #expect(head.path == "/files")
        #expect(head.query["name"] == "Walden One.m4b")
        #expect(head.query["book"] == "")
        #expect(head.header("content-length") == "1200")
        #expect(head.header("X-GLEEMAN-CODE") == "4821")
        #expect(head.length == 1200)
    }

    @Test func aBrokenRequestIsNil() {
        #expect(RequestHead(Data("nonsense\r\n\r\n".utf8)) == nil)
        #expect(RequestHead(Data("GET / HTTP/1.1\r\nHost: x".utf8)) == nil)
    }

    @Test func theEndOfTheHeadIsFound() {
        let data = Data("GET / HTTP/1.1\r\nHost: x\r\n\r\nbody".utf8)
        #expect(RequestHead.end(in: data) == data.count - 4)
        #expect(RequestHead.end(in: Data("GET / HTTP/1.1\r\n".utf8)) == nil)
    }

    @Test func aFileNameCannotLeaveItsFolder() {
        #expect(DropName.safe("../../etc/passwd") == "passwd")
        #expect(DropName.safe("Leaves of Grass/01 Song.mp3") == "01 Song.mp3")
        #expect(DropName.safe("  .hidden.m4b") == "hidden.m4b")
        #expect(DropName.safe("") == nil)
        #expect(DropName.safe("..") == nil)
    }

    @Test func onlyAudiobookFilesAreTaken() {
        #expect(DropName.isAudio("Walden.M4B"))
        #expect(DropName.isAudio("01 Song.mp3"))
        #expect(DropName.isAudio("one.m4a"))
        #expect(!DropName.isAudio("cover.jpg"))
        #expect(!DropName.isAudio("notes.txt"))
    }

    @Test func theCodeIsFourDigitsAndTenWrongTriesCloseTheDoor() {
        var door = DropDoor(code: "4821")
        #expect(door.code.count == 4)
        let right = door.check("4821")
        #expect(right)
        var wrongs: [Bool] = []
        for _ in 0..<9 { wrongs.append(door.check("0000")) }
        #expect(wrongs.allSatisfy { !$0 })
        #expect(!door.closed)
        let tenth = door.check("0000")
        #expect(!tenth)
        #expect(door.closed)
        let late = door.check("4821")
        #expect(!late)
        let fresh = DropDoor().code
        #expect(fresh.allSatisfy { $0.isNumber })
    }

    @Test func aFileOnItsOwnIsABookAtOnce() {
        var shelf = DropShelf()
        let url = URL(fileURLWithPath: "/tmp/Walden.m4b")
        let book = shelf.arrived(url, book: "", part: 1, of: 1)
        #expect(book.whole == [url])
    }

    @Test func aFolderIsOneBookOnceEveryPartIsIn() {
        var shelf = DropShelf()
        let one = URL(fileURLWithPath: "/tmp/01.mp3"), two = URL(fileURLWithPath: "/tmp/02.mp3"), three = URL(fileURLWithPath: "/tmp/03.mp3")
        let a = shelf.arrived(two, book: "Leaves of Grass", part: 2, of: 3)
        let b = shelf.arrived(one, book: "Leaves of Grass", part: 1, of: 3)
        let c = shelf.arrived(three, book: "Leaves of Grass", part: 3, of: 3)
        #expect(a.whole == nil && b.whole == nil)
        #expect(c.whole == [one, two, three] && c.left.isEmpty)
        // A second folder with the same name starts afresh.
        let again = shelf.arrived(one, book: "Leaves of Grass", part: 1, of: 2)
        #expect(again.whole == nil)
    }

    /// One part of "Disc 1" never came. The next book sent as "Disc 1" was mixed with what was left of the first.
    @Test func whatIsLeftOfAFailedSendingIsNotMixedWithTheNext() {
        var shelf = DropShelf()
        func file(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name).mp3") }
        _ = shelf.arrived(file("a2"), book: "Disc 1", part: 2, of: 3, drop: "a")
        _ = shelf.arrived(file("a3"), book: "Disc 1", part: 3, of: 3, drop: "a")
        let first = shelf.arrived(file("b1"), book: "Disc 1", part: 1, of: 3, drop: "b")
        #expect(first.whole == nil && Set(first.left) == [file("a2"), file("a3")], "and its files can be deleted")
        _ = shelf.arrived(file("b2"), book: "Disc 1", part: 2, of: 3, drop: "b")
        #expect(shelf.arrived(file("b3"), book: "Disc 1", part: 3, of: 3, drop: "b").whole == [file("b1"), file("b2"), file("b3")])
        _ = shelf.arrived(file("c1"), book: "Disc 1", part: 1, of: 2)
        #expect(shelf.arrived(file("d1"), book: "Disc 1", part: 1, of: 2).left == [file("c1")], "a part sent again takes the place of the first")
        #expect(shelf.emptied() == [file("d1")])
        #expect(shelf.emptied().isEmpty)
    }

    /// A length below nothing, sent by anyone on the Wi-Fi, is read as no body: taking that many bytes would end the app.
    @Test func aLengthBelowNothingIsNoBody() throws {
        let head = try #require(RequestHead(Data("POST /pair HTTP/1.1\r\nContent-Length: -5\r\n\r\n".utf8)))
        #expect(head.length == 0)
    }

    /// "CD1/01.mp3" and "CD2/01.mp3" come as two files called 01.mp3: the second took the place of the first.
    @Test func filesOfOneNameInOneBookAreAllKept() {
        let names = DropShelf.names(["01.mp3", "02.mp3", "01.mp3", "02.MP3"])
        #expect(names == ["1 01.mp3", "2 02.mp3", "3 01.mp3", "4 02.MP3"])
        #expect(Parts.groups(names.map { Part(name: $0) }).map { $0.map(\.name) } == [names], "one book, in the order sent")
        #expect(DropShelf.names(["01.mp3", "02.mp3"]) == ["01.mp3", "02.mp3"], "names of their own are left alone")
    }

    /// A part below the smallest number there is, less one, ended the app.
    @Test func onlyAPartOfTheBookIsTaken() {
        #expect(DropPart(part: nil, of: nil) == DropPart(part: "1", of: "1"))
        #expect(DropPart(part: "3", of: "12")?.part == 3)
        for (part, of) in [("0", "2"), ("3", "2"), ("-9223372036854775808", "2"), ("1", "0"), ("1", "9999999"), ("x", "2")] {
            #expect(DropPart(part: part, of: of) == nil)
        }
    }

    @Test func roomIsAskedForBeforeAFileIsTaken() {
        #expect(DropRoom.has(1_000_000_000, free: 2_000_000_000))
        #expect(!DropRoom.has(1_900_000_000, free: 2_000_000_000), "some is left for the phone")
        #expect(!DropRoom.has(.max, free: 2_000_000_000))
        #expect(!DropRoom.has(5, free: 0))
    }

    @Test func aNameHasNothingThatCannotBeSeen() {
        #expect(DropName.safe("Emma\u{0}.m4b") == "Emma.m4b")
        #expect(DropName.safe("\u{0}") == nil)
    }

    /// Its screen is closed: the code that was right opens nothing any more.
    @Test func aShutDoorTakesNoCode() {
        var door = DropDoor(code: "4821")
        let before = door.check("4821")
        door.shut()
        let after = door.check("4821")
        #expect(before && !after && door.closed)
    }
}
