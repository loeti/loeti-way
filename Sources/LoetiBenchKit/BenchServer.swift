import Foundation
import MCP

/// The MCP server behind `lb mcp`: what an agent in a container may do on the host.
/// Refusals (`BenchError`) reach the agent as tool errors with their message.
public enum BenchServer {
    private struct OpenArguments: Decodable, Sendable {
        let path: String
        let line: Int?
    }

    private struct NotifyArguments: Decodable, Sendable {
        let text: String
    }

    private struct FormatArguments: Decodable, Sendable {
        let paths: [String]
    }

    /// `folders`: whether agents may open folders too, only if the user enabled it (see `Editor.open`).
    public static func make(
        version: String, editor: Editor, notifier: Notifier, formatter: SwiftFormatter, folders: Bool = false
    ) async -> Server {
        let server = Server(name: "loeti-bench", version: version)

        await server.addTool(
            Tool(
                name: "open_in_editor",
                description: """
                    Opens an existing \(folders ? "file or folder" : "file (not a folder)") of the current project in the \
                    user's editor (Zed) on their Mac. \
                    Use it when the user asks to see code, not on your own for every changed file.
                    """,
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "path": [
                            "type": "string",
                            "description": folders
                                ? "Absolute, or relative to the project folder; \".\" is the whole project"
                                : "Absolute, or relative to the project folder",
                        ],
                        "line": ["type": "integer", "minimum": 1, "description": "Line to jump to, only for files"],
                    ],
                    "required": ["path"],
                ],
                annotations: [.nonDestructive, .closedWorld]
            ),
            arguments: OpenArguments.self
        ) { arguments, _ in
            try editor.open(arguments.path, line: arguments.line, allowFolder: folders)
            return .text("Opened in the editor.")
        }

        await server.addTool(
            Tool(
                name: "notify",
                description: """
                    Shows a macOS notification to the user. Use it when long work is done or you are blocked on them. \
                    Never put secrets in the text.
                    """,
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "text": [
                            "type": "string",
                            "description": "One short sentence, cut after \(Notifier.maxLength) characters",
                        ]
                    ],
                    "required": ["text"],
                ],
                annotations: [.nonDestructive, .closedWorld]
            ),
            arguments: NotifyArguments.self
        ) { arguments, _ in
            try notifier.notify(arguments.text)
            return .text("Notification sent.")
        }

        await server.addTool(
            Tool(
                name: "format_swift",
                description: """
                    Formats Swift files of the current project in place with Apple's swift format, using the project's \
                    .swift-format. Pass the files you changed (e.g. from git diff --name-only), not the whole project.
                    """,
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "paths": [
                            "type": "array", "items": ["type": "string"], "minItems": 1,
                            "maxItems": .int(SwiftFormatter.maxFiles),
                            "description": "Existing .swift files, absolute or relative to the project folder",
                        ]
                    ],
                    "required": ["paths"],
                ],
                annotations: [.idempotent, .closedWorld]
            ),
            arguments: FormatArguments.self
        ) { arguments, _ in
            .text("Formatted \(try formatter.format(arguments.paths)) file(s).")
        }

        return server
    }

    /// A server of its own with only the Tuist tools, which the user enables per project next
    /// to the one above. See `Tuist` for the reason.
    public static func makeTuist(version: String, tuist: Tuist) async -> Server {
        let server = Server(name: "loeti-bench-tuist", version: version)
        let descriptions: [Tuist.Action: String] = [
            .install: "Runs `tuist install` in the project folder: fetches the external dependencies.",
            .generate: """
            Runs `tuist generate --no-open` in the project folder. Use it after changing Tuist manifests or adding, \
            moving or deleting source files.
            """,
        ]
        for action in Tuist.Action.allCases {
            await server.addTool(
                Tool(name: "tuist_\(action.rawValue)", description: descriptions[action], annotations: [.openWorld])
            ) { _, _ in
                let output = try tuist.run(action)
                return .text(output.isEmpty ? "Done." : output)
            }
        }
        return server
    }
}
