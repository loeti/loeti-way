import ArgumentParser
import Foundation
import LoetiBenchKit
import MCP

@main
struct LB: AsyncParsableCommand {
    static let version = "0.1.0"

    static let configuration = CommandConfiguration(
        commandName: "lb",
        abstract: "Dateien des aktuellen Projekts in Zed öffnen, Swift-Code formatieren und Mitteilungen anzeigen.",
        version: version,
        subcommands: [OpenCommand.self, NotifyCommand.self, FormatCommand.self, MCPCommand.self]
    )

    /// The project is the folder lb was started in.
    static func boundary() throws -> ProjectBoundary {
        try ProjectBoundary(root: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    }

    static func editor(_ boundary: ProjectBoundary) -> Editor {
        let executable = ProcessInfo.processInfo.environment["LB_ZED"] ?? "zed"
        return Editor(boundary: boundary, launcher: ProcessLauncher(), executable: executable)
    }

    static func notifier(_ boundary: ProjectBoundary) -> Notifier {
        Notifier(projectName: boundary.name, launcher: ProcessLauncher())
    }

    static func formatter(_ boundary: ProjectBoundary) -> SwiftFormatter {
        SwiftFormatter(boundary: boundary, launcher: ProcessLauncher())
    }
}

struct OpenCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "open",
        abstract: "Datei oder Ordner des Projekts in Zed öffnen."
    )

    @Argument(help: "Pfad, absolut oder relativ zum aktuellen Ordner.")
    var path: String = "."

    @Option(help: "Zeile, an der die Datei geöffnet wird.")
    var line: Int?

    func run() throws {
        try LB.editor(LB.boundary()).open(path, line: line, allowFolder: true)
    }
}

struct NotifyCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "notify",
        abstract: "macOS-Mitteilung anzeigen."
    )

    @Argument(help: "Text der Mitteilung.")
    var text: String

    func run() throws {
        try LB.notifier(LB.boundary()).notify(text)
    }
}

struct FormatCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "format",
        abstract: "Swift-Dateien des Projekts mit swift format formatieren."
    )

    @Argument(help: "Swift-Dateien, absolut oder relativ zum aktuellen Ordner.")
    var paths: [String]

    func run() throws {
        print("\(try LB.formatter(LB.boundary()).format(paths)) Datei(en) formatiert.")
    }
}

struct MCPCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp",
        abstract: "MCP-Server über stdin/stdout, für Agents im Container.",
        discussion: """
            Bietet open_in_editor (nur Dateien, mit --folders auch Ordner), notify und format_swift an, \
            beschränkt auf den Ordner, in dem er gestartet wurde. Mit --tuist stattdessen nur tuist_install \
            und tuist_generate.
            """
    )

    @Flag(
        help: "Nur tuist install und generate anbieten. Damit kann ein Agent über Manifeste Code auf dem Mac ausführen."
    )
    var tuist = false

    @Flag(help: "Agents dürfen auch Ordner öffnen. Zed darf dafür nicht allen Projekten automatisch vertrauen.")
    var folders = false

    func validate() throws {
        if tuist && folders { throw ValidationError("--folders und --tuist gehören zu verschiedenen Servern") }
    }

    func run() async throws {
        let boundary = try LB.boundary()
        let server =
            if tuist {
                await BenchServer.makeTuist(
                    version: LB.version,
                    tuist: Tuist(
                        launcher: ProcessLauncher(),
                        executable: ProcessInfo.processInfo.environment["LB_TUIST"] ?? "tuist")
                )
            } else {
                await BenchServer.make(
                    version: LB.version,
                    editor: LB.editor(boundary),
                    notifier: LB.notifier(boundary),
                    formatter: LB.formatter(boundary),
                    folders: folders
                )
            }
        try await server.start(transport: StdioTransport())
        try await server.waitUntilFinished()
    }
}
