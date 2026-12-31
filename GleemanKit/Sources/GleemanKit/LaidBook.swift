@preconcurrency import AVFoundation

/// The files of a book laid end to end as one thing to play, so there is one timeline and no gap between them.
public struct LaidBook: @unchecked Sendable {
    /// Made by one task and not changed after.
    public let whole: AVComposition
    /// Which second of the book is which of the player's. Nil when they are the same.
    public let map: PauseMap?
    /// The files that could not be read, which are left out. The others keep their times in the book.
    public let unread: [Int]
    public let seconds: Double

    /// Away from the screen's work: a long book is laid from thousands of pieces. `cuts` are the parts of its long pauses to leave out. Nil when nothing of it can be read.
    @concurrent public static func lay(_ book: Book, in folder: URL, without cuts: PauseCuts?) async -> LaidBook? {
        let whole = AVMutableComposition()
        guard let track = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        // An MP3 loses a fortieth of a second at some joins, and with hundreds of them the words would fall behind the voice.
        // Laid in turn on two tracks, each piece starts by its own time.
        let mp3 = book.files.contains { ($0.name as NSString).pathExtension.lowercased() == "mp3" }
        let other = cuts != nil && mp3 ? whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        var at = CMTime.zero, unread: [Int] = [], map = PauseMap(), turn = false
        // A few at a time: a book of a hundred files opens in a third of the time. They are joined in their own order.
        let assets = await inOrder(book.files.map { folder.appending(path: $0.name) }, atMost: 8) { url in
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            _ = try? await asset.loadTracks(withMediaType: .audio).first?.load(.timeRange, .naturalTimeScale)
            return asset
        }
        for (index, asset) in assets.enumerated() {
            // How far into the book this file was read. What is left of its time, or all of it, was never there to hear.
            let begins = book.offset(ofFile: index), ends = begins + book.files[index].duration
            var until = begins
            defer { if ends - until > 0.05 { map.miss(until...ends) } }
            // Loaded above, so nothing is read again here.
            guard let source = try? await asset.loadTracks(withMediaType: .audio).first, let range = try? await source.load(.timeRange) else { unread.append(index); continue }
            guard let cuts, let scale = try? await source.load(.naturalTimeScale) else {
                guard (try? track.insertTimeRange(range, of: source, at: at)) != nil else { unread.append(index); continue }
                at = at + range.duration
                map.add(book: begins, length: range.duration.seconds)
                until = begins + range.duration.seconds
                continue
            }
            let length = range.duration.seconds
            until = begins + length
            for piece in cuts.kept(of: begins...(begins + length)) {
                // To the sample: the two sides of a cut were chosen to meet, and one sample off is heard as a click.
                func time(_ seconds: Double) -> CMTime { range.start + CMTime(value: Int64(((seconds - begins) * Double(scale)).rounded()), timescale: scale) }
                let part = CMTimeRange(start: time(piece.lowerBound), end: min(range.end, time(piece.upperBound)))
                // An MP3 begun in its middle is silent for the first hundredths of a second. So it begins early, in the pause, under the end of the piece before.
                let early = other != nil && at > .zero && piece.lowerBound > begins ? CMTime(seconds: 0.045, preferredTimescale: scale) : .zero
                guard part.duration > .zero,
                      (try? (turn ? other ?? track : track).insertTimeRange(CMTimeRange(start: part.start - early, end: part.end), of: source, at: at - early)) != nil else { continue }
                turn.toggle()
                at = at + part.duration
                map.add(book: piece.lowerBound, length: part.duration.seconds)
            }
        }
        guard at > .zero else { return nil }
        return LaidBook(whole: whole, map: cuts == nil && unread.isEmpty ? nil : map, unread: unread, seconds: at.seconds)
    }
}
