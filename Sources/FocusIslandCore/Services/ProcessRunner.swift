import Foundation

/// Runs a short-lived command and collects its output without the two classic hangs:
/// - waiting for exit before reading, which deadlocks once the output fills the pipe buffer
///   (`ps -axo pid,args` easily passes 64 KB on a busy Mac);
/// - a child that never exits, or a grandchild that keeps the pipe open after the child exits.
///
/// Output is drained on a background handler while the process runs, the process is terminated
/// (then killed) after `timeout`, and the read side is abandoned shortly after exit at the latest.
public enum ProcessRunner {
    public struct Result: Sendable {
        public let status: Int32
        public let output: Data
        public let timedOut: Bool
        /// The executable could not be started at all.
        public let launchFailed: Bool

        public var text: String { String(decoding: output, as: UTF8.self) }
    }

    /// Blocking; call it off the main thread.
    public static func run(
        _ path: String,
        arguments: [String],
        timeout: TimeInterval,
        mergeStandardError: Bool = false,
        maxOutputBytes: Int = 8 * 1024 * 1024
    ) -> Result {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        // Never let a tool wait for input from the app (an interactive sign-in prompt would hang).
        proc.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = mergeStandardError ? pipe : FileHandle.nullDevice

        let buffer = OutputBuffer(limit: maxOutputBytes)
        let eof = DispatchSemaphore(value: 0)
        let exited = DispatchSemaphore(value: 0)
        let reader = pipe.fileHandleForReading
        reader.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                eof.signal()
            } else {
                buffer.append(chunk)
            }
        }
        proc.terminationHandler = { _ in exited.signal() }

        do {
            try proc.run()
        } catch {
            reader.readabilityHandler = nil
            return Result(status: -1, output: Data(), timedOut: false, launchFailed: true)
        }

        var timedOut = false
        if exited.wait(timeout: .now() + max(0.05, timeout)) == .timedOut {
            timedOut = true
            proc.terminate()
            if exited.wait(timeout: .now() + 1) == .timedOut {
                kill(proc.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 1)
            }
        }
        // Normally EOF follows exit at once; a grandchild holding the pipe must not hold us.
        if eof.wait(timeout: .now() + 0.5) == .timedOut {
            reader.readabilityHandler = nil
        }
        let status = proc.isRunning ? -1 : proc.terminationStatus
        return Result(status: status, output: buffer.data, timedOut: timedOut, launchFailed: false)
    }

    private final class OutputBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Data()
        private let limit: Int

        init(limit: Int) { self.limit = limit }

        func append(_ chunk: Data) {
            lock.lock()
            defer { lock.unlock() }
            let room = limit - storage.count
            guard room > 0 else { return }
            storage.append(chunk.prefix(room))
        }

        var data: Data {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }
}
