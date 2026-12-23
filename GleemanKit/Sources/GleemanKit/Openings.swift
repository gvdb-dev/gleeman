import Foundation

/// Opens books one at a time. Of several asked for close together only the last is opened: one under way is told to stop (`isWanted`),
/// and those between are never begun. So nothing of one book can land on another.
@MainActor public final class Openings {
    private var wanted: UUID?
    private var running: Task<Void, Never>?

    public init() {}

    /// Whether this is still the book asked for last. What opens a book asks after each wait.
    public func isWanted(_ id: UUID) -> Bool { wanted == id }

    /// Opens a book once what is under way has ended. Returns when it is open, or no longer wanted.
    public func run(_ id: UUID, _ work: @escaping @MainActor () async -> Void) async {
        wanted = id
        await after { [self] in if wanted == id { await work() } }
    }

    /// Lets go of the open book, and of one being opened. Always done, also when another is asked for meanwhile.
    public func close(_ work: @escaping @MainActor () async -> Void) async {
        wanted = nil
        await after(work)
    }

    private func after(_ work: @escaping @MainActor () async -> Void) async {
        let before = running
        let mine = Task {
            await before?.value
            await work()
        }
        running = mine
        await mine.value
    }
}
