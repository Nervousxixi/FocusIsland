import Foundation

/// A short local log of how usage fetches went (`usage_diagnostics.log` next to the settings),
/// to tell "signed out" from "page too slow" or "rate limited" after the fact. It records only
/// outcomes, timings and page state (URL path, visibility); never tokens, cookies, page text or
/// numbers beyond the usage percentages already shown. Nothing is sent anywhere.
public enum UsageDiagnostics {
    /// The log keeps about this many of the latest lines.
    static let maxLines = 400

    nonisolated(unsafe) static var fileURL: URL? = PersistencePaths().baseDirectory
        .appendingPathComponent("usage_diagnostics.log")

    private static let queue = DispatchQueue(label: "FocusIsland.UsageDiagnostics", qos: .utility)
    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current
        return f
    }()

    /// One word for the log: connected 12%, needsAuth(…), error(…).
    public static func outcome(of snapshot: AIUsageSnapshot) -> String {
        switch snapshot.state {
        case .connected:
            let source = snapshot.sourceName.isEmpty ? "" : " via \(snapshot.sourceName)"
            return "connected \(Int(snapshot.primaryWindow?.usedPercent ?? -1))%\(source)"
        case .needsAuth(let reason): return "needsAuth(\(reason))"
        case .error(let reason): return "error(\(reason))"
        case .loading: return "loading"
        }
    }

    public static func record(_ platform: AIPlatform, _ event: String, at date: Date = Date()) {
        guard let url = fileURL else { return }
        let line = "\(stamp.string(from: date)) \(platform.rawValue) \(event)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            text += line
            let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
            if lines.count > maxLines {
                text = lines.suffix(maxLines).joined(separator: "\n") + "\n"
            }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
