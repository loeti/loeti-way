import Foundation
import MCP
import Synchronization
import Testing
@testable import LoetiBenchKit

final class FakeLauncher: Launcher {
    private let recorded = Mutex<[[String]]>([])
    private let status: Int32

    init(status: Int32 = 0) {
        self.status = status
    }

    var calls: [[String]] { recorded.withLock { $0 } }

    func launch(_ executable: String, _ arguments: [String]) throws -> Int32 {
        recorded.withLock { $0.append([executable] + arguments) }
        return status
    }
}

/// base/project (the boundary) next to base/project-other, which must stay out of reach.
struct Tree {
    let base: URL
    let boundary: ProjectBoundary
    var project: URL { base.appendingPathComponent("project") }

    init() throws {
        let files = FileManager.default
        base = files.temporaryDirectory.appendingPathComponent("lb-tests-\(UUID().uuidString)")
        for file in ["project/src/a.swift", "project-other/secret.txt"] {
            let url = base.appendingPathComponent(file)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        boundary = try ProjectBoundary(root: base.appendingPathComponent("project"))
    }

    func link(_ name: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(
            atPath: project.appendingPathComponent(name).path,
            withDestinationPath: base.appendingPathComponent(target).path
        )
    }
}

@Suite("Bench project boundary")
struct ProjectBoundaryTests {
    @Test("accepts relative and absolute paths, the project itself and links that stay inside")
    func inside() throws {
        let tree = try Tree()
        let expected = tree.boundary.root + "/src/a.swift"
        try tree.link("inside", to: "project/src/a.swift")
        #expect(try tree.boundary.resolve("src/a.swift") == expected)
        #expect(try tree.boundary.resolve("src/../src/a.swift") == expected)
        #expect(try tree.boundary.resolve(tree.project.appendingPathComponent("src/a.swift").path) == expected)
        #expect(try tree.boundary.resolve("inside") == expected)
        #expect(try tree.boundary.resolve(".") == tree.boundary.root)
    }

    @Test("refuses paths that leave the project", arguments: [
        "../project-other/secret.txt", "/etc/hosts", "..", "file-link", "folder-link/secret.txt",
    ])
    func outside(path: String) throws {
        let tree = try Tree()
        try tree.link("file-link", to: "project-other/secret.txt")
        try tree.link("folder-link", to: "project-other")
        #expect(throws: BenchError.self) { try tree.boundary.resolve(path) }
    }

    @Test("refuses missing, empty and control-character paths", arguments: ["missing.txt", "", "src/a.swift\n", "src/a.swift\0x"])
    func invalid(path: String) throws {
        let tree = try Tree()
        #expect(throws: BenchError.self) { try tree.boundary.resolve(path) }
    }

    @Test("refuses /, the home folder and its parents as project")
    func broadRoot() throws {
        let tree = try Tree()
        #expect(throws: BenchError.self) { try ProjectBoundary(root: URL(fileURLWithPath: "/")) }
        #expect(throws: BenchError.self) { try ProjectBoundary(root: tree.project, home: tree.project) }
        #expect(throws: BenchError.self) { try ProjectBoundary(root: tree.base, home: tree.project) }
    }
}

@Suite("Bench editor and notifier")
struct BenchActionTests {
    @Test("opens the resolved path, with the line if given")
    func open() throws {
        let tree = try Tree()
        let launcher = FakeLauncher()
        let editor = Editor(boundary: tree.boundary, launcher: launcher)
        try editor.open("src/a.swift", line: 12)
        try editor.open("src", allowFolder: true)
        #expect(launcher.calls == [["zed", tree.boundary.root + "/src/a.swift:12"], ["zed", tree.boundary.root + "/src"]])
    }

    @Test("starts nothing for a refused path or line")
    func refused() throws {
        let tree = try Tree()
        let launcher = FakeLauncher()
        let editor = Editor(boundary: tree.boundary, launcher: launcher)
        #expect(throws: BenchError.self) { try editor.open("/etc/hosts") }
        #expect(throws: BenchError.self) { try editor.open("src/a.swift", line: 0) }
        #expect(launcher.calls.isEmpty)
    }

