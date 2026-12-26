import Foundation
import MCP
import Synchronization
import Testing

@testable import LoetiBenchKit

final class FakeLauncher: Launcher {
    private let recorded = Mutex<[[String]]>([])
    private let status: Int32
    private let output: String

    init(status: Int32 = 0, output: String = "") {
        self.status = status
        self.output = output
    }

    var calls: [[String]] { recorded.withLock { $0 } }

    func launch(_ executable: String, _ arguments: [String]) throws -> Int32 {
        recorded.withLock { $0.append([executable] + arguments) }
        return status
    }

    func capture(_ executable: String, _ arguments: [String]) throws -> LaunchResult {
        LaunchResult(status: try launch(executable, arguments), output: output)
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

    @Test(
        "refuses paths that leave the project",
        arguments: [
            "../project-other/secret.txt", "/etc/hosts", "..", "file-link", "folder-link/secret.txt",
        ])
    func outside(path: String) throws {
        let tree = try Tree()
        try tree.link("file-link", to: "project-other/secret.txt")
        try tree.link("folder-link", to: "project-other")
        #expect(throws: BenchError.self) { try tree.boundary.resolve(path) }
    }

    @Test(
        "refuses missing, empty and control-character paths",
        arguments: ["missing.txt", "", "src/a.swift\n", "src/a.swift\0x"])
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
        #expect(
            launcher.calls == [["zed", tree.boundary.root + "/src/a.swift:12"], ["zed", tree.boundary.root + "/src"]])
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
        let error = #expect(throws: BenchError.self) {
            try Editor(boundary: tree.boundary, launcher: launcher).open("src/a.swift")
        }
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
    @Test(
        "offers exactly these tools, runs them, and reports refusals as tool errors",
        arguments: [Client.ProtocolMode.handshake, .automatic])
    func tools(mode: Client.ProtocolMode) async throws {
        let tree = try Tree()
        let launcher = FakeLauncher()
        let server = await BenchServer.make(
            version: "test",
            editor: Editor(boundary: tree.boundary, launcher: launcher),
            notifier: Notifier(projectName: "demo", launcher: launcher),
            formatter: SwiftFormatter(boundary: tree.boundary, launcher: launcher)
        )
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)
        let client = Client(name: "test", version: "1", configuration: Client.Configuration(protocolMode: mode))
        try await client.connect(transport: clientTransport)

        #expect(try await Set(client.listTools().tools.map(\.name)) == ["open_in_editor", "notify", "format_swift"])

        let opened = try await client.callTool(name: "open_in_editor", arguments: ["path": "src/a.swift", "line": 3])
        #expect(!opened.isError)
        #expect(launcher.calls == [["zed", tree.boundary.root + "/src/a.swift:3"]])

        let refused = try await client.callTool(
            name: "open_in_editor", arguments: ["path": "../project-other/secret.txt"])
        #expect(refused.isError)
        #expect(refused.content == [.text("'../project-other/secret.txt' gibt es im Projekt 'project' nicht")])
        #expect(launcher.calls.count == 1)

        let notified = try await client.callTool(name: "notify", arguments: ["text": "fertig"])
        #expect(!notified.isError)
        #expect(launcher.calls.last?.first == "osascript")

        await client.disconnect()
        await server.stop()
    }

    @Test("opens folders only when enabled, and only inside the project", arguments: [false, true])
    func folders(enabled: Bool) async throws {
        let tree = try Tree()
        let launcher = FakeLauncher()
        let server = await BenchServer.make(
            version: "test",
            editor: Editor(boundary: tree.boundary, launcher: launcher),
            notifier: Notifier(projectName: "demo", launcher: launcher),
            formatter: SwiftFormatter(boundary: tree.boundary, launcher: launcher),
            folders: enabled
        )
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)
        let client = Client(name: "test", version: "1")
        try await client.connect(transport: clientTransport)

        #expect(try await client.callTool(name: "open_in_editor", arguments: ["path": "."]).isError == !enabled)
        #expect(try await client.callTool(name: "open_in_editor", arguments: ["path": ".."]).isError)
        #expect(launcher.calls == (enabled ? [["zed", tree.boundary.root]] : []))

        await client.disconnect()
        await server.stop()
    }

    @Test("the Tuist server offers only Tuist, with fixed arguments")
    func tuist() async throws {
        let launcher = FakeLauncher(output: "Project generated.\n")
        let server = await BenchServer.makeTuist(version: "test", tuist: Tuist(launcher: launcher))
        let (clientTransport, serverTransport) = InMemoryTransport.makePair()
        try await server.start(transport: serverTransport)
        let client = Client(name: "test", version: "1")
        try await client.connect(transport: clientTransport)

        #expect(try await client.listTools().tools.map(\.name).sorted() == ["tuist_generate", "tuist_install"])
        let result = try await client.callTool(name: "tuist_generate", arguments: ["path": "/elsewhere"])
        #expect(result.content == [.text("Project generated.")])
        #expect(launcher.calls == [["tuist", "generate", "--no-open"]])

        await client.disconnect()
        await server.stop()
    }
}

