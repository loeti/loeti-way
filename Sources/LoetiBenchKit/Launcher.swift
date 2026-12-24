import Foundation

/// Starts one program and returns its exit status. Tests replace it with a fake.
public protocol Launcher: Sendable {
    func launch(_ executable: String, _ arguments: [String]) throws -> Int32
}

/// Starts programs through `/usr/bin/env` (looked up in `PATH`, 127 if missing), never through
/// a shell. The child's input and output are discarded: stdout may belong to a protocol.
public struct ProcessLauncher: Launcher {
    public init() {}

    public func launch(_ executable: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [executable] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw BenchError("\(executable) lässt sich nicht starten: \(error.localizedDescription)")
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
