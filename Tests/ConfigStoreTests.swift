import Foundation
import Testing

@Suite("Config file")
struct ConfigStoreTests {
    /// Each test gets its own empty folder, so tests never touch the real config.
    let folder: URL
    var file: URL { folder.appendingPathComponent("config.json") }

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SleightTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func write(_ json: String) throws {
        try json.data(using: .utf8)!.write(to: file)
    }

    private func contents() throws -> String {
        try String(contentsOf: file, encoding: .utf8)
    }

    @Test func missingFileCreatesDefaults() throws {
        let (config, outcome) = ConfigStore(fileURL: file).load()
        #expect(outcome == .createdDefaults)
        #expect(config == SleightConfig())
        #expect(config.global.scroll.reverseWheel == true)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func savedFileMatchesPlanShape() throws {
        let store = ConfigStore(fileURL: file)
        try store.save(SleightConfig())
        let json = try contents()
        // Sorted keys, the PLAN §5.7 nesting, schemaVersion present.
        #expect(json.contains("\"schemaVersion\" : 1"))
        #expect(json.contains("\"reverseWheel\" : true"))
        // Sorted keys: "global" before "schemaVersion".
        #expect(json.range(of: "global")!.lowerBound < json.range(of: "schemaVersion")!.lowerBound)
    }

    @Test func roundTrip() throws {
        var config = SleightConfig()
        config.global.scroll.reverseWheel = false
        try ConfigStore(fileURL: file).save(config)
        let (loaded, outcome) = ConfigStore(fileURL: file).load()
        #expect(outcome == .loaded)
        #expect(loaded == config)
    }

    @Test func missingKeysTakeDefaults() throws {
        try write(#"{ "schemaVersion": 1, "global": { "scroll": { } } }"#)
        let (config, outcome) = ConfigStore(fileURL: file).load()
        #expect(outcome == .loaded)
        #expect(config.global.scroll.reverseWheel == true)
    }

    /// A file from the first Phase 1 build still has "reverseHorizontal". It loads, the key is
    /// ignored, and it disappears on the next save.
    @Test func droppedKeyIsIgnored() throws {
        try write(#"{ "schemaVersion": 1, "global": { "scroll": { "reverseWheel": false, "reverseHorizontal": true } } }"#)
        let store = ConfigStore(fileURL: file)
        let (config, outcome) = store.load()
        #expect(outcome == .loaded)
        #expect(config.global.scroll.reverseWheel == false)
        try store.save(config)
        #expect(try !contents().contains("reverseHorizontal"))
    }

    @Test func unreadableFileIsMovedAsideNotDeleted() throws {
        try write("this is not json")
        let (config, outcome) = ConfigStore(fileURL: file).load()
        #expect(config == SleightConfig())
        guard case .recoveredFromInvalid(let movedTo) = outcome else {
            Issue.record("expected recoveredFromInvalid, got \(outcome)")
            return
        }
        #expect(try String(contentsOf: movedTo, encoding: .utf8) == "this is not json")
        #expect(movedTo.lastPathComponent.hasPrefix("config.invalid-"))
        // A fresh default file took its place.
        #expect(try contents().contains("schemaVersion"))
    }

    @Test func newerSchemaIsNeverWrittenOver() throws {
        let newer = #"{ "schemaVersion": 99, "global": { "scroll": { "reverseWheel": false } }, "futureKey": 1 }"#
        try write(newer)
        let store = ConfigStore(fileURL: file)
        let (config, outcome) = store.load()
        #expect(outcome == .newerSchema(99))
        #expect(config.global.scroll.reverseWheel == false)
        #expect(store.isReadOnly)

        var changed = config
        changed.global.scroll.reverseWheel = true
        try store.save(changed)
        #expect(try contents() == newer)
    }

    @Test func scrollSettingsComeFromConfig() {
        var config = SleightConfig()
        config.global.scroll.reverseWheel = false
        #expect(config.scrollSettings == ScrollSettings(reverse: false))
    }
}
