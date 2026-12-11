import Foundation

/// A new empty folder for one test.
func emptyFolder() throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: "gleeman-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}