@Suite("Bench formatter and Tuist")
struct BenchFormatTests {
    @Test("formats the resolved files")
    func format() throws {
        let tree = try Tree()
        try Data("{}".utf8).write(to: tree.project.appendingPathComponent(".swift-format"))
        let launcher = FakeLauncher()
        #expect(try SwiftFormatter(boundary: tree.boundary, launcher: launcher).format(["src/a.swift"]) == 1)
        let call = try #require(launcher.calls.first)
        #expect(call.first == "/usr/bin/sandbox-exec")
        #expect(call.contains("ROOT=" + tree.boundary.root))
        #expect(
            call.suffix(5) == ["swift", "format", "--in-place", "--parallel", tree.boundary.root + "/src/a.swift"])
    }

    @Test(
        "formats nothing if one path is refused",
        arguments: ["src", "notes.txt", "outside.swift", "missing.swift", "-r"])
    func refused(path: String) throws {
        let tree = try Tree()
        for name in [".swift-format", "notes.txt"] {
            try Data("{}".utf8).write(to: tree.project.appendingPathComponent(name))
        }
        try tree.link("outside.swift", to: "project-other/secret.txt")
        let launcher = FakeLauncher()
        let formatter = SwiftFormatter(boundary: tree.boundary, launcher: launcher)
        #expect(throws: BenchError.self) { try formatter.format(["src/a.swift", path]) }
        #expect(throws: BenchError.self) { try formatter.format([]) }
        #expect(launcher.calls.isEmpty)
    }

    @Test("the real swift format works inside the sandbox")
    func realFormat() throws {
        let tree = try Tree()
        let file = tree.project.appendingPathComponent("src/a.swift")
        try Data(#"{"version": 1, "indentation": {"spaces": 4}}"#.utf8)
            .write(to: tree.project.appendingPathComponent(".swift-format"))
        try Data("func a() {\n  b( )\n}\n".utf8).write(to: file)
        try SwiftFormatter(boundary: tree.boundary, launcher: ProcessLauncher()).format(["src/a.swift"])
        #expect(try String(contentsOf: file, encoding: .utf8) == "func a() {\n    b()\n}\n")
    }

    @Test("the sandbox refuses writes outside the project, also through a link")
    func sandbox() throws {
        let tree = try Tree()
        try tree.link("link", to: "project-other")
        let sandbox = try SwiftFormatter.sandbox(root: tree.boundary.root)
        func touch(_ path: String) throws -> Int32 {
            try ProcessLauncher().launch("/usr/bin/sandbox-exec", sandbox + ["/usr/bin/touch", path])
        }
        #expect(try touch(tree.boundary.root + "/new") == 0)
        #expect(try touch(tree.boundary.root + "/link/new") != 0)
        #expect(try touch(tree.base.path + "/project-other/new") != 0)
    }

    @Test("needs a .swift-format inside the project")
    func configuration() throws {
        let tree = try Tree()
        try Data("{}".utf8).write(to: tree.base.appendingPathComponent(".swift-format"))
        let launcher = FakeLauncher()
        #expect(throws: BenchError.self) {
            try SwiftFormatter(boundary: tree.boundary, launcher: launcher).format(["src/a.swift"])
        }
        #expect(launcher.calls.isEmpty)
    }

    @Test("a failed Tuist run reports the end of its output")
    func tuistFailure() throws {
        let launcher = FakeLauncher(status: 1, output: String(repeating: "x", count: 20_000) + "manifest error")
        let error = #expect(throws: BenchError.self) { try Tuist(launcher: launcher).run(.generate) }
        #expect(error?.message.hasSuffix("manifest error") == true)
        #expect((error?.message.count ?? 0) < Tuist.maxOutput + 100)
    }

    @Test("the real launcher captures stdout, stderr and the status")
    func capture() throws {
        let missing = try ProcessLauncher().capture("lb-no-such-program", [])
        #expect(missing.status == 127)
        #expect(missing.output.contains("lb-no-such-program"))
        #expect(try ProcessLauncher().capture("echo", ["a; b"]).output == "a; b\n")
    }
}
