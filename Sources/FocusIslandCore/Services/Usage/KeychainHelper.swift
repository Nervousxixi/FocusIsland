import Foundation

/// Keychain access through `/usr/bin/security` instead of calling the Security framework directly.
///
/// The app is ad-hoc signed, so every rebuild is a new code identity and the keychain's
/// "Always Allow" never sticks: each new build asked for the login password again. The system
/// `security` tool has a stable Apple signature, Claude Code itself reads and writes its
/// credentials through it, and items this app creates through it are readable the same way.
public enum KeychainHelper {
    private static let securityToolPath = "/usr/bin/security"
    /// Marks items written by this helper; their payload is base64 so it survives the tool's text output.
    private static let base64Prefix = "b64:"

    public static func save(service: String, account: String, data: Data) -> Bool {
        let payload = base64Prefix + data.base64EncodedString()
        let hex = Data(payload.utf8).map { String(format: "%02x", $0) }.joined()
        // Fed through interactive mode on stdin so the secret never shows up in the process list.
        let command = "add-generic-password -U -s \(quoted(service)) -a \(quoted(account)) -X \(hex)\n"
        return run(arguments: ["-i"], stdin: Data(command.utf8)).status == 0
    }

    public static func load(service: String, account: String? = nil) -> Data? {
        var args = ["find-generic-password", "-s", service]
        if let account {
            args += ["-a", account]
        }
        args.append("-w")
        let result = run(arguments: args, stdin: nil)
        guard result.status == 0,
              let text = String(data: result.output, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }
        if text.hasPrefix(base64Prefix) {
            return Data(base64Encoded: String(text.dropFirst(base64Prefix.count)))
        }
        // Items written by other tools (Claude Code) or by pre-1.1.1 builds: plain text.
        return Data(text.utf8)
    }

    public static func delete(service: String, account: String) {
        _ = run(arguments: ["delete-generic-password", "-s", service, "-a", account], stdin: nil)
    }

    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func run(arguments: [String], stdin: Data?) -> (status: Int32, output: Data) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: securityToolPath)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        let inPipe = Pipe()
        proc.standardInput = stdin == nil ? FileHandle.nullDevice : inPipe
        do {
            try proc.run()
        } catch {
            return (-1, Data())
        }
        if let stdin {
            inPipe.fileHandleForWriting.write(stdin)
            try? inPipe.fileHandleForWriting.close()
        }
        let output = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus, output)
    }
}
