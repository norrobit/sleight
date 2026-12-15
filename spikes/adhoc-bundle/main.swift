// Spike (Phase 2e, hard rule 8, spike 5). Throwaway. Never imported by the app.
//
// Questions:
//   A. Does an app bundle that a program writes and signs ad hoc open without a Gatekeeper
//      prompt? (Sleight will do this for each game's launcher.)
//   B. If the launcher binary is copied out of a downloaded (quarantined) Sleight.app, does the
//      copy carry the quarantine flag? A quarantined ad hoc app is blocked by Gatekeeper, so
//      this decides how Sleight must write the launcher's executable.
//
// Usage: build/adhoc-bundle <empty output folder>
// The same binary is the payload: run from inside the test bundle, it writes a marker file
// and exits, which proves the bundle opened.

import AppKit

let payloadBundleID = "local.sleight.spike.adhoc-bundle"
let marker = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sleight-adhoc-spike-ran")

// MARK: - Payload mode (started by LaunchServices from the test bundle)

if Bundle.main.bundleIdentifier == payloadBundleID {
    try? "ran pid \(getpid())".write(to: marker, atomically: true, encoding: .utf8)
    exit(0)
}

// MARK: - Helpers

let fm = FileManager.default
let quarantineKey = "com.apple.quarantine"

func xattrNames(_ url: URL) -> [String] {
    let size = listxattr(url.path, nil, 0, 0)
    guard size > 0 else { return [] }
    var buf = [CChar](repeating: 0, count: size)
    listxattr(url.path, &buf, size, 0)
    return buf.split(separator: 0).map { String(cString: Array($0) + [0]) }
}

func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try! p.run()
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    return (p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
}

/// A minimal app bundle marked as a game, like a launcher. `writeExecutable` puts the binary in.
func makeBundle(at app: URL, writeExecutable: (URL) throws -> Void) throws {
    let macOS = app.appendingPathComponent("Contents/MacOS")
    try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
    let exe = macOS.appendingPathComponent("payload")
    try writeExecutable(exe)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    let plist: [String: Any] = [
        "CFBundleIdentifier": payloadBundleID,
        "CFBundleName": app.deletingPathExtension().lastPathComponent,
        "CFBundleExecutable": "payload",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "0.0.1",
        "CFBundleVersion": "1",
        "LSMinimumSystemVersion": "14.0",
        "LSUIElement": true,
        "LSApplicationCategoryType": "public.app-category.games",
        "LSSupportsGameMode": true,
        "GCSupportsGameMode": true,
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: app.appendingPathComponent("Contents/Info.plist"))
}

let ownExecutable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
try fm.createDirectory(at: outDir, withIntermediateDirectories: true)

// MARK: - A. Clean write, ad hoc sign, open

print("== A. bundle written by this program, signed ad hoc, opened through LaunchServices")
try? fm.removeItem(at: marker)
let clean = outDir.appendingPathComponent("Clean Launcher.app")
try makeBundle(at: clean) { exe in
    // Write the bytes, don't copy the file: a byte write carries no extended attributes.
    try Data(contentsOf: ownExecutable).write(to: exe)
}
let sign = run("/usr/bin/codesign", ["--force", "--sign", "-", clean.path])
print("codesign: status \(sign.status) \(sign.output)")
print("xattrs on bundle: \(xattrNames(clean)), on executable: \(xattrNames(clean.appendingPathComponent("Contents/MacOS/payload")))")
print("codesign -dv: " + run("/usr/bin/codesign", ["-dv", clean.path]).output.replacingOccurrences(of: "\n", with: " | "))
print("spctl --assess (informational; ad hoc is never 'accepted', Gatekeeper only checks quarantined files at launch): "
      + run("/usr/sbin/spctl", ["--assess", "--type", "execute", "-vv", clean.path]).output.replacingOccurrences(of: "\n", with: " | "))

var opened: (NSRunningApplication?, Error?)? = nil
let config = NSWorkspace.OpenConfiguration()
config.activates = false
NSWorkspace.shared.openApplication(at: clean, configuration: config) { app, error in
    opened = (app, error)
}
let deadline = Date().addingTimeInterval(10)
while Date() < deadline, !fm.fileExists(atPath: marker.path) {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
print("openApplication: app pid \(opened?.0?.processIdentifier ?? -1), error \(String(describing: opened?.1))")
if let text = try? String(contentsOf: marker, encoding: .utf8) {
    print("RESULT A: payload \(text): opened with no prompt")
} else {
    print("RESULT A: payload did NOT run within 10 s (blocked or prompted?)")
}

// MARK: - B. Does a quarantined source pass its flag on?

print("\n== B. source binary marked quarantined (as inside a downloaded Sleight.app)")
let source = outDir.appendingPathComponent("quarantined-source")
try Data(contentsOf: ownExecutable).write(to: source)
let qValue = "0083;\(String(Int(Date().timeIntervalSince1970), radix: 16));Safari;"
let set = setxattr(source.path, quarantineKey, qValue, qValue.utf8.count, 0, 0)
print("setxattr on source: \(set == 0 ? "ok" : "failed errno \(errno)"), xattrs: \(xattrNames(source))")

let viaCopy = outDir.appendingPathComponent("Copied Launcher.app")
try makeBundle(at: viaCopy) { exe in try fm.copyItem(at: source, to: exe) }
let copiedExe = viaCopy.appendingPathComponent("Contents/MacOS/payload")
print("RESULT B1 FileManager.copyItem: executable xattrs \(xattrNames(copiedExe))")

let viaBytes = outDir.appendingPathComponent("Bytes Launcher.app")
try makeBundle(at: viaBytes) { exe in try Data(contentsOf: source).write(to: exe) }
print("RESULT B2 Data read + write:    executable xattrs \(xattrNames(viaBytes.appendingPathComponent("Contents/MacOS/payload")))")

let signCopy = run("/usr/bin/codesign", ["--force", "--sign", "-", viaCopy.path])
print("codesign on the copied bundle: status \(signCopy.status); executable xattrs after signing: \(xattrNames(copiedExe))")
print("(Bundle B1 is not opened: a quarantined ad hoc app would put Gatekeeper's block dialog on screen.)")
