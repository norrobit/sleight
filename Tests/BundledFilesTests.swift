import Foundation
import Testing

// Phase 4b: files the app ships that are copies of something in the repo.

@Suite("Bundled files")
struct BundledFilesTests {
    /// The repo root, from this file's own path (Tests/ is one level down).
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// The About window's Licence link opens App/LICENSE.txt (decision 4B-1). It's a copy of the
    /// repo's LICENSE, so the two must never drift apart.
    @Test func licenceCopyMatchesLicense() throws {
        let original = try Data(contentsOf: root.appendingPathComponent("LICENSE"))
        let shipped = try Data(contentsOf: root.appendingPathComponent("App/LICENSE.txt"))
        #expect(original == shipped)
    }
}
