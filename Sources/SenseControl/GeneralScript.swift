import CryptoKit
import Darwin
import Foundation

// A local selection pins the exact file contents. This descriptor stays in preferences.
struct GeneralScript: Codable, Equatable {
    let path: String
    private let digest: String

    enum Failure: String, LocalizedError {
        case invalid = "Choose a local .sh, .bash, .zsh, .command, .applescript or .scpt file."
        case unavailable = "Cannot read this script. Choose the file again."
        case size = "Choose a non-empty script no larger than 1 MB."
        case changed = "Script changed. Review it and choose the file again to allow this version."
        case busy = "A script is already running."
        case launch = "Could not start the selected script."
        case timeout = "Script timed out."
        case failed = "Script ended with an error."
        var errorDescription: String? { rawValue }
    }

    private static func interpreter(for path: String) -> [String]? {
        switch (path as NSString).pathExtension.lowercased() {
        case "sh": return ["/bin/sh"]
        case "bash": return ["/bin/bash", "--noprofile", "--norc"]
        case "command", "zsh": return ["/bin/zsh", "-f"]
        case "applescript", "scpt": return ["/usr/bin/osascript"]
        default: return nil
        }
    }

    var isValid: Bool {
        path.hasPrefix("/") && !path.utf8.contains(0) && Self.interpreter(for: path) != nil
            && digest.utf8.count == 64 && digest.allSatisfy(\.isHexDigit)
    }

    static func select(_ url: URL) throws -> Self {
        guard url.isFileURL, ["", "localhost"].contains(url.host ?? ""),
            Self.interpreter(for: url.path) != nil else { throw Failure.invalid }
        let bytes = try read(url.path)
        return Self(path: url.path, digest: hash(bytes))
    }

    private static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func read(_ path: String) throws -> Data {
        // Check the open descriptor, including the volume, before reading any bytes.
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw Failure.invalid }
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        var volume = statfs()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
            fstatfs(fd, &volume) == 0, (volume.f_flags & UInt32(MNT_LOCAL)) != 0
        else { throw Failure.invalid }
        guard info.st_size > 0, info.st_size <= 1_048_576 else { throw Failure.size }
        guard let data = try? handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size
        else { throw Failure.unavailable }
        return data
    }

    // Run a private copy so replacing the selected file after verification cannot
    // change what the interpreter sees. Use the source folder for relative paths.
    fileprivate func prepare(in directory: URL) async throws -> Process {
        guard isValid, let command = Self.interpreter(for: path) else { throw Failure.invalid }
        let data = try Self.read(path)
        guard Self.hash(data) == digest else { throw Failure.changed }
        try Task.checkCancellation()
        let source = URL(fileURLWithPath: path)
        let file = directory.appendingPathComponent("selected").appendingPathExtension(source.pathExtension)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .withoutOverwriting)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst()) + [file.path]
        process.environment = [
            "HOME": fm.homeDirectoryForCurrentUser.path, "LANG": "en_US.UTF-8",
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": fm.temporaryDirectory.path,
        ]
        process.currentDirectoryURL = source.deletingLastPathComponent()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }
}

// The service calls these methods on the main queue. File I/O runs off that queue.
final class GeneralScriptRunner {
    private let timeout: Duration
    private var task: Task<Void, Never>?
    private var process: Process?
    var isRunning: Bool { task != nil || process?.isRunning == true }

    init(timeout: Duration = .seconds(30)) { self.timeout = timeout }

    func run(_ script: GeneralScript, completion: @escaping (Result<Void, Error>) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isRunning else { completion(.failure(GeneralScript.Failure.busy)); return }
        task = Task { @MainActor in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let result: Result<Void, Error>
            do {
                try Task.checkCancellation()
                let child = try await script.prepare(in: directory)
                try Task.checkCancellation()
                process = child
                try child.run()
                let deadline = ContinuousClock.now + timeout
                while child.isRunning {
                    guard ContinuousClock.now < deadline else { throw GeneralScript.Failure.timeout }
                    try await Task.sleep(for: .milliseconds(40))
                }
                try Task.checkCancellation()
                guard child.terminationStatus == 0 else { throw GeneralScript.Failure.failed }
                result = .success(())
            } catch {
                if !Task.isCancelled { stopProcess() }
                result = .failure(error as? GeneralScript.Failure ?? .launch)
            }
            try? FileManager.default.removeItem(at: directory)
            // Keep the busy guard until a terminating child has actually exited.
            if process?.isRunning != true { process = nil }
            task = nil
            completion(Task.isCancelled ? .failure(CancellationError()) : result)
        }
    }

    func cancel() {
        dispatchPrecondition(condition: .onQueue(.main))
        task?.cancel()
        stopProcess()
    }

    private func stopProcess() {
        guard let process, process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}
