import Foundation

/// The library, places and marks on this device, as iCloud's rounds see them.
public struct LibraryShelf: CloudShelf {
    /// What a round brought, for the app to show.
    public enum Came: Equatable, Sendable { case place(UUID), finished(UUID), marks(UUID) }

    let library: Library, places: PlaceStore, marks: MarkStore
    let isOpen: @Sendable (UUID) async -> Bool, came: @Sendable (Came) async -> Void

    /// `isOpen` says whether a book is in the player, or on its way there: its place is the player's.
    public init(library: Library, places: PlaceStore, marks: MarkStore, isOpen: @escaping @Sendable (UUID) async -> Bool, came: @escaping @Sendable (Came) async -> Void) {
        (self.library, self.places, self.marks, self.isOpen, self.came) = (library, places, marks, isOpen, came)
    }

    public func books() async -> [Book]? { await library.books() }
    /// Of a server's or a linked folder's book only stand-ins are known, and those are left out where it is said.
    public func prints(of book: Book) async -> [String] { book.files.map(\.fingerprint) }
    public func placeStamps() async -> [UUID: Date] { await places.stamps() }
    public func place(of book: UUID) async -> Place? { await places.known(for: book) }
    public func markStamps() async -> [UUID: Date] { await marks.stamps() }
    public func marks(of book: UUID) async throws -> (marks: [Mark], deleted: [UUID: Date]) { try await marks.all(for: book) }

    public func receive(_ news: [MarkNews], in book: UUID) async throws -> Set<UUID> {
        let taken = try await marks.receive(news, in: book)
        if !taken.isEmpty { await came(.marks(book)) }
        return taken
    }

    public func begin(_ book: UUID, at place: RemotePlace) async {
        guard await !isOpen(book), (try? await places.begin(book, at: Place(seconds: place.seconds, saved: place.at))) == true else { return }
        await came(.place(book))
    }

    public func finish(_ book: UUID, _ finished: Bool, at: Date) async {
        guard (try? await library.update(book) { $0.take(finished: finished, at: at) }) != nil else { return }
        await came(.finished(book))
    }
}
