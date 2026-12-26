import Foundation

/// Runs two fixed Tuist commands in the project folder.
///
/// This is a way out of the container: Tuist compiles and runs the project's manifests on the
/// host, by default without a sandbox, and an agent can write them. So it is only offered by
/// `lb mcp --tuist`, which the user enables per project.
public struct Tuist: Sendable {
    public enum Action: String, CaseIterable, Sendable {
        case install, generate

        var arguments: [String] {
            switch self {
            case .install: ["install"]
            case .generate: ["generate", "--no-open"]
            }
        }
    }

    static let maxOutput = 8000

    private let launcher: Launcher
    private let executable: String

    public init(launcher: Launcher, executable: String = "tuist") {
        self.launcher = launcher
        self.executable = executable
    }

    /// Returns the end of Tuist's output; on failure it is part of the error.
    public func run(_ action: Action) throws -> String {
        let result = try launcher.capture(executable, action.arguments)
        let output = String(result.output.suffix(Self.maxOutput)).trimmingCharacters(in: .whitespacesAndNewlines)
        switch result.status {
        case 0:
            return output
        case 127:
            throw BenchError("'\(executable)' nicht gefunden. Setze LB_TUIST auf den vollen Pfad\n\(output)")
        case let status:
            throw BenchError("tuist \(action.rawValue) endete mit Status \(status)\n\(output)")
        }
    }
}
