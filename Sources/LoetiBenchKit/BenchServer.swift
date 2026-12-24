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

    public static func make(version: String, editor: Editor, notifier: Notifier) async -> Server {
        let server = Server(name: "loeti-bench", version: version)

        await server.addTool(
            Tool(
                name: "open_in_editor",
                description: """
                Opens an existing file (not a folder) of the current project in the user's editor (Zed) on their Mac. \
                Use it when the user asks to see code, not on your own for every changed file.
                """,
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Absolute, or relative to the project folder"],
                        "line": ["type": "integer", "minimum": 1, "description": "Line to jump to"],
                    ],
                    "required": ["path"],
                ],
                annotations: [.nonDestructive, .closedWorld]
            ),
            arguments: OpenArguments.self
        ) { arguments, _ in
            try editor.open(arguments.path, line: arguments.line)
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
                        "text": ["type": "string", "description": "One short sentence, cut after \(Notifier.maxLength) characters"],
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

        return server
    }
}
