import Foundation

/// One Git subprocess at a time per instance. Background reads are isolated
/// from global configuration and hooks. Only an explicit commit uses hooks.
final class GitCommand: @unchecked Sendable {
    enum Mode: Sendable {
        case inspection
        case userIgnores
        case commit(index: String)
    }

    enum Failure: Error, Equatable {
        case unavailable, timedOut, cancelled, tooLarge
        case exit(Int32)
    }

    private let process = Process()
    private let lock = NSLock()
    private var failure: Failure?

    private func stop(_ reason: Failure) {
        lock.lock()
        defer { lock.unlock() }
        guard failure == nil else { return }
        failure = reason
        if process.isRunning { process.terminate() }
    }

    private func run(at path: String, arguments: [String], timeout: TimeInterval, mode: Mode) throws -> Data {
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        var options = [
            "--no-optional-locks", "--no-pager", "-C", path,
            "-c", "core.fsmonitor=false", "-c", "maintenance.auto=false", "-c", "gc.auto=0",
            "-c", "core.untrackedCache=false", "-c", "core.preloadIndex=false",
        ]
        var environment = [
            "HOME": NSHomeDirectory(),
            "PATH": "/usr/bin:/bin", "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0",
            "GIT_TERMINAL_PROMPT": "0", "GIT_ALLOW_PROTOCOL": "", "GIT_NO_LAZY_FETCH": "1",
            "GIT_CEILING_DIRECTORIES": (path as NSString).deletingLastPathComponent,
        ]
        environment["XDG_CONFIG_HOME"] = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
        if case .inspection = mode {
            environment["GIT_CONFIG_NOSYSTEM"] = "1"
            environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        }
        if case .commit(let index) = mode {
            environment["GIT_INDEX_FILE"] = index
            environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
            environment["TMPDIR"] = NSTemporaryDirectory()
            environment["USER"] = NSUserName()
        } else {
            options += ["-c", "core.hooksPath=/dev/null"]
        }
        process.arguments = options + arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = pipe
        lock.lock()
        if let failure {
            lock.unlock()
            throw failure
        }
        do { try process.run() } catch {
            lock.unlock()
            throw Failure.unavailable
        }
        lock.unlock()

        let timer = DispatchWorkItem { [weak self] in self?.stop(.timedOut) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        defer { timer.cancel() }

        var result = Data()
        while true {
            let data = pipe.fileHandleForReading.availableData
            if data.isEmpty { break }
            if result.count + data.count > 16 * 1024 * 1024 {
                stop(.tooLarge)
                break
            }
            result.append(data)
        }
        process.waitUntilExit()
        lock.lock()
        defer { lock.unlock() }
        if let failure { throw failure }
        guard process.terminationStatus == 0 else { throw Failure.exit(process.terminationStatus) }
        return result
    }

    static func output(
        at path: String, _ arguments: [String], timeout: TimeInterval = 6, mode: Mode = .inspection
    ) async throws -> Data {
        guard !Task.isCancelled else { throw Failure.cancelled }
        guard path.hasPrefix("/"), path != "/", !path.utf8.contains(0) else { throw Failure.unavailable }
        let command = GitCommand()
        let qos: DispatchQoS.QoSClass = Task.currentPriority <= .utility ? .utility : .userInitiated
        let result: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: qos).async {
                    continuation.resume(
                        with: Result {
                            try command.run(at: path, arguments: arguments, timeout: timeout, mode: mode)
                        })
                }
            }
        } onCancel: {
            // Cancellation may run inline on the main actor while Process.run holds the lock.
            DispatchQueue.global(qos: .utility).async { command.stop(.cancelled) }
        }
        guard !Task.isCancelled else { throw Failure.cancelled }
        return result
    }
}
