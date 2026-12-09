//
//  MCPRouter.swift
//  StudioDesk
//
//  The MCP protocol part of the agent endpoint, without any app state: Streamable HTTP with JSON
//  responses (no server-sent stream), JSON-RPC 2.0 by hand, bearer token. Built the same way as
//  the Subclip iPhone editor's server, with no MCP SDK.
//

import Foundation

nonisolated struct MCPTool: Sendable {
    let name: String
    let description: String
    /// JSON Schema of the arguments, as JSON text.
    let schema: String
}

nonisolated struct MCPToolResult: Sendable {
    enum Item: Sendable { case text(String), image(Data, mime: String) }
    var items: [Item]
    var isError = false

    static func text(_ text: String) -> MCPToolResult { MCPToolResult(items: [.text(text)]) }
    static func failure(_ text: String) -> MCPToolResult { MCPToolResult(items: [.text(text)], isError: true) }
    static func json(_ object: Any) -> MCPToolResult {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return .text(String(decoding: data, as: UTF8.self))
    }
}

nonisolated struct MCPRouter: Sendable {
    static let path = "/mcp"

    let name: String
    let title: String
    let version: String
    let instructions: String
    let tools: [MCPTool]
    let token: String
    /// Runs a tool: name, arguments as JSON.
    let call: @Sendable (_ name: String, _ arguments: Data) async -> MCPToolResult
    /// Reports the client's name on `initialize` (e.g. "claude-code").
    var onConnect: @Sendable (String?) async -> Void = { _ in }

    func handle(_ request: HTTPRequest) async -> HTTPResponse {
        guard request.path == Self.path else { return .json(["error": "Not found"], status: 404) }
        // Browsers always send Origin; agents don't. Refusing it blocks web pages (DNS rebinding).
        guard request.headers["origin"] == nil else { return .json(["error": "Browser requests are not allowed"], status: 403) }
        guard Self.isAuthorized(request.headers["authorization"], token: token) else {
            return .json(["error": "Missing or wrong token"], status: 401)
        }
        switch request.method {
        case "POST": break
        case "DELETE": return HTTPResponse(status: 200)
        default: return HTTPResponse(status: 405, headers: ["Allow": "POST, DELETE"])
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: request.body) else {
            return .json(Self.error(nil, -32700, "Parse error"))
        }
        if let batch = parsed as? [[String: Any]] {
            var replies: [[String: Any]] = []
            for message in batch { if let reply = await rpc(message) { replies.append(reply) } }
            return replies.isEmpty ? HTTPResponse(status: 202) : .json(replies)
        }
        guard let message = parsed as? [String: Any] else { return .json(Self.error(nil, -32600, "Invalid request")) }
        guard let reply = await rpc(message) else { return HTTPResponse(status: 202) }
        return .json(reply)
    }

    static func isAuthorized(_ header: String?, token: String) -> Bool {
        guard !token.isEmpty, let header, header.hasPrefix("Bearer ") else { return false }
        let given = Array(header.dropFirst(7).utf8), expected = Array(token.utf8)
        guard given.count == expected.count else { return false }
        return zip(given, expected).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0   // constant time
    }

    static func error(_ id: Any?, _ code: Int, _ message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]
    }

    /// One JSON-RPC message; nil for notifications and responses.
    private func rpc(_ message: [String: Any]) async -> [String: Any]? {
        guard let method = message["method"] as? String, let id = message["id"] else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        func ok(_ result: Any) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": result] }
        switch method {
        case "initialize":
            let client = params["clientInfo"] as? [String: Any]
            await onConnect(client?["title"] as? String ?? client?["name"] as? String)
            return ok(["protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                       "capabilities": ["tools": ["listChanged": false]],
                       "serverInfo": ["name": name, "title": title, "version": version],
                       "instructions": instructions])
        case "ping":
            return ok([String: Any]())
        case "tools/list":
            return ok(["tools": tools.map { tool -> [String: Any] in
                let schema = (try? JSONSerialization.jsonObject(with: Data(tool.schema.utf8))) ?? ["type": "object"]
                return ["name": tool.name, "description": tool.description, "inputSchema": schema]
            }])
        case "tools/call":
            guard let name = params["name"] as? String else { return Self.error(id, -32602, "Missing tool name") }
            guard tools.contains(where: { $0.name == name }) else { return Self.error(id, -32602, "Unknown tool: \(name)") }
            let arguments = (try? JSONSerialization.data(withJSONObject: params["arguments"] as? [String: Any] ?? [:])) ?? Data("{}".utf8)
            let result = await call(name, arguments)
            return ok(["isError": result.isError, "content": result.items.map { item -> [String: Any] in
                switch item {
                case let .text(text): ["type": "text", "text": text]
                case let .image(data, mime): ["type": "image", "data": data.base64EncodedString(), "mimeType": mime]
                }
            }])
        default:
            return Self.error(id, -32601, "Method not found: \(method)")
        }
    }
}
