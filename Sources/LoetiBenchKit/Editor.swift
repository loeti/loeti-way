import Foundation

/// Opens files and folders of one project in Zed.
public struct Editor: Sendable {
    private let boundary: ProjectBoundary
    private let launcher: Launcher
    private let executable: String

    public init(boundary: ProjectBoundary, launcher: Launcher, executable: String = "zed") {
        self.boundary = boundary
        self.launcher = launcher
        self.executable = executable
    }

    /// Folders only with `allowFolder`, for the user's own `lb open` and `lb mcp --folders`: Zed
    /// reads settings and tasks from a folder's `.zed`, which an agent can write. Only Zed's
    /// Restricted Mode protects from that.
    public func open(_ path: String, line: Int? = nil, allowFolder: Bool = false) throws {
        var target = try boundary.resolve(path)
        let type = try FileManager.default.attributesOfItem(atPath: target)[.type] as? FileAttributeType
        guard type == .typeRegular || (type == .typeDirectory && allowFolder) else {
            throw BenchError(
                "'\(path)' ist keine Datei. Ordner öffnet der Benutzer selbst mit 'lb open', für Agents nur mit 'lb mcp --folders'"
            )
        }
        if let line {
            guard type == .typeRegular else { throw BenchError("Eine Zeile geht nur bei Dateien") }
            guard line > 0 else { throw BenchError("Die Zeile muss grösser als 0 sein") }
            target = try Self.position(target, line: line)
        }
        switch try launcher.launch(executable, [target]) {
        case 0:
            return
        case 127:
            throw BenchError("'\(executable)' nicht gefunden. Installiere in Zed den Befehl 'zed' oder setze LB_ZED")
        case let status:
            throw BenchError("'\(executable)' endete mit Status \(status)")
        }
    }

    /// `path:line`, only if Zed can't read it as another path than the checked one: a file may
    /// really be called `a:12`, and `a:3` with a line looks like line 3 of `a`.
    private static func position(_ path: String, line: Int) throws -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        let target = "\(path):\(line)"
        var info = stat()
        // lstat, so that a dangling link counts as existing too.
        guard !name.contains(":"), !name.hasSuffix(")"), lstat(target, &info) != 0 else {
            throw BenchError("'\(name)' lässt sich nicht eindeutig mit einer Zeile öffnen. Öffne die Datei ohne Zeile")
        }
        return target
    }
}
