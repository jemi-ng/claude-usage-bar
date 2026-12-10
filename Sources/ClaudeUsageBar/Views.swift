import AppKit
import ServiceManagement
import SwiftUI

func usageColor(_ pct: Double) -> Color {
    pct >= 90 ? .red : pct >= 75 ? .orange : .green
}

// MARK: - Menu bar

struct MenuBarLabel: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var inbox: InboxStore
    @AppStorage(Prefs.menuBarShows) private var shows = MenuBarShows.session

    var body: some View {
        // No TimelineView here (it hangs the offscreen --render-preview): InboxStore re-reads every 30 s,
        // which redraws the label, so a wait still turns the dot red on time.
        label(badge: Self.badge(inbox, now: Date()))
    }

    @ViewBuilder private func label(badge: Badge?) -> some View {
        let values = store.menuBarPercents(shows)
        let warn = store.problem != nil && values.contains { $0 != nil } ? " ⚠︎" : ""
        if values.count == 1 && badge == nil {
            HStack(spacing: 4) {
                Image(nsImage: Self.ringImage(values[0]))
                Text(Self.percentText(values[0]) + warn)
            }
        } else {
            // The menu bar only draws one image and one text, and won't colour text, so "◔ 42% · ◔ 18%"
            // and the "● 2" badge are drawn as one image.
            HStack(spacing: 0) {
                Image(nsImage: Self.pairedImage(values, badge: badge))
                if !warn.isEmpty { Text(warn) }
            }
        }
    }

    /// How many sessions need you and the colour of the longest wait; nil hides the badge.
    struct Badge: Equatable {
        let count: Int
        let tone: WaitTone
    }

    /// Only a live inbox shows a badge: a stale count would claim things need you that may not.
    static func badge(_ inbox: InboxStore, now: Date) -> Badge? {
        guard inbox.isLive, let s = inbox.status, let tone = Inbox.longestTone(s, now: now) else { return nil }
        return Badge(count: s.needs.count, tone: tone)
    }

    private static func percentText(_ v: Double?) -> String {
        v.map { "\(Int($0.rounded()))%" } ?? "–"
    }

    private static func ringImage(_ pct: Double?) -> NSImage {
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
            drawRing(pct, in: r)
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Ring + % for each value, joined by " · ", then the badge's dot and count. Text uses the menu bar's
    /// own label color.
    private static func pairedImage(_ values: [Double?], badge: Badge? = nil) -> NSImage {
        let ring: CGFloat = 16, height: CGFloat = 18, ringGap: CGFloat = 4
        let dot: CGFloat = 6, badgeGap: CGFloat = 6, dotGap: CGFloat = 3
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.menuBarFont(ofSize: 0)]
        let parts = values.map { NSAttributedString(string: percentText($0), attributes: attrs) }
        let sep = NSAttributedString(string: " · ", attributes: attrs)
        let count = badge.map { NSAttributedString(string: "\($0.count)", attributes: attrs) }
        let badgeWidth = count.map { badgeGap + dot + dotGap + ceil($0.size().width) } ?? 0
        let width = parts.reduce(0) { $0 + ring + ringGap + ceil($1.size().width) }
            + CGFloat(parts.count - 1) * ceil(sep.size().width) + badgeWidth
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            let colored: (NSAttributedString) -> NSAttributedString = {
                let m = NSMutableAttributedString(attributedString: $0)
                m.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: m.length))
                return m
            }
            var x: CGFloat = 0
            for (i, part) in parts.enumerated() {
                if i > 0 {
                    let s = colored(sep)
                    s.draw(at: NSPoint(x: x, y: (height - s.size().height) / 2))
                    x += ceil(sep.size().width)
                }
                drawRing(values[i], in: NSRect(x: x, y: (height - ring) / 2, width: ring, height: ring))
                x += ring + ringGap
                let t = colored(part)
                t.draw(at: NSPoint(x: x, y: (height - t.size().height) / 2))
                x += ceil(part.size().width)
            }
            if let badge, let count {
                x += badgeGap
                badgeColor(badge.tone).setFill()
                NSBezierPath(ovalIn: NSRect(x: x, y: (height - dot) / 2, width: dot, height: dot)).fill()
                x += dot + dotGap
                let t = colored(count)
                t.draw(at: NSPoint(x: x, y: (height - t.size().height) / 2))
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    /// The inbox's own colours: amber needs you, red is a long wait.
    static func badgeColor(_ tone: WaitTone) -> NSColor {
        switch tone {
        case .amber: return NSColor(srgbRed: 0xd9 / 255, green: 0x77 / 255, blue: 0x06 / 255, alpha: 1)
        case .red: return NSColor(srgbRed: 0xdc / 255, green: 0x26 / 255, blue: 0x26 / 255, alpha: 1)
        }
    }

    private static func drawRing(_ pct: Double?, in r: NSRect) {
        let color: NSColor = pct.map { $0 >= 90 ? .systemRed : $0 >= 75 ? .systemOrange : .systemGreen } ?? .systemGray
        let lw: CGFloat = 2.4
        let rect = r.insetBy(dx: lw / 2 + 0.6, dy: lw / 2 + 0.6)
        let track = NSBezierPath(ovalIn: rect)
        track.lineWidth = lw
        NSColor.gray.withAlphaComponent(0.45).setStroke()
        track.stroke()
        if let pct {
            let frac = max(0.03, min(1, pct / 100))
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: r.midX, y: r.midY), radius: rect.width / 2,
                          startAngle: 90, endAngle: 90 - 360 * frac, clockwise: true)
            arc.lineWidth = lw
            arc.lineCapStyle = .round
            color.setStroke()
            arc.stroke()
        }
    }
}

