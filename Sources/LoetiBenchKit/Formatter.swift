import Foundation

/// Formats Swift files of one project in place with Apple's `swift format`.
///
/// The caller names the files. lb never asks git for changed ones: git runs commands from the
/// repository's `.git/config`, which an agent can write.
public struct SwiftFormatter: Sendable {
    static let maxFiles = 500

    private let boundary: ProjectBoundary
    private let launcher: Launcher

    public init(boundary: ProjectBoundary, launcher: Launcher) {
        self.boundary = boundary
        self.launcher = launcher
    }

    /// Returns the number of files. All paths are checked before anything is formatted.
    @discardableResult
    public func format(_ paths: [String]) throws -> Int {
        guard !paths.isEmpty else { throw BenchError("Keine Dateien angegeben") }
        guard paths.count <= Self.maxFiles else { throw BenchError("Höchstens \(Self.maxFiles) Dateien auf einmal") }
        let files = try paths.map { path in
            let file = try boundary.resolveFile(path)
            guard file.hasSuffix(".swift") else { throw BenchError("'\(path)' ist keine Swift-Datei") }
            guard hasConfiguration(file) else {
                throw BenchError(
                    """
                    Für '\(path)' gibt es im Projekt keine .swift-format. Ohne sie gälte Apples Standard \
                    (2 Leerzeichen). Vorlage: swift format dump-configuration > .swift-format
                    """)
            }
            return file
        }
        let command = ["swift", "format", "--in-place", "--parallel"] + files
        switch try launcher.launch("/usr/bin/sandbox-exec", try Self.sandbox(root: boundary.root) + command) {
        case 0:
            return files.count
        case let status:
            throw BenchError(
                "swift format endete mit Status \(status). Meist hat eine Datei einen Syntaxfehler, der Build zeigt ihn"
            )
        }
    }

    /// Lets the formatter write only inside the project. The path check alone can't guarantee that:
    /// a folder could be swapped for a link to elsewhere before the formatter opens the file.
    static func sandbox(root: String) throws -> [String] {
        // Saving atomically goes through a system folder that depends on the volume.
        let replacement = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: URL(fileURLWithPath: root),
            create: true)
        defer { try? FileManager.default.removeItem(at: replacement) }
        guard let temporary = ProjectBoundary.realPath(replacement.deletingLastPathComponent().path),
            temporary.hasSuffix("/TemporaryItems")
        else {
            throw BenchError("Unerwarteter Ordner für temporäre Dateien, es wird nichts formatiert")
        }
        let profile = """
            (version 1)
            (allow default)
            (deny file-write*)
            (allow file-write* (subpath (param "ROOT")) (subpath (param "TEMPORARY")) (literal "/dev/null"))
            """
        return ["-D", "ROOT=\(root)", "-D", "TEMPORARY=\(temporary)", "-p", profile]
    }

    /// Whether swift-format finds a configuration between the file and the project folder.
    private func hasConfiguration(_ file: String) -> Bool {
        var folder = URL(fileURLWithPath: file).deletingLastPathComponent().path
        while folder == boundary.root || folder.hasPrefix(boundary.root + "/") {
            if FileManager.default.fileExists(atPath: folder + "/.swift-format") { return true }
            folder = URL(fileURLWithPath: folder).deletingLastPathComponent().path
        }
        return false
    }
}
