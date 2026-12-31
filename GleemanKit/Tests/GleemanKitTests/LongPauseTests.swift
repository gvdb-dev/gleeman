import AVFoundation
import Synchronization
import Testing
@testable import GleemanKit

@Suite struct LongPauseTests {
    private let rate = 8000.0
    /// Parts of sound, each some seconds at a level in dB. A little noise, so no two frames are alike.
    private func sound(_ parts: [(seconds: Double, db: Double)]) -> [Float] {
        var seed: UInt64 = 7, out: [Float] = []
        for part in parts {
            let level = pow(10, part.db / 20) * 1.7
            for _ in 0..<Int(part.seconds * rate) {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                out.append(Float((Double(seed >> 33) / Double(1 << 31) * 2 - 1) * level))
            }
        }
        return out
    }
    private func close(_ found: [ClosedRange<Double>], _ wanted: [ClosedRange<Double>]) -> Bool {
        found.count == wanted.count && zip(found, wanted).allSatisfy { abs($0.lowerBound - $1.lowerBound) < 0.03 && abs($0.upperBound - $1.upperBound) < 0.03 }
    }

    @Test func aFileThatCannotBeReadIsPassedOverForNowOnly() throws {
        let files = ["1.mp3", "2.mp3", "3.mp3"].map { BookFile(name: $0, duration: 100, fingerprint: $0) }, folder = try emptyFolder()
        var cuts = PauseCuts(files: files, cuts: [], searched: [])
        cuts.add([10...11], searched: 0...100)
        cuts.pass(over: 100...200)
        #expect(cuts.next(from: 50, in: files)?.file == 2)
        cuts.add([], searched: 200...300)
        #expect(cuts.next(from: 50, in: files) == nil && cuts.isWhole(300))
        try cuts.write(folder)
        let kept = try #require(PauseCuts.read(folder, files: files))
        #expect(kept.next(from: 0, in: files)?.file == 1, "tried again another time")
        #expect(kept.cuts == [10...11])
    }

