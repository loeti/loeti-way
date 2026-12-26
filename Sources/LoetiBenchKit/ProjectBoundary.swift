import Foundation

/// The folder requests are limited to. Paths may come from an agent, so they are compared only
/// after resolving symlinks and `..`, and callers use the resolved path, never the given one.
public struct ProjectBoundary: Sendable {
    /// Absolute, without symlinks.
    public let root: String

    public init(root: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        guard let resolved = Self.realPath(root.path) else {
            throw BenchError("Projektordner '\(root.path)' gibt es nicht")
        }
        // Started in the wrong place, the limit would be no limit.
        let homePath = Self.realPath(home.path) ?? home.path
        if resolved == "/" || resolved == homePath || homePath.hasPrefix(resolved + "/") {
            throw BenchError("'\(resolved)' ist kein Projektordner. Starte lb im Ordner eines Projekts")
        }
        self.root = resolved
    }

    public var name: String { URL(fileURLWithPath: root).lastPathComponent }

    /// The real path of an existing file or folder inside the project.
    /// `path` is absolute or relative to the project folder.
    public func resolve(_ path: String) throws -> String {
        guard !path.isEmpty, !path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            throw BenchError("Ungültiger Pfad")
        }
        let absolute = path.hasPrefix("/") ? path : root + "/" + path
        // One message for both cases, so an agent can't probe what exists outside.
        guard let resolved = Self.realPath(absolute), resolved == root || resolved.hasPrefix(root + "/") else {
            throw BenchError("'\(path)' gibt es im Projekt '\(name)' nicht")
        }
        return resolved
    }

    /// Like `resolve`, but only for regular files.
    public func resolveFile(_ path: String) throws -> String {
        let resolved = try resolve(path)
        let type = try FileManager.default.attributesOfItem(atPath: resolved)[.type] as? FileAttributeType
        guard type == .typeRegular else { throw BenchError("'\(path)' ist keine Datei") }
        return resolved
    }

    static func realPath(_ path: String) -> String? {
        guard let pointer = realpath(path, nil) else { return nil }
        defer { free(pointer) }
        return String(cString: pointer)
    }
}
