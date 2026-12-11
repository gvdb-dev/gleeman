import SwiftUI

@main struct GleemanApp: App {
    var body: some Scene {
        WindowGroup {
            ContentUnavailableView("No books yet", systemImage: "books.vertical", description: Text("Books you add will be here."))
        }
    }
}
