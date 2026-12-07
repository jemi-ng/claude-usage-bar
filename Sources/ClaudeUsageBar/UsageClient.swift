import AppKit
import Foundation

struct Limit {
    var percent: Double
    var resetsAt: Date?
}

struct UsageSnapshot {
    var session: Limit?
    var weekly: Limit?
    var fetchedAt: Date

    static func parse(_ data: Data, fetchedAt: Date) -> UsageSnapshot? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func limit(_ key: String) -> Limit? {
            guard let o = j[key] as? [String: Any],
                  let p = (o["utilization_precise"] as? NSNumber) ?? (o["utilization"] as? NSNumber)
            else { return nil }
            return Limit(percent: p.doubleValue, resetsAt: Dates.parseISO(o["resets_at"] as? String))
        }
        let s = limit("five_hour"), w = limit("seven_day")
        if s == nil && w == nil { return nil }
        return UsageSnapshot(session: s, weekly: w, fetchedAt: fetchedAt)
    }
}

enum UsageError: Error, Equatable {
    case noLogin
    case loginExpired
    case offline
    case http(Int)
    case badData
}

enum UsageClient {
    static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    /// Reads Claude Code's login through the `security` tool (no Keychain prompt for this app),
    /// falling back to ~/.claude/.credentials.json.
    static func readCredentials() -> [String: Any]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        var data = Data()
        if (try? p.run()) != nil {
            data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
        }
        if p.terminationStatus != 0 || data.isEmpty {
            let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/.credentials.json")
            data = (try? Data(contentsOf: file)) ?? Data()
        }
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return j["claudeAiOauth"] as? [String: Any]
    }

    /// The current access token, used only to notice when a login in Terminal has finished.
    static func currentToken() -> String? {
        readCredentials()?["accessToken"] as? String
    }

    /// Opens Terminal running `claude`: it logs in if needed, or renews an expired login on start.
    static func openLoginInTerminal() {
        let fm = FileManager.default
        let candidates = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                          fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude").path,
                          fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/local/claude").path]
        let claude = candidates.first { fm.isExecutableFile(atPath: $0) } ?? "claude"
        let script = """
        #!/bin/zsh -l
        clear
        echo "Claude Usage Bar: logging in to Claude Code."
        echo "If a browser opens, approve the login there."
        echo "When Claude Code is open and ready, type /exit and close this window."
        echo
        cd "$TMPDIR"
        '\(claude)'
        """
        // Kept outside the app's own data folder: macOS warns when Terminal opens files there.
        let url = fm.temporaryDirectory.appendingPathComponent("claude-usage-bar-login.command")
        try? script.write(to: url, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        NSWorkspace.shared.open(url)
    }

    /// Returns the raw JSON body and the plan name.
    static func fetch() async throws -> (Data, String?) {
        guard let creds = readCredentials(), let token = creds["accessToken"] as? String, !token.isEmpty else {
            throw UsageError.noLogin
        }
        // Skip the network call when the saved login has already run out.
        if let ms = (creds["expiresAt"] as? NSNumber)?.doubleValue, ms > 0,
           Date(timeIntervalSince1970: ms / 1000) < Date() {
            throw UsageError.loginExpired
        }
        let plan = (creds["subscriptionType"] as? String).map { $0.capitalized }
        var req = URLRequest(url: usageURL)
        req.timeoutInterval = 15
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw UsageError.offline
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return (data, plan)
        case 401, 403: throw UsageError.loginExpired
        default: throw UsageError.http(code)
        }
    }
}
