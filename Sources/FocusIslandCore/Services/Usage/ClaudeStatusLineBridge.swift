import Foundation

/// Claude usage handed over by Claude Code itself, with no request to Anthropic.
///
/// Claude Code gives its status line command the account's 5-hour and 7-day usage
/// (`rate_limits`) after every reply. A line in that command writes them to
/// `claude_rate_limits.json` next to Tokenisle's settings:
///
///     {"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},
///                     "seven_day":{"used_percentage":41.2,"resets_at":1738857600}},
///      "written_at":1738420000}
///
/// Only those numbers are in the file: no token, no conversation content. While Claude Code is in
/// use the card reads them from here, so it no longer competes with Claude Code for the rate-limited
/// `/api/oauth/usage` endpoint (which answered 429 when both asked).
public enum ClaudeStatusLineBridge {
    public static let fileName = "claude_rate_limits.json"
    /// Numbers written within this long are used instead of asking the endpoint.
    public static let freshFor: TimeInterval = 10 * 60

    public static func defaultURL() -> URL {
        PersistencePaths().baseDirectory.appendingPathComponent(fileName)
    }

    /// The file in the pre-rename folder (`Application Support/Tokenisle`). A status line set up
    /// before the rename still runs the old helper, which writes there, so it is read as well.
    /// Nil when a data-directory override is set.
    public static func legacyDefaultURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        guard AppIdentity.firstEnvironmentValue(AppIdentity.dataDirectoryEnvironmentNames, in: environment) == nil else { return nil }
        return PersistencePaths.legacyBaseDirectory().appendingPathComponent(fileName)
    }

    /// The newest usable numbers among `urls` (e.g. the current and the pre-rename file).
    public static func read(at urls: [URL], maxAge: TimeInterval, now: Date = Date()) -> AIUsageSnapshot? {
        urls.compactMap { read(at: $0, maxAge: maxAge, now: now) }.max { $0.updatedAt < $1.updatedAt }
    }

    /// The newest modification date among `urls`.
    public static func latestModificationDate(of urls: [URL]) -> Date? {
        urls.compactMap { modificationDate(of: $0) }.max()
    }

    /// The bridged usage if the file holds at least one window, was written within `maxAge`, and
    /// no window in it has passed its reset time (its percentage would be out of date).
    public static func read(at url: URL, maxAge: TimeInterval, now: Date = Date()) -> AIUsageSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data, maxAge: maxAge, now: now, fileDate: modificationDate(of: url))
    }

    /// Reads either the full form above, or the bare `rate_limits` object (what
    /// `plutil -extract rate_limits json` writes, with no jq needed); a file without
    /// `written_at` is dated by `fileDate`, its modification time.
    public static func parse(_ data: Data, maxAge: TimeInterval, now: Date = Date(), fileDate: Date? = nil) -> AIUsageSnapshot? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let limits: [String: Any]
        if let wrapped = json["rate_limits"] as? [String: Any] {
            limits = wrapped
        } else if json["five_hour"] != nil || json["seven_day"] != nil {
            limits = json
        } else {
            return nil
        }
        let writtenAt: Date
        if let seconds = number(json["written_at"]) {
            writtenAt = Date(timeIntervalSince1970: seconds)
        } else if let fileDate {
            writtenAt = fileDate
        } else {
            return nil
        }
        // A clock a little off is fine; a file "from the future" is not trusted.
        guard now.timeIntervalSince(writtenAt) <= maxAge, writtenAt.timeIntervalSince(now) < 120 else { return nil }

        var windows: [UsageWindow?] = []
        for (key, label) in [("five_hour", "5h"), ("seven_day", "7d")] {
            guard let window = limits[key] as? [String: Any] else { windows.append(nil); continue }
            guard let used = number(window["used_percentage"]) else { return nil }
            let resetsAt = number(window["resets_at"]).map { Date(timeIntervalSince1970: $0) }
            if let resetsAt, resetsAt <= now { return nil }
            windows.append(UsageWindow(label: label, usedPercent: used, resetsAt: resetsAt))
        }
        guard windows.contains(where: { $0 != nil }) else { return nil }
        return AIUsageSnapshot(
            platform: .claude,
            primaryWindow: windows[0],
            secondaryWindow: windows[1],
            state: .connected,
            updatedAt: writtenAt,
            sourceName: "Claude Code"
        )
    }

    // MARK: - Setup for anyone (no jq, any existing status line)

    /// A small script Tokenisle keeps next to its settings. Claude Code runs it as the status
    /// line: it writes the usage file, then runs the user's own status line command (passed as
    /// its one argument) with the same input, so their status line looks the same as before.
    public static let helperFileName = "claude-statusline-bridge.sh"

    public static let helperScript = """
    #!/bin/sh
    # Tokenisle: hands Claude Code's 5-hour / 7-day usage % to Tokenisle (no token, no chat
    # content), then runs your own status line command, if any, with the same input.
    input=$(cat)
    dir="$HOME/Library/Application Support/Tokenisle"
    if [ -d "$dir" ]; then
      printf '%s' "$input" | /usr/bin/plutil -extract rate_limits json -o "$dir/.claude_rate_limits.tmp" - 2>/dev/null \\
        && mv -f "$dir/.claude_rate_limits.tmp" "$dir/\(fileName)"
    fi
    if [ -n "$1" ]; then
      printf '%s' "$input" | /bin/sh -c "$1"
    fi

    """

    public static func helperURL() -> URL {
        PersistencePaths().baseDirectory.appendingPathComponent(helperFileName)
    }

    /// Writes the helper script (executable) to `url`.
    public static func installHelper(at url: URL = helperURL()) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(helperScript.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// The status line command that runs the helper and then `original` (the user's own
    /// command, kept as one single-quoted argument), e.g.
    /// `sh "$HOME/Library/Application Support/Tokenisle/claude-statusline-bridge.sh" 'bash ~/.claude/statusline.sh'`.
    public static func statusLineCommand(wrapping original: String?) -> String {
        let helper = "sh \"$HOME/Library/Application Support/Tokenisle/\(helperFileName)\""
        guard let original = original?.trimmingCharacters(in: .whitespacesAndNewlines), !original.isEmpty else {
            return helper
        }
        let quoted = "'" + original.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return helper + " " + quoted
    }

    /// The `statusLine` entry to put in `~/.claude/settings.json`, as JSON text.
    public static func statusLineSettingsSnippet(wrapping original: String?) -> String {
        let command = statusLineCommand(wrapping: original)
        let value = (try? JSONSerialization.data(withJSONObject: [command], options: [.withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) }
            .map { String($0.dropFirst().dropLast()) } ?? "\"\(command)\""
        return "\"statusLine\": {\n  \"type\": \"command\",\n  \"command\": \(value)\n}"
    }

    /// The status line command in Claude Code's settings file, if one is set.
    public static func currentStatusLineCommand(settingsURL: URL) -> String? {
        guard let data = try? Data(contentsOf: settingsURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let statusLine = json["statusLine"] as? [String: Any],
              let command = statusLine["command"] as? String else { return nil }
        return command
    }

    /// Whether that command already hands the usage over: it runs the helper, or a script of
    /// its own that writes the usage file (`scriptText`, the script the command names, if any).
    public static func commandBridges(_ command: String?, scriptText: String? = nil) -> Bool {
        guard let command else { return false }
        if command.contains(helperFileName) || command.contains(fileName) { return true }
        return scriptText?.contains(fileName) ?? false
    }

    /// The script file a status line command runs (`bash ~/x.sh`, `~/x.sh`, `sh "/path/x.sh"`).
    public static func scriptPath(in command: String, home: String = NSHomeDirectory()) -> String? {
        let tokens = command.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
        guard let token = tokens.first(where: { $0.hasSuffix(".sh") || $0.hasSuffix(".bash") || $0.hasSuffix(".zsh") }) else { return nil }
        if token.hasPrefix("~/") { return (home as NSString).appendingPathComponent(String(token.dropFirst(2))) }
        if token.hasPrefix("$HOME/") { return (home as NSString).appendingPathComponent(String(token.dropFirst(6))) }
        return token
    }

    /// When the file was last written (cheap: one `stat`), to notice new numbers between polls.
    public static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let d as Double: return d.isFinite ? d : nil
        case let i as Int: return Double(i)
        case let n as NSNumber: return n.doubleValue
        default: return nil
        }
    }
}
