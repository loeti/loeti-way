import Foundation

/// A file only the user may read: written with mode 0600 from the start and replaced
/// atomically, refused when others can read it.
public enum SecretFile {
    public static func write(_ data: Data, to file: URL) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = directory.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
        // open() with 0600, so the content is never readable by others, not even briefly.
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw LWError("\(temporary.path) lässt sich nicht anlegen") }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw LWError("\(temporary.path) lässt sich nicht schreiben")
        }
        guard rename(temporary.path, file.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw LWError("\(file.path) lässt sich nicht ersetzen")
        }
    }

    /// nil if the file doesn't exist.
    public static func mode(_ file: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) else { return nil }
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0o777
    }

    public static func read(_ file: URL, missing: @autoclosure () -> String) throws -> Data {
        guard let mode = mode(file) else { throw LWError(missing()) }
        guard mode & 0o077 == 0 else {
            throw LWError(
                "\(file.path) ist für andere lesbar (\(String(mode, radix: 8))). Beheben: chmod 600 \(file.path)")
        }
        do {
            return try Data(contentsOf: file)
        } catch {
            throw LWError("\(file.path) lässt sich nicht lesen")
        }
    }
}
