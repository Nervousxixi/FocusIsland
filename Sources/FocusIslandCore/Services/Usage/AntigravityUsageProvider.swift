import Foundation
import AppKit

/// Antigravity usage, tried in this order:
/// - Path A: run the local `agy usage --json` CLI (found under `~/.local/bin`, `/usr/local/bin` or
///   `/opt/homebrew/bin`).
/// - Path B: if a running Antigravity language server is found with `ps`, read its CSRF token from
///   its arguments, find its port with `lsof`, and ask it over `https://127.0.0.1` (self-signed, so
///   TLS checks are skipped for localhost only — see `LocalhostTLSDelegate`).
/// Nothing leaves the machine except what `agy` itself sends. All child processes run through
/// `ProcessRunner` with timeouts.
public struct AntigravityUsageProvider: Sendable {
    /// `agy usage --json` talks to the network; give it this long before giving up on it.
    static let cliTimeout: TimeInterval = 15
    /// `ps` / `lsof` answer in well under a second; anything longer is stuck.
    static let toolTimeout: TimeInterval = 5

    public init() {}

    /// Where `agy` gets installed; the first executable one is used.
    public static func agyCandidatePaths(home: String = NSHomeDirectory()) -> [String] {
        [
            (home as NSString).appendingPathComponent(".local/bin/agy"),
            "/usr/local/bin/agy",
            "/opt/homebrew/bin/agy"
        ]
    }

    public static func locateAgy(
        candidates: [String] = agyCandidatePaths(),
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        candidates.first(where: isExecutable)
    }

    public var isCLIInstalled: Bool { Self.locateAgy() != nil }

    public func fetchUsage() async -> AIUsageSnapshot {
        let binary = Self.locateAgy()

        // Path A: Official `agy usage --json` CLI (primary in Antigravity 2.38+)
        var cliRun: ProcessRunner.Result?
        if let binary {
            let run = await runAgyCLI(binary: binary)
            cliRun = run
            if let cliResult = Self.interpretCLIResult(status: run.status, output: run.text, timedOut: run.timedOut) {
                return cliResult
            }
        }

        // Path B: Local running language_server (for builds that expose --csrf_token in argv)
        if let localSnapshot = await probeRunningLanguageServer() {
            return localSnapshot
        }

        return AIUsageSnapshot(
            platform: .antigravity,
            state: Self.unansweredState(
                agyInstalled: binary != nil,
                cliStatus: cliRun?.status,
                cliOutput: cliRun?.text ?? "",
                cliTimedOut: cliRun?.timedOut ?? false,
                cliLaunchFailed: cliRun?.launchFailed ?? false
            ),
            sourceName: "agy CLI"
        )
    }

    /// Neither `agy` nor a running Antigravity gave usage. Only a missing `agy` or an `agy` that
    /// asks for a sign-in opens the sign-in flow; a timeout, a network failure or an unreadable
    /// answer is an error the Retry button refetches (no Terminal window).
    public static func unansweredState(
        agyInstalled: Bool,
        cliStatus: Int32?,
        cliOutput: String,
        cliTimedOut: Bool,
        cliLaunchFailed: Bool = false
    ) -> ProviderConnectionState {
        guard agyInstalled else { return .needsAuth(.agyNotInstalled) }
        if cliTimedOut { return .error(.timedOut) }
        if looksLikeSignInPrompt(cliOutput) { return .needsAuth(.agyNotSignedIn) }
        if looksOffline(cliOutput) { return .error(.offline) }
        if cliLaunchFailed { return .error(.requestFailed) }
        if cliStatus == 0 { return .error(.invalidResponse) }
        return .error(.requestFailed)
    }

    /// `agy` output that asks the user to sign in.
    static func looksLikeSignInPrompt(_ output: String) -> Bool {
        let markers = ["sign in", "sign-in", "signin", "log in", "login", "not logged", "unauthenticated", "not authenticated"]
        return markers.contains { output.localizedCaseInsensitiveContains($0) }
    }

    /// `agy` output that says the network is unreachable.
    static func looksOffline(_ output: String) -> Bool {
        let markers = ["offline", "no internet", "network is unreachable", "not connected to the internet",
                       "could not resolve", "couldn't resolve", "no such host", "enotfound", "econnrefused", "network error"]
        return markers.contains { output.localizedCaseInsensitiveContains($0) }
    }

