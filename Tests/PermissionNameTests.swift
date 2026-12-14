import Testing

@Suite("Permission name")
struct PermissionNameTests {
    @Test("macOS 14 to 26 call it Accessibility", arguments: [14, 15, 26])
    func olderSystems(major: Int) {
        #expect(PermissionName.forMacOS(major: major) == .accessibility)
    }

    @Test("macOS 27 and later call it Device Control and Data Access", arguments: [27, 28])
    func newerSystems(major: Int) {
        #expect(PermissionName.forMacOS(major: major) == .deviceControl)
    }

    @Test("No wording doubles the word Access")
    func noDoubledAccess() {
        for wording in [PermissionName.accessibility, .deviceControl] {
            for text in [wording.inSentence, wording.menuNeeded] {
                #expect(!text.lowercased().contains("access access"))
            }
        }
    }
}
