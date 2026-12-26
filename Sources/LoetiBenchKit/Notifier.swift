import Foundation

/// Shows macOS notifications. The title always names the project and is not up to the caller,
/// so an agent's message can't pass for one of another app.
public struct Notifier: Sendable {
    static let maxLength = 200

    private let projectName: String
    private let launcher: Launcher

    public init(projectName: String, launcher: Launcher) {
        self.projectName = projectName
        self.launcher = launcher
    }

    public func notify(_ text: String) throws {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { throw BenchError("Die Mitteilung ist leer") }
        // The text is an argument of the script, never part of its source.
        let status = try launcher.launch(
            "osascript",
            [
                "-e", "on run argv",
                "-e", "display notification (item 1 of argv) with title (item 2 of argv)",
                "-e", "end run",
                "--", String(line.prefix(Self.maxLength)), "loeti-bench: \(projectName)",
            ])
        guard status == 0 else { throw BenchError("Mitteilung fehlgeschlagen (osascript endete mit Status \(status))") }
    }
}