    @Test func aFileWithAnAbsurdSampleRateIsLeftAlone() async throws {
        let url = try emptyFolder().appending(path: "odd.wav"), rate = 192_000.0
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)), buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 19_200))
        buffer.frameLength = 19_200
        do { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }
        // The header says another rate than the one it was written with.
        func bytes(_ rate: UInt32) -> Data { withUnsafeBytes(of: rate.littleEndian) { Data($0) } }
        var data = try Data(contentsOf: url)
        data.replaceSubrange(try #require(data.range(of: bytes(192_000))), with: bytes(1_000_000))
        try data.write(to: url)
        try #require(try AVAudioFile(forReading: url).processingFormat.sampleRate == 1_000_000)
        let read = Mutex(false)
        #expect(await LongPauses.cuts(in: url, offset: 0, rest: { _ in }) { try $0.read(into: $1); read.withLock { $0 = true } } == [])
        #expect(!read.withLock { $0 })
    }

    @Test func aLongSilenceIsFoundWhereItIs() {
        let found = LongPauses.find(in: sound([(4, -20), (1.5, -70), (4, -20), (0.3, -70), (4, -20)]), rate: rate, offset: 100)
        #expect(close(found, [104...105.5]))
    }

    @Test func aHissyRecordingHasItsPausesToo() {
        #expect(close(LongPauses.find(in: sound([(4, -20), (1.5, -52), (4, -20), (1.2, -53), (3, -20)]), rate: rate, offset: 0), [4...5.5, 9.5...10.7]))
    }

    /// A volunteer's room, 27 dB under the voice, as in the sample that comes with the app.
    @Test func aNoisyRoomHasItsPausesToo() {
        #expect(close(LongPauses.find(in: sound([(4, -27), (1.5, -54), (4, -27), (1.2, -54), (3, -27)]), rate: rate, offset: 0), [4...5.5, 9.5...10.7]))
        // Something soft over that noise is heard.
        #expect(close(LongPauses.find(in: sound([(4, -27), (1.5, -54), (2, -45), (4, -27)]), rate: rate, offset: 0), [4...5.5]))
    }

    /// A soft voice, a whisper or music is something to hear, and is never hurried.
    @Test func whatIsSoftIsNotSilence() {
        #expect(LongPauses.find(in: sound([(10, -20), (3, -42), (10, -20)]), rate: rate, offset: 0).isEmpty)
        #expect(LongPauses.find(in: sound([(10, -20), (3, -44), (2, -80), (10, -20)]), rate: rate, offset: 0).allSatisfy { $0.lowerBound > 12.9 })
        #expect(LongPauses.find(in: sound([(20, -25)]), rate: rate, offset: 0).isEmpty)
    }

    @Test func nothingAndAllSilenceAreNoTrouble() {
        #expect(LongPauses.find(in: [], rate: rate, offset: 0).isEmpty)
        #expect(LongPauses.find(in: [Float](repeating: 0, count: 80_000), rate: rate, offset: 0).isEmpty)
    }

    /// Most of a minute can be silence, as at the end of a part.
    @Test func aStretchThatIsMostlySilence() {
        #expect(close(LongPauses.find(in: sound([(20, -20), (30, -75), (10, -20)]), rate: rate, offset: 0), [20...50]))
    }

    @Test func aLongPauseIsShorterAndAnOrdinaryOneIsAsItWas() throws {
        #expect(LongPauses.cut(10...10.6) == nil && LongPauses.cut(10...10.7) == nil)
        var before = 0.6
        for length in [0.8, 1, 1.5, 2, 3, 4] {
            let cut = try #require(LongPauses.cut(10...(10 + length)))
            let left = length - (cut.upperBound - cut.lowerBound)
            // A longer pause is still the longer one, and the voice always has a moment before it.
            #expect(left > before && left <= 1.3 && 10 + length - cut.upperBound >= 0.33 && cut.lowerBound > 10.25)
            before = left
        }
        #expect(abs(30 - LongPauses.cut(0...30)!.upperBound + LongPauses.cut(0...30)!.lowerBound - 1.3) < 0.001)
    }

    private func file(_ samples: [Float]) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "pauses-\(UUID().uuidString).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (i, sample) in samples.enumerated() { buffer.floatChannelData![0][i] = sample }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    /// Read in pieces of ten seconds, with a pause over the join of two: it is found once, and whole.
    @Test func aFileReadInPiecesIsAsOneReadWhole() async throws {
        let url = try file(sound([(4, -20), (1.5, -70), (3.8, -20), (1.6, -70), (18, -20), (2, -70), (5, -20), (1, -70)]))
        defer { try? FileManager.default.removeItem(at: url) }
        let whole = try #require(await LongPauses.cuts(in: url, offset: 500, piece: 100)), pieces = try #require(await LongPauses.cuts(in: url, offset: 500, piece: 10))
        #expect(whole.count == 4 && close(pieces, whole))
        #expect(whole[0].lowerBound > 504 && whole[0].upperBound < 505.5)
    }

    /// Only a part of a file is searched. A pause belongs to the part it begins in, and one over the end of a part is found whole by it.
    @Test func aPartOfAFileIsSearchedByItself() async throws {
        let url = try file(sound([(4, -20), (1.5, -70), (13.5, -20), (2, -70), (18, -20), (2, -70), (5, -20)]))
        defer { try? FileManager.default.removeItem(at: url) }
        let whole = try #require(await LongPauses.cuts(in: url, offset: 500))
        #expect(whole.count == 3)
        let first = try #require(await LongPauses.cuts(in: url, offset: 500, part: 0...20)), second = try #require(await LongPauses.cuts(in: url, offset: 500, part: 25...46))
        #expect(close(first, Array(whole[0...1])) && close(second, [whole[2]]))
        #expect(await LongPauses.cuts(in: url, offset: 500, part: 60...70) == [])
    }

    /// A room is never quite still. The sound goes on over a cut as if nothing was taken: a jump in it is heard as a click.
    @Test func theSoundMeetsAtACut() {
        let rate = 44100.0, room = (0..<Int(6 * rate)).map { i -> Float in
            let t = Double(i) / rate
            return Float(0.001 * sin(2 * .pi * 50 * t) + 0.0007 * sin(2 * .pi * 173 * t + 1))
        }
        func jump(_ cut: ClosedRange<Double>) -> Float {
            let from = Int(((cut.lowerBound - 100) * rate).rounded()), to = Int(((cut.upperBound - 100) * rate).rounded())
            return max(abs(room[to] - room[from]), abs((room[to + 1] - room[to]) - (room[from + 1] - room[from])))
        }
        let plain: [ClosedRange<Double>] = [101.003...102.51, 101.507...103.2, 102.0...104.013]
        #expect(plain.contains { jump($0) > 0.0005 })
        for cut in plain {
            let made = LongPauses.joined(cut, in: room, rate: rate, begins: 100)
            #expect(jump(made) < 0.0001 && abs(made.lowerBound - cut.lowerBound) <= 0.0101 && abs(made.upperBound - cut.upperBound) <= 0.0101)
        }
        // With no room to look it is left as it was.
        #expect(LongPauses.joined(100.001...101, in: room, rate: rate, begins: 100) == 100.001...101)
    }

    /// What is after a damaged spot is read as if it were earlier, so a cut there could take a word. Nothing is left out, and that is an answer.
    @Test func aDamagedFileIsLeftAsItIs() async throws {
        let url = try file(sound([(4, -20), (2, -70), (18, -20), (2, -70), (5, -20)]))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await LongPauses.cuts(in: url, offset: 0)?.count == 2)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: handle.seekToEnd() * 2 / 3)
        try handle.close()
        let cuts = await LongPauses.cuts(in: url, offset: 0, rest: { _ in }, read: { _, _ in throw CocoaError(.fileReadCorruptFile) })
        #expect(cuts == [])
    }

    /// iOS closes an app that is busy for most of a minute while the phone is locked, so it rests four times as long as it works.
    @Test func itRestsBetweenMinutes() async throws {
        let url = try file(sound([(4, -20), (1.5, -70), (54.5, -20)]))
        defer { try? FileManager.default.removeItem(at: url) }
        let rests = Mutex<[Duration]>([])
        let cuts = await LongPauses.cuts(in: url, offset: 0, piece: 10, rest: { rest in rests.withLock { $0.append(rest) } }, read: {
            Thread.sleep(forTimeInterval: 0.002)
            try $0.read(into: $1, frameCount: AVAudioFrameCount(min(Int64($1.frameCapacity), $0.length - $0.framePosition)))
        })
        #expect(cuts?.count == 1)
        // Ten reads to a piece, so at least 20 ms of work before each rest.
        #expect(rests.withLock { $0 }.count == 6 && rests.withLock { $0 }.allSatisfy { $0 >= .milliseconds(80) })
        // Stopped while it rests, it ends without an answer.
        #expect(await LongPauses.cuts(in: url, offset: 0, piece: 10, rest: { _ in throw CancellationError() }, read: { try $0.read(into: $1) }) == nil)
    }

    @Test func aFileThatCannotBeReadHasNoAnswer() async {
        #expect(await LongPauses.cuts(in: URL(filePath: "/nowhere.m4a"), offset: 0) == nil)
    }
}

