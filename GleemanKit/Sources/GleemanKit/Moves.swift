import Foundation

/// Files moved together: all of them, or none.
public enum Moves {
    public typealias Move = (from: URL, to: URL)

    /// Moves every file that is there, making the folders they go to. When one cannot be moved, those already moved go back
    /// and the reason is thrown. Returns what was moved, for `undo`.
    @discardableResult public static func all(_ moves: [Move]) throws -> [Move] {
        let files = FileManager.default
        var done: [Move] = []
        do {
            for move in moves where files.fileExists(atPath: move.from.path) {
                try files.createDirectory(at: move.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.moveItem(at: move.from, to: move.to)
                done.append(move)
            }
        } catch {
            undo(done)
            throw error
        }
        return done
    }

    public static func undo(_ moves: [Move]) {
        for move in moves.reversed() { try? FileManager.default.moveItem(at: move.to, to: move.from) }
    }
}
