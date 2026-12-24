import ArgumentParser
import Foundation
import LoetiBenchKit
import MCP

@main
struct LB: AsyncParsableCommand {
    static let version = "0.1.0"

    static let configuration = CommandConfiguration(
        commandName: "lb",
        abstract: "Dateien des aktuellen Projekts in Zed öffnen und Mitteilungen anzeigen.",
        version: version,
        subcommands: [OpenCommand.self, NotifyCommand.self, MCPCommand.self]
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

struct MCPCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp",
        abstract: "MCP-Server über stdin/stdout, für Agents im Container.",
        discussion: "Bietet open_in_editor und notify an, beschränkt auf den Ordner, in dem er gestartet wurde."
    )

    func run() async throws {
        let boundary = try LB.boundary()
        let server = await BenchServer.make(
            version: LB.version,
            editor: LB.editor(boundary),
            notifier: LB.notifier(boundary)
        )
        try await server.start(transport: StdioTransport())
        try await server.waitUntilFinished()
    }
}
