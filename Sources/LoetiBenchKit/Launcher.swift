import Foundation

public struct LaunchResult: Sendable {
    public var status: Int32
    public var output: String

    public init(status: Int32, output: String = "") {
        self.status = status
        self.output = output
    }
}

/// Starts one program and waits for it. Tests replace it with a fake.
public protocol Launcher: Sendable {
    /// Discards the output and returns the exit status.
    func launch(_ executable: String, _ arguments: [String]) throws -> Int32

    /// Returns stdout and stderr together.
    func capture(_ executable: String, _ arguments: [String]) throws -> LaunchResult
}

/// Starts programs through `/usr/bin/env` (looked up in `PATH`, 127 if missing), never through
/// a shell. The child never gets lb's stdin or stdout: they may belong to a protocol.
public struct ProcessLauncher: Launcher {
    public init() {}

    public func launch(_ executable: String, _ arguments: [String]) throws -> Int32 {
        try run(executable, arguments, output: FileHandle.nullDevice)
    }

    public func capture(_ executable: String, _ arguments: [String]) throws -> LaunchResult {
        // A file, not a pipe: a background process that keeps a pipe open would block lb.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lb-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else {
            throw BenchError("Temporäre Datei lässt sich nicht anlegen")
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let status = try run(executable, arguments, output: handle)
        return LaunchResult(status: status, output: String(decoding: try Data(contentsOf: file), as: UTF8.self))
    }

    private func run(_ executable: String, _ arguments: [String], output: FileHandle) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [executable] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
        } catch {
            throw BenchError("\(executable) lässt sich nicht starten: \(error.localizedDescription)")
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