    @Test("refuses folders unless allowed, and never with a line")
    func folders() throws {
        let tree = try Tree()
        let launcher = FakeLauncher()
        let editor = Editor(boundary: tree.boundary, launcher: launcher)
        #expect(throws: BenchError.self) { try editor.open(".") }
        #expect(throws: BenchError.self) { try editor.open("src", line: 1, allowFolder: true) }
        #expect(launcher.calls.isEmpty)
    }

    @Test("refuses a line if path:line could mean another file")
    func ambiguousPosition() throws {
        let tree = try Tree()
        let launcher = FakeLauncher()
        let editor = Editor(boundary: tree.boundary, launcher: launcher)
        try tree.link("src/a.swift:12", to: "project-other/secret.txt")
        try tree.link("src/a.swift:13", to: "missing")
        try Data("x".utf8).write(to: tree.project.appendingPathComponent("src/b:3"))
        #expect(throws: BenchError.self) { try editor.open("src/a.swift", line: 12) }
        #expect(throws: BenchError.self) { try editor.open("src/a.swift", line: 13) }
        #expect(throws: BenchError.self) { try editor.open("src/b:3", line: 1) }
        #expect(launcher.calls.isEmpty)
        try editor.open("src/b:3")
        #expect(launcher.calls.count == 1)
    }

    @Test("reports a missing editor")
    func missingEditor() throws {
        let tree = try Tree()
        let launcher = FakeLauncher(status: 127)
        let error = #expect(throws: BenchError.self) { try Editor(boundary: tree.boundary, launcher: launcher).open("src/a.swift") }
        #expect(error?.message.contains("LB_ZED") == true)
    }

    @Test("passes the text as an argument, on one line and shortened")
    func notify() throws {
        let launcher = FakeLauncher()
        let notifier = Notifier(projectName: "demo", launcher: launcher)
        try notifier.notify("fertig\n\"  & quit")
        #expect(launcher.calls.first?.suffix(3) == ["--", "fertig \" & quit", "loeti-bench: demo"])
        try notifier.notify(String(repeating: "a", count: 500))
        #expect(launcher.calls.last?.dropLast().last?.count == Notifier.maxLength)
        #expect(throws: BenchError.self) { try notifier.notify(" \n ") }
    }
}

@Suite("Bench MCP server")
struct BenchServerTests {
    @Test("offers exactly two tools, runs them, and reports refusals as tool errors", arguments: [Client.ProtocolMode.handshake, .automatic])
    func tools(mode: Client.ProtocolMode) async throws {
        let tree = try Tree()
        let launcher = FakeLauncher()
        let server = await BenchServer.make(
            version: "test",
            editor: Editor(boundary: tree.boundary, launcher: launcher),
            notifier: Notifier(projectName: "demo", launcher: launcher)
        )
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)
        let client = Client(name: "test", version: "1", configuration: Client.Configuration(protocolMode: mode))
        try await client.connect(transport: clientTransport)

        #expect(try await Set(client.listTools().tools.map(\.name)) == ["open_in_editor", "notify"])

        let opened = try await client.callTool(name: "open_in_editor", arguments: ["path": "src/a.swift", "line": 3])
        #expect(!opened.isError)
        #expect(launcher.calls == [["zed", tree.boundary.root + "/src/a.swift:3"]])

        let refused = try await client.callTool(name: "open_in_editor", arguments: ["path": "../project-other/secret.txt"])
        #expect(refused.isError)
        #expect(refused.content == [.text("'../project-other/secret.txt' gibt es im Projekt 'project' nicht")])
        #expect(launcher.calls.count == 1)

        let notified = try await client.callTool(name: "notify", arguments: ["text": "fertig"])
        #expect(!notified.isError)
        #expect(launcher.calls.last?.first == "osascript")

        await client.disconnect()
        await server.stop()
    }
}
