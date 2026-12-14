import Foundation

/// What macOS calls the permission Sleight needs, so our words match the switch the user sees.
///
/// Why per version: macOS 27 renamed "Accessibility" to "Device Control and Data Access"
/// (found 2026-12-15 in System Settings' own strings). Decided by Grimm: use the running
/// system's name rather than one fixed name or none.
///
/// "Accessibility" needs the word "access" after it to read as a sentence; the new name
/// already ends in "Access", so each wording below is spelled out whole.
struct PermissionName: Equatable, Sendable {
    /// Label on its own, e.g. the row in Settings.
    let name: String
    /// Inside a sentence: "Sleight needs ___", "…only lets apps do that with ___."
    let inSentence: String
    /// Title-case menu line.
    let menuNeeded: String

    static let accessibility = PermissionName(
        name: "Accessibility",
        inSentence: "Accessibility access",
        menuNeeded: "Accessibility Access Needed…"
    )

    static let deviceControl = PermissionName(
        name: "Device Control and Data Access",
        inSentence: "Device Control and Data Access",
        menuNeeded: "Device Control and Data Access Needed…"
    )

    /// The name used by a given macOS major version.
    static func forMacOS(major: Int) -> PermissionName {
        major >= 27 ? .deviceControl : .accessibility
    }

    /// The name used by the macOS Sleight is running on.
    static let current = forMacOS(major: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
}
