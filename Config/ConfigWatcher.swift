import Foundation

/// Calls `onChange` shortly after config.json may have changed (decision F1: profiles are edited
/// by hand, and a save should take effect at once).
///
/// Two watches, because editors save in two ways:
/// - **Replace:** write a new file and rename it over the old one (most editors, and Sleight's own
///   atomic saves). Only the *folder* sees that; a watch on the old file would just see it vanish.
/// - **In place:** rewrite the same file (`cp`, shell redirects, some editors). Only a watch on the
///   *file* sees that.
/// After every event the file watch is set up again, since a replace leaves it on the old file.
///
/// The folder also holds the StateGuard journal, so `onChange` fires for those writes too. The
/// caller re-reads the config and ignores it when nothing changed, so that's harmless.
@MainActor
final class ConfigWatcher {
    private let file: URL
    private let onChange: () -> Void
    private var folderSource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    /// Editors often write in several steps; wait for them to finish before reading.
    private static let settleDelay: TimeInterval = 0.3

    init(file: URL, onChange: @escaping () -> Void) {
        self.file = file
        self.onChange = onChange
    }

    func start() {
        guard folderSource == nil else { return }
        folderSource = watch(file.deletingLastPathComponent(), events: .write)
        if folderSource == nil {
            Log.config.error("Can't watch the config folder; edits to config.json apply at next launch")
        }
        rewatchFile()
    }

    func stop() {
        pending?.cancel()
        folderSource?.cancel()
        fileSource?.cancel()
        folderSource = nil
        fileSource = nil
    }

    // MARK: - Private

    /// (Re)starts the watch on the file itself. A missing file is fine: the folder watch sees it
    /// come back, and this runs again then.
    private func rewatchFile() {
        fileSource?.cancel()
        fileSource = watch(file, events: [.write, .extend, .delete, .rename])
    }

    private func watch(_ url: URL, events: DispatchSource.FileSystemEvent) -> DispatchSourceFileSystemObject? {
        // O_EVTONLY: watch without keeping the file "in use".
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleChange() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }

    private func scheduleChange() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.rewatchFile()
                self?.onChange()
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay, execute: work)
    }
}