@Suite struct PauseMapTests {
    private var map: PauseMap {
        var map = PauseMap()
        for piece in PauseCuts(files: [], cuts: [100...101, 200...203]).kept(of: 0...300) { map.add(book: piece.lowerBound, length: piece.upperBound - piece.lowerBound) }
        return map
    }

    @Test func thePlayersSecondsAndTheBooks() {
        #expect(map.book(50) == 50 && map.played(50) == 50)
        #expect(map.book(150) == 151 && map.played(151) == 150)
        #expect(map.book(250) == 254 && map.played(254) == 250)
        #expect(map.saved == 4)
        for place in stride(from: 0.0, through: 300, by: 0.37) {
            let there = map.book(map.played(place))
            #expect(abs(there - place) < 0.001 || (100...101).contains(place) || (200...203).contains(place))
        }
    }

    @Test func aPlaceInAPartLeftOutIsBesideIt() {
        #expect(map.played(100.5) == 100 && map.played(202) == 199)
    }

    @Test func beforeTheStartAndPastTheEnd() {
        #expect(map.book(-1) == 0 && map.book(900) == 300 && map.played(900) == 296 && map.played(-5) == 0)
        #expect(PauseMap().book(7) == 7 && PauseMap().played(7) == 7 && PauseMap().saved == 0)
    }

    @Test func eachFileKeepsItsOwnPart() {
        let cuts = PauseCuts(files: [], cuts: [90...110, 150...151])
        #expect(cuts.kept(of: 0...100) == [0...90] && cuts.kept(of: 100...200) == [110...150, 151...200])
        #expect(cuts.kept(of: 95...105).isEmpty)
    }

    private func files(_ names: [String], _ length: Double) -> [BookFile] { names.map { BookFile(name: $0, duration: length, fingerprint: $0) } }