    /// Opens Terminal to let user sign in to `agy` interactively once.
    /// Returns false without opening anything when `agy` is not installed: the script could only fail.
    @discardableResult
    public func launchCLISignIn(english: Bool = false) -> Bool {
        guard let agyBin = Self.locateAgy() else { return false }
        let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("focusisland_agy_login.command")
        let script = Self.signInScript(agyPath: agyBin, english: english)
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        } catch {
            return false
        }
        DispatchQueue.main.async {
            _ = NSWorkspace.shared.open(scriptURL)
        }
        return true
    }

    public static func signInScript(agyPath: String, english: Bool) -> String {
        let title = L10n.t("=== FocusIsland: 正在启动 Antigravity (agy) 登录 ===", "=== FocusIsland: Starting Antigravity (agy) Sign-In ===", english: english)
        let note = L10n.t("完成登录后可直接关闭此终端窗口，FocusIsland 会自动刷新配额。", "Once signed in, you can close this Terminal window — FocusIsland will refresh your usage automatically.", english: english)
        let quotedPath = "'" + agyPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        #!/bin/bash
        clear
        echo "\(title)"
        echo "\(note)"
        echo ""
        \(quotedPath)
        """
    }

    // MARK: - Path A: `agy usage --json` CLI

    private func runAgyCLI(binary: String) async -> ProcessRunner.Result {
        await Task.detached {
            ProcessRunner.run(binary, arguments: ["usage", "--json"], timeout: Self.cliTimeout, mergeStandardError: true)
        }.value
    }

    /// nil means "no answer from the CLI": try the running app next.
    /// Usage that parses wins over a sign-in word somewhere in the JSON.
    public static func interpretCLIResult(status: Int32, output: String, timedOut: Bool, now: Date = Date()) -> AIUsageSnapshot? {
        if timedOut { return nil }
        if status == 0, let data = output.data(using: .utf8), let parsed = try? parseCLIJSON(data, now: now) {
            return parsed
        }
        if looksLikeSignInPrompt(output) {
            return AIUsageSnapshot(
                platform: .antigravity,
                state: .needsAuth(.agyNotSignedIn),
                sourceName: "agy CLI"
            )
        }
        return nil
    }

    // MARK: - Path B: Local Language Server Connect-RPC

    private func probeRunningLanguageServer() async -> AIUsageSnapshot? {
        guard let target = await Task.detached(operation: { findLanguageServerTarget() }).value else { return nil }
        for port in target.ports {
            if let snap = await queryGetUserStatus(port: port, csrfToken: target.csrfToken) {
                return snap
            }
        }
        return nil
    }

    private struct ServerTarget: Sendable {
        let pid: Int
        let csrfToken: String
        let ports: [Int]
    }

    private func findLanguageServerTarget() -> ServerTarget? {
        let psOutput = runCommand("/bin/ps", args: ["-axo", "pid,args"])
        for line in psOutput.split(separator: "\n") {
            let s = String(line)
            guard s.contains("language_server") && s.contains("antigravity") else { continue }
            guard let token = extractFlag("--csrf_token", from: s) else { continue }
            let trimmed = s.trimmingCharacters(in: .whitespaces)
            guard let pidStr = trimmed.split(separator: " ").first, let pid = Int(pidStr) else { continue }
            let lsofOutput = runCommand("/usr/sbin/lsof", args: ["-nP", "-a", "-p", "\(pid)", "-iTCP", "-sTCP:LISTEN"])
            let ports = parseListeningPorts(from: lsofOutput)
            if !ports.isEmpty {
                return ServerTarget(pid: pid, csrfToken: token, ports: ports)
            }
        }
        return nil
    }

    private func queryGetUserStatus(port: Int, csrfToken: String) async -> AIUsageSnapshot? {
        guard let url = URL(string: "https://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/GetUserStatus") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 4
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(csrfToken, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        request.httpBody = #"{"metadata":{"ideName":"antigravity"}}"#.data(using: .utf8)

        let delegate = LocalhostTLSDelegate()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            return try? Self.parseGetUserStatusJSON(data)
        } catch {
            return nil
        }
    }

    // MARK: - Pure Parsers (Unit-Tested)

    public static func parseGetUserStatusJSON(_ data: Data, now: Date = Date()) throws -> AIUsageSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let userStatus = root["userStatus"] as? [String: Any] else {
            throw NSError(domain: "AGYUsage", code: 1, userInfo: [NSLocalizedDescriptionKey: "缺少 userStatus"])
        }

        var samples: [(Double, Date?)] = []
        collectQuotaSamples(from: userStatus, into: &samples)

        guard !samples.isEmpty else {
            throw NSError(domain: "AGYUsage", code: 2, userInfo: [NSLocalizedDescriptionKey: "未找到配额字段"])
        }

        let peakUsed = samples.map(\.0).max() ?? 0
        let avgUsed = samples.map(\.0).reduce(0, +) / Double(samples.count)
        let earliestReset = samples.compactMap(\.1).min()

        let primary = UsageWindow(label: UsageWindow.quotaLabel, usedPercent: peakUsed, resetsAt: earliestReset)
        let secondary = samples.count > 1 ? UsageWindow(label: UsageWindow.averageLabel, usedPercent: avgUsed, resetsAt: earliestReset) : nil

        return AIUsageSnapshot(
            platform: .antigravity,
            primaryWindow: primary,
            secondaryWindow: secondary,
            state: .connected,
            updatedAt: now,
            sourceName: "Antigravity Local"
        )
    }

    public static func parseCLIJSON(_ data: Data, now: Date = Date()) throws -> AIUsageSnapshot {
        let root = try JSONSerialization.jsonObject(with: data)

        // 1. Parse real `agy usage --json` response TSV table (e.g. "Gemini Models\tFive Hour Limit Remaining\t57%\t2026-12-08T21:45:13Z")
        if let dict = root as? [String: Any],
           let responseText = dict["response"] as? String,
           let parsed = parseAgyResponseTSV(responseText, now: now) {
            return parsed
        }

        if let dict = root as? [String: Any],
           let windows = dict["windows"] as? [[String: Any]], !windows.isEmpty {
            let parsedWindows: [UsageWindow] = windows.enumerated().compactMap { index, window in
                guard let used = extractPercent(from: window) else { return nil }
                let defaultLabel = index == 0 ? "5h" : "7d"
                let label = (window["label"] as? String) ?? defaultLabel
                let reset = extractResetDate(from: window)
                return UsageWindow(label: label, usedPercent: used, resetsAt: reset)
            }
            if let primary = parsedWindows.first {
                let secondary = parsedWindows.count > 1 ? parsedWindows[1] : nil
                return AIUsageSnapshot(
                    platform: .antigravity,
                    primaryWindow: primary,
                    secondaryWindow: secondary,
                    state: .connected,
                    updatedAt: now,
                    sourceName: "agy CLI"
                )
            }
        }

        // Handle protobuf-JSON (`quota_summary`, `quotaSummary`, `buckets`, `models`, `quota_info`, etc.)
        var samples: [(Double, Date?)] = []
        collectQuotaSamples(from: root, into: &samples)

        guard !samples.isEmpty else {
            throw NSError(domain: "AGYUsage", code: 4, userInfo: [NSLocalizedDescriptionKey: "未识别 CLI 配额结构"])
        }

        let peakUsed = samples.map(\.0).max() ?? 0
        let avgUsed = samples.map(\.0).reduce(0, +) / Double(samples.count)
        let earliestReset = samples.compactMap(\.1).min()

        return AIUsageSnapshot(
            platform: .antigravity,
            primaryWindow: UsageWindow(label: UsageWindow.quotaLabel, usedPercent: peakUsed, resetsAt: earliestReset),
            secondaryWindow: samples.count > 1 ? UsageWindow(label: UsageWindow.averageLabel, usedPercent: avgUsed, resetsAt: earliestReset) : nil,
            state: .connected,
            updatedAt: now,
            sourceName: "agy CLI"
        )
    }

    private static func parseAgyResponseTSV(_ text: String, now: Date) -> AIUsageSnapshot? {
        var gemini5h: UsageWindow?
        var geminiWeekly: UsageWindow?
        var claudeGptWeeklyUsed: Double?

        for rawLine in text.split(separator: "\n") {
            let cols = rawLine.split(separator: "\t").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 3 else { continue }
            let group = cols[0]
            let bucketName = cols[1]
            let pctStr = cols[2].replacingOccurrences(of: "%", with: "")
            guard let remainingPct = Double(pctStr) else { continue }
            let usedPct = min(max(100.0 - remainingPct, 0), 100)
            let resetDate: Date? = (cols.count >= 4) ? DateParsing.parseISO8601(cols[3]) : nil
            let validReset = resetDate.flatMap { $0.timeIntervalSince1970 > 1_000_000 ? $0 : nil }

            if group.localizedCaseInsensitiveContains("Gemini") {
                if bucketName.localizedCaseInsensitiveContains("Five Hour") {
                    gemini5h = UsageWindow(label: "5h", usedPercent: usedPct, resetsAt: validReset)
                } else if bucketName.localizedCaseInsensitiveContains("Weekly") {
                    geminiWeekly = UsageWindow(label: "7d", usedPercent: usedPct, resetsAt: validReset)
                }
            } else if group.localizedCaseInsensitiveContains("Claude") && bucketName.localizedCaseInsensitiveContains("Weekly") {
                claudeGptWeeklyUsed = usedPct
            }
        }

        guard gemini5h != nil || geminiWeekly != nil else { return nil }
        let note = claudeGptWeeklyUsed.map { UsageNote.claudeGPTWeekly(percent: Int(round($0))) }
        return AIUsageSnapshot(
            platform: .antigravity,
            primaryWindow: gemini5h ?? geminiWeekly,
            secondaryWindow: gemini5h != nil ? geminiWeekly : nil,
            note: note,
            state: .connected,
            updatedAt: now,
            sourceName: "agy CLI"
        )
    }

    private static func collectQuotaSamples(from node: Any, into result: inout [(Double, Date?)]) {
        if let dict = node as? [String: Any] {
            if let pct = extractPercent(from: dict) {
                result.append((pct, extractResetDate(from: dict)))
            }
            for (_, v) in dict {
                collectQuotaSamples(from: v, into: &result)
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                collectQuotaSamples(from: item, into: &result)
            }
        }
    }

    private static func extractPercent(from dict: [String: Any]) -> Double? {
        if let u = dict["usedPercent"] as? Double { return u }
        if let u = dict["used_percent"] as? Double { return u }
        if let u = dict["usagePercent"] as? Double { return u }
        if let u = dict["usage_percent"] as? Double { return u }
        if let r = dict["remainingFraction"] as? Double { return (1.0 - min(max(r, 0), 1)) * 100.0 }
        if let r = dict["remaining_fraction"] as? Double { return (1.0 - min(max(r, 0), 1)) * 100.0 }
        if let u = dict["usedFraction"] as? Double { return min(max(u, 0), 1) * 100.0 }
        if let u = dict["used_fraction"] as? Double { return min(max(u, 0), 1) * 100.0 }
        return nil
    }

    private static func extractResetDate(from dict: [String: Any]) -> Date? {
        let str = (dict["resetsAt"] as? String)
            ?? (dict["resetTime"] as? String)
            ?? (dict["reset_time"] as? String)
        return str.flatMap(DateParsing.parseISO8601)
    }

    private func runCommand(_ path: String, args: [String]) -> String {
        // Reads while the command runs (a large `ps` listing no longer fills the pipe and hangs)
        // and gives up after a few seconds.
        let result = ProcessRunner.run(path, arguments: args, timeout: Self.toolTimeout)
        return result.timedOut ? "" : result.text
    }

    private func extractFlag(_ flag: String, from line: String) -> String? {
        let parts = line.split(separator: " ").map(String.init)
        for (i, part) in parts.enumerated() {
            if part == flag, i + 1 < parts.count {
                return parts[i + 1]
            }
            if part.hasPrefix(flag + "=") {
                return String(part.dropFirst(flag.count + 1))
            }
        }
        return nil
    }

    private func parseListeningPorts(from lsof: String) -> [Int] {
        var ports: [Int] = []
        for line in lsof.split(separator: "\n") {
            let s = String(line)
            if let range = s.range(of: #":(\d+)\s+\(LISTEN\)"#, options: .regularExpression) {
                let sub = s[range].replacingOccurrences(of: "(LISTEN)", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                if let p = Int(sub), !ports.contains(p) {
                    ports.append(p)
                }
            }
        }
        return ports
    }
}

private final class LocalhostTLSDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let host = challenge.protectionSpace.host
        if (host == "127.0.0.1" || host == "localhost"),
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
