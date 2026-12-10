import Foundation

/// Watches the Agent Inbox status file and publishes it. Separate from `UsageStore` because it updates
/// within a second of the file changing, while usage refreshes every 5 minutes.
@MainActor
final class InboxStore: ObservableObject {
    /// The last good status read. Kept when the file is briefly unreadable, cleared when it's gone.
    @Published private(set) var status: InboxStatus?
    /// True while the inbox keeps the file fresh, which means Claude Code is running.
    @Published private(set) var isLive = false
    /// False when there's no status file: the Agent Inbox mod isn't installed, so the app shows no inbox.
    @Published private(set) var hasFile = false

    private var source: DispatchSourceFileSystemObject?
    private var watched: URL?
    private var timer: Timer?
    private var pendingReload: DispatchWorkItem?

    /// `live: false` makes an idle store with no watch or timer, used by `--render-preview`.
    init(live: Bool = true) {
        guard live else { return }
        reload()
        // Catches the file going stale (nothing writes then) and any change the watch missed.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func setForPreview(_ s: InboxStatus, live: Bool) {
        status = s
        hasFile = true
        isLive = live
    }

    private func reload() {
        watch()
        let path = AppPaths.inboxStatus
        if let data = try? Data(contentsOf: path) {
            switch Inbox.read(data) {
            case .ok(let s):
                hasFile = true
                status = s
            case .unsupported:
                // A newer Agent Inbox format: show no inbox rather than a tab that never updates.
                hasFile = false
                status = nil
            case .malformed:
                break  // the inbox replaces the file in one step, so this is passing: keep the last good status
            }
        } else if !FileManager.default.fileExists(atPath: path.path) {
            hasFile = false
            status = nil
        }
        isLive = status.map { Inbox.isLive($0, now: Date()) } ?? false
    }

    /// Re-reads shortly after a burst of changes (the inbox writes a temp file, then renames it).
    private func scheduleReload() {
        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.reload() } }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func dropWatch() {
        source?.cancel()
        source = nil
        watched = nil
    }

    /// Watches the inbox folder, or `~/.claude` until the folder exists. The file is replaced by a rename,
    /// which changes the folder, so watching the folder sees every write.
    private func watch() {
        let fm = FileManager.default
        let target = fm.fileExists(atPath: AppPaths.inboxDir.path) ? AppPaths.inboxDir : AppPaths.claudeDir
        if target == watched, source != nil { return }
        dropWatch()
        let fd = open(target.path, O_EVTONLY)
        guard fd >= 0 else { return }  // no ~/.claude yet: the 30 s timer tries again
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self, unowned src] in
            let events = src.data
            Task { @MainActor in
                // The watched folder itself went away: drop the watch so the reload watches what exists now.
                if !events.intersection([.rename, .delete]).isEmpty { self?.dropWatch() }
                self?.scheduleReload()
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
        watched = target
    }
}