    /// The part about to be heard is searched first, then on to the end, then what came before.
    @Test func theSearchBeginsAtThePlace() throws {
        let files = files(["a.m4b"], 3000)
        var cuts = PauseCuts(files: files, cuts: [], searched: []), order: [ClosedRange<Double>] = []
        while let part = cuts.next(from: 1450, in: files) { order.append(part.range); cuts.add([], searched: part.range) }
        #expect(order == [1450...2050, 2050...2650, 2650...3000, 0...600, 600...1200, 1200...1450])
        #expect(cuts.isWhole(3000) && cuts.share(of: 3000) == 1)
        // Moved to another place, it goes on from there.
        cuts = PauseCuts(files: files, cuts: [], searched: [0...600])
        #expect(cuts.next(from: 100, in: files)?.range == 600...1200 && cuts.next(from: 2000, in: files)?.range == 2000...2600)
        #expect(cuts.ahead(of: 100) == 500 && cuts.ahead(of: 700) == 0 && cuts.share(of: 3000) == 0.2)
    }

    /// A damaged MP3 is only known by reading all of it, so each is searched whole. Those of a book in many files begin with the one being heard.
    @Test func anMp3IsSearchedWhole() throws {
        let files = files(["a.mp3", "b.MP3", "c.mp3"], 1000)
        var cuts = PauseCuts(files: files, cuts: [], searched: []), order: [Int] = []
        while let part = cuts.next(from: 1450, in: files) { order.append(part.file); cuts.add([], searched: part.range) }
        #expect(order == [1, 2, 0] && cuts.isWhole(3000))
    }

    @Test func aPartNeverGoesIntoTheNextFile() {
        let files = files(["a.m4b", "b.m4b"], 700), cuts = PauseCuts(files: files, cuts: [], searched: [])
        #expect(cuts.next(from: 500, in: files)?.range == 500...700 && cuts.next(from: 700, in: files)?.file == 1)
    }

    /// One found from its middle on, as the search began in it, and then whole.
    @Test func whatIsFoundTwiceIsOne() {
        var cuts = PauseCuts(files: [], cuts: [], searched: [])
        cuts.add([100.5...102, 200...201], searched: 100...300)
        cuts.add([50...51, 99.4...102], searched: 0...100)
        #expect(cuts.cuts == [50...51, 99.4...102, 200...201] && cuts.isWhole(300))
    }

    /// What was kept before the search was made in parts is of the whole book.
    @Test func oneKeptBeforeIsWhole() throws {
        #expect(PauseCuts(files: [], cuts: [1...2]).isWhole(900) && PauseCuts(files: [], cuts: []).ahead(of: 5) == .infinity)
    }

    /// The change is made when ten minutes ahead are ready, again only when they run out, and else while nobody listens.
    @Test func whenToTakeWhatWasFound() {
        let none = PauseCuts(files: [], cuts: [], searched: []), some = PauseCuts(files: [], cuts: [150...151], searched: [100...800])
        let more = PauseCuts(files: [], cuts: [150...151, 900...901], searched: [100...3000]), all = PauseCuts(files: [], cuts: [150...151, 900...901, 5000...5001])
        func wants(_ found: PauseCuts, over laid: PauseCuts?, at place: Double, playing: Bool = true) -> Bool { found.isWanted(over: laid, at: place, of: 9000, playing: playing) }
        #expect(!wants(none, over: nil, at: 100) && wants(some, over: nil, at: 100) && !wants(some, over: nil, at: 700))
        // Enough is laid already.
        #expect(!wants(more, over: some, at: 200) && !wants(all, over: some, at: 200) && !wants(more, over: some, at: 200, playing: false))
        #expect(wants(more, over: some, at: 700) && wants(all, over: some, at: 200, playing: false))
        // Moved to a part that is not laid.
        #expect(wants(all, over: some, at: 4000) && !wants(more, over: some, at: 4000))
        // Nothing new to leave out.
        #expect(!wants(all, over: all, at: 200, playing: false) && !wants(PauseCuts(files: [], cuts: [150...151]), over: some, at: 790))
        // Near the end of the book there are not ten minutes.
        #expect(PauseCuts(files: [], cuts: [8950...8951], searched: [8900...9000]).isWanted(over: nil, at: 8900, of: 9000, playing: true))
    }

    @Test func keptWithTheBookAndNotTakenForAnother() throws {
        let folder = URL.temporaryDirectory.appending(path: "pauses-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = [BookFile(name: "a.m4b", duration: 300, fingerprint: "a")], cuts = PauseCuts(files: files, cuts: [1...2, 5...6.5])
        #expect(PauseCuts.read(folder, files: files) == nil)
        try cuts.write(folder)
        #expect(PauseCuts.read(folder, files: files) == cuts)
        #expect(PauseCuts.read(folder, files: [BookFile(name: "a.m4b", duration: 300, fingerprint: "b")]) == nil)
    }
}
