import AppKit
import Foundation

@MainActor
final class UsageStore: ObservableObject {
    @Published var snapshot: UsageSnapshot?
    @Published var plan: String?
    @Published var problem: String?
    @Published var isLoading = false
    /// True when there's no Claude Code login, or it has run out.
    @Published var needsLogin = false
    /// True while we wait for the user to finish logging in in Terminal.
    @Published var waitingForLogin = false
    @Published var trend: [DayBar] = []
    @Published var models: [ModelShare] = []
    @Published var modelRange: ModelRange = .today {
        didSet { models = modelStats.shares(for: modelRange) }
    }

    private let history = History()
    private let modelStats = ModelStats()
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var loginWatch: Task<Void, Never>?
    /// Set when a refresh is asked for while one is running, so it runs right after.
    private var pendingRefresh = false

    /// `live: false` makes an idle store with no timers or network, used by `--render-preview`.
    init(live: Bool = true) {
        guard live else { return }
        if let data = try? Data(contentsOf: AppPaths.lastUsage) {
            let mtime = (try? FileManager.default.attributesOfItem(atPath: AppPaths.lastUsage.path)[.modificationDate] as? Date) ?? Date()
            snapshot = UsageSnapshot.parse(data, fetchedAt: mtime)
        }
        trend = history.last7Days()
        models = modelStats.shares(for: modelRange)

        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)  // give Wi-Fi a moment
                self?.refresh()
            }
        }
        refresh()
    }

    /// The % values the menu bar shows for the chosen setting (two for "both").
    func menuBarPercents(_ shows: MenuBarShows) -> [Double?] {
        let s = snapshot?.session?.percent, w = snapshot?.weekly?.percent
        switch shows {
        case .session: return [s]
        case .weekly: return [w]
        case .both: return [s, w]
        case .higher: return [[s, w].compactMap { $0 }.max()]
        }
    }

    /// What the Refresh button does: refresh when logged in, otherwise start the login and refresh after it.
    func refreshOrLogin() {
        if needsLogin { startLogin() } else { refresh(userInitiated: true) }
    }

    func refresh(userInitiated: Bool = false) {
        guard !isLoading else { pendingRefresh = true; return }
        isLoading = true
        Task {
            await fetchUsage()
            if needsLogin && userInitiated && !waitingForLogin { startLogin() }
            await scanModels()
            isLoading = false
            if pendingRefresh {
                pendingRefresh = false
                refresh()
            }
        }
    }

    /// Opens Terminal to log in, then watches for the new login and refreshes by itself.
    func startLogin() {
        // Already waiting: bring the Terminal window forward instead of opening another login.
        if waitingForLogin {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").first?.activate()
            return
        }
        loginWatch?.cancel()
        waitingForLogin = true
        loginWatch = Task {
            let before = await Task.detached { UsageClient.currentToken() }.value
            UsageClient.openLoginInTerminal()
            let deadline = Date().addingTimeInterval(10 * 60)
            while !Task.isCancelled && Date() < deadline {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                let now = await Task.detached { UsageClient.currentToken() }.value
                if let now, !now.isEmpty, now != before {
                    waitingForLogin = false
                    refresh()
                    return
                }
            }
            waitingForLogin = false
        }
    }

    /// Opens the login in Terminal again (e.g. the window was closed) without restarting the watch.
    func reopenLoginTerminal() {
        UsageClient.openLoginInTerminal()
    }

    func cancelLogin() {
        loginWatch?.cancel()
        waitingForLogin = false
    }

    private func fetchUsage() async {
        do {
            let (data, plan) = try await Task.detached { try await UsageClient.fetch() }.value
            guard let snap = UsageSnapshot.parse(data, fetchedAt: Date()) else { throw UsageError.badData }
            try? data.write(to: AppPaths.lastUsage, options: .atomic)
            self.snapshot = snap
            self.plan = plan
            self.problem = nil
            self.needsLogin = false
            history.add(Reading(t: snap.fetchedAt, s: snap.session?.percent, w: snap.weekly?.percent,
                                r: snap.session?.resetsAt, wr: snap.weekly?.resetsAt))
            trend = history.last7Days()
            Notifier.evaluate(snap)
        } catch let e as UsageError {
            needsLogin = (e == .noLogin || e == .loginExpired)
            switch e {
            case .noLogin: problem = "You're not logged in to Claude Code."
            case .loginExpired: problem = "Your Claude Code login has expired."
            case .offline: problem = "Can't reach Anthropic right now. Showing your last numbers."
            case .http(let c): problem = "Couldn't refresh (error \(c)). Showing your last numbers."
            case .badData: problem = "Got an unexpected answer from Anthropic. Showing your last numbers."
            }
        } catch {
            problem = "Couldn't refresh. Showing your last numbers."
        }
    }

    private func scanModels() async {
        let stats = modelStats
        await Task.detached(priority: .utility) { stats.scan() }.value
        models = modelStats.shares(for: modelRange)
    }
}