// MARK: - Popover

struct PopoverView: View {
    @EnvironmentObject var store: UsageStore
    @EnvironmentObject var inbox: InboxStore
    @StateObject private var ui: PopoverUIState
    /// Set by `--render-preview` to draw one tab whatever the inbox holds.
    let forcedTab: PopoverTab?

    init(forcedTab: PopoverTab? = nil) {
        self.forcedTab = forcedTab
        // Start on the forced tab so the preview is measured at that tab's height.
        _ui = StateObject(wrappedValue: PopoverUIState(tab: forcedTab ?? .usage))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 0) {
                if inbox.hasFile {
                    tabPicker.padding(.bottom, 14)
                }
                if inbox.hasFile && ui.tab == .agents {
                    AgentsView(ui: ui, now: context.date)
                } else {
                    usage
                }
                if ui.showSettings {
                    Divider().padding(.top, 16).padding(.bottom, 12)
                    SettingsView()
                }
                Divider().padding(.top, 16).padding(.bottom, 10)
                footer
            }
            .padding(16)
            .frame(width: 320)
            .fixedSize(horizontal: false, vertical: true)
            .background(WindowFitter())
        }
        .onAppear(perform: pickTab)
        // The menu bar window stays alive between openings; it becomes key each time it opens.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in pickTab() }
    }

    /// Opens on Agents while something waits, else on Usage. A switch made while open is kept.
    private func pickTab() {
        let waiting = inbox.isLive && !(inbox.status?.needs.isEmpty ?? true)
        ui.tab = forcedTab ?? (waiting ? .agents : .usage)
    }

    /// No count on Agents: the badge in the menu bar already says how many wait.
    private var tabPicker: some View {
        Picker("", selection: $ui.tab) {
            Text("Usage").tag(PopoverTab.usage)
            Text("Agents").tag(PopoverTab.agents)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder private var usage: some View {
        header
        if store.needsLogin || store.waitingForLogin {
            LoginCard().padding(.top, 10)
        } else if let p = store.problem {
            Text(p)
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        session.padding(.top, 14)
        weekly.padding(.top, 18)
        TrendView(days: store.trend).padding(.top, 20)
        ModelsView().padding(.top, 20)
    }

    private var header: some View {
        HStack {
            Text("Claude usage").font(.system(size: 14, weight: .semibold))
            Spacer()
            Group {
                if store.isLoading {
                    Text("Updating…")
                } else if let s = store.snapshot {
                    Text([store.plan, "updated \(Dates.time(s.fetchedAt))"].compactMap { $0 }.joined(separator: " · "))
                }
            }
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    private var session: some View {
        let s = store.snapshot?.session
        return VStack(alignment: .leading, spacing: 4) {
            Text("Current session · 5h").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(s.map { "\(Int($0.percent.rounded()))%" } ?? "–")
                    .font(.system(size: 28, weight: .medium))
                    .monospacedDigit()
                Spacer()
                if let r = s?.resetsAt {
                    Text("resets \(Dates.time(r)) · in \(Dates.countdown(to: r))")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            UsageBar(percent: s?.percent ?? 0, height: 6)
        }
    }

    private var weekly: some View {
        let w = store.snapshot?.weekly
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Weekly · all models").font(.system(size: 12))
                Spacer()
                Text([w.map { "\(Int($0.percent.rounded()))%" },
                      w?.resetsAt.map { "resets \(Dates.weekdayTime($0))" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            UsageBar(percent: w?.percent ?? 0, height: 4)
        }
    }

    private var footer: some View {
        HStack {
            Button { store.refreshOrLogin() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                .help(store.needsLogin ? "Log in to Claude Code, then refresh" : "Refresh now")
            Spacer()
            HStack(spacing: 14) {
                Button { ui.showSettings.toggle() } label: {
                    Image(systemName: ui.showSettings ? "gearshape.fill" : "gearshape")
                }
                .help(ui.showSettings ? "Hide settings" : "Settings")
                .accessibilityLabel("Settings")
                Button {
                    NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!)
                } label: { Image(systemName: "arrow.up.right.square") }
                .help("Open the usage page on claude.ai")
                .accessibilityLabel("Usage page")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .help("Quit Claude Usage Bar")
                .accessibilityLabel("Quit")
            }
            .font(.system(size: 13))
        }
        .buttonStyle(.plain)
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
}

/// Shown when there's no working Claude Code login.
struct LoginCard: View {
    @EnvironmentObject var store: UsageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.waitingForLogin {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for you to log in…").font(.system(size: 12, weight: .medium))
                }
                Text("Finish in the Terminal window that just opened. Once Claude Code is ready, type /exit. This updates by itself.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open Terminal again") { store.reopenLoginTerminal() }
                    Button("Cancel") { store.cancelLogin() }
                }
                .controlSize(.small)
            } else {
                Text(store.problem ?? "You need to log in to Claude Code.")
                    .font(.system(size: 12, weight: .medium))
                Text("Log in once and the numbers will refresh by themselves.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { store.startLogin() } label: { Label("Log in", systemImage: "person.crop.circle.badge.checkmark") }
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }
}

struct UsageBar: View {
    let percent: Double
    let height: CGFloat

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(usageColor(percent))
                    .frame(width: max(height / 2, g.size.width * min(1, percent / 100)))
            }
        }
        .frame(height: height)
    }
}

struct TrendView: View {
    let days: [DayBar]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Daily usage").font(.system(size: 12))
                Spacer()
                Text("% of weekly limit · last 7 days").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            let scale = max(1, days.compactMap(\.used).max() ?? 0)  // busiest day fills the height
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days) { d in
                    VStack(spacing: 3) {
                        Text(d.used.map { "\(Int($0.rounded()))%" } ?? " ")
                            .font(.system(size: 9)).monospacedDigit()
                            .foregroundStyle(d.isToday ? .primary : .secondary)
                        GeometryReader { g in
                            VStack {
                                Spacer(minLength: 0)
                                if let u = d.used {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(trendColor(d.peak ?? 0))
                                        .frame(height: max(3, g.size.height * min(1, u / scale)))
                                } else {
                                    Capsule().fill(Color.primary.opacity(0.1)).frame(height: 3)
                                }
                            }
                        }
                        .frame(height: 40)
                        .help(d.used.map { u in
                            "Used \(Int(u.rounded()))% of your weekly limit. Highest session: \(Int((d.peak ?? 0).rounded()))%"
                        } ?? "No readings")
                        Text(d.label)
                            .font(.system(size: 9, weight: d.isToday ? .semibold : .regular))
                            .foregroundStyle(d.isToday ? .primary : .secondary)
                            .lineLimit(1)
                    }
                }
            }
            if days.allSatisfy({ $0.used == nil || $0.isToday }) {
                Text("Fills in as the app records readings.").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
    }
}

/// Coloured by the day's highest reading: grey for an ordinary day, orange when a session
/// came close, red only when one hit the limit.
/// Today follows the same rule; its label is bold instead of a different colour.
private func trendColor(_ peak: Double) -> Color {
    peak >= 99.5 ? .red : peak >= 75 ? .orange : Color.primary.opacity(0.3)
}

struct ModelsView: View {
    @EnvironmentObject var store: UsageStore
    private let palette: [Color] = [.accentColor, .secondary, Color.primary.opacity(0.25), .purple, .teal]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("By model · tokens").font(.system(size: 12))
                Spacer()
                Picker("", selection: $store.modelRange) {
                    ForEach(ModelRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)
                .controlSize(.small)
            }
            if store.models.isEmpty {
                Text("No Claude Code activity in this period.").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                GeometryReader { g in
                    HStack(spacing: 2) {
                        ForEach(Array(store.models.enumerated()), id: \.element.id) { i, m in
                            Rectangle().fill(palette[i % palette.count])
                                .frame(width: max(2, (g.size.width - CGFloat(store.models.count - 1) * 2) * m.fraction))
                        }
                    }
                }
                .frame(height: 6)
                .clipShape(Capsule())
                ForEach(Array(store.models.enumerated()), id: \.element.id) { i, m in
                    HStack {
                        RoundedRectangle(cornerRadius: 2).fill(palette[i % palette.count]).frame(width: 8, height: 8)
                        Text(m.name).font(.system(size: 11))
                        Spacer()
                        Text("\(Format.tokens(m.tokens)) · \(Int((m.fraction * 100).rounded()))%")
                            .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            Text("Claude Code on this Mac · excludes cached re-reads")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        }
    }
}

struct SettingsView: View {
    @AppStorage(Prefs.alert80) private var alert80 = true
    @AppStorage(Prefs.alert95) private var alert95 = true
    @AppStorage(Prefs.alertReset) private var alertReset = true
    @AppStorage(Prefs.menuBarShows) private var menuBarShows = MenuBarShows.session
    @StateObject private var ui = PopoverUIState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("Menu bar shows") {
                Picker("Menu bar shows", selection: $menuBarShows) {
                    ForEach(MenuBarShows.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            row("Alert at 80%") { Toggle("Alert at 80%", isOn: $alert80).labelsHidden() }
            row("Alert at 95%") { Toggle("Alert at 95%", isOn: $alert95).labelsHidden() }
            row("Alert when a busy 5-hour window resets") {
                Toggle("Alert when a busy 5-hour window resets", isOn: $alertReset).labelsHidden()
            }
            .help("Only for windows where you used \(Int(busyWindowPercent))% or more")
            row("Open at login") { Toggle("Open at login", isOn: $ui.openAtLogin).labelsHidden() }
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .font(.system(size: 11))
    }

    /// Label on the left, control in a shared right-hand column.
    private func row<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 12)
            control()
        }
    }
}

/// SwiftUI's menu bar window grows when its content grows (e.g. the login card or Settings appear)
/// but never shrinks back, and restores that stale size each time the popover reopens. This view sits
/// behind the popover content, so its own size is the content size: whenever that changes, or the
/// window is shown or resized, the window is fitted back to it, keeping its top edge under the menu bar.
private struct WindowFitter: NSViewRepresentable {
    func makeNSView(context: Context) -> FittingView { FittingView() }
    func updateNSView(_ view: FittingView, context: Context) { view.scheduleFit() }

    final class FittingView: NSView {
        private var observers: [NSObjectProtocol] = []

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleFit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            let names: [Notification.Name] = [
                NSWindow.didResizeNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didChangeOcclusionStateNotification,
            ]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.scheduleFit()
                }
            }
            scheduleFit()
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        func scheduleFit() {
            DispatchQueue.main.async { [weak self] in self?.fit() }
        }

        private func fit() {
            let size = bounds.size
            guard let window, size.width > 0, size.height > 0 else { return }
            let current = window.contentRect(forFrameRect: window.frame).size
            guard abs(current.height - size.height) > 0.5 || abs(current.width - size.width) > 0.5 else { return }
            var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
            frame.origin.x = window.frame.minX
            frame.origin.y = window.frame.maxY - frame.height
            window.setFrame(frame, display: true)
        }
    }
}

/// Plain ObservableObject instead of @State: the Command Line Tools ship without SwiftUI's macro plugin.
final class PopoverUIState: ObservableObject {
    @Published var showSettings = false
    @Published var tab: PopoverTab
    /// The Needs you row whose resume command was just copied, to say so for a moment.
    @Published var copiedID: String?

    init(tab: PopoverTab = .usage) { self.tab = tab }
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard openAtLogin != oldValue else { return }
            if openAtLogin { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            let actual = SMAppService.mainApp.status == .enabled
            if actual != openAtLogin { openAtLogin = actual }
        }
    }
}

