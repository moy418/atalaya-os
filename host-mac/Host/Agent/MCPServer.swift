import Foundation
import Security
import AtalayaKit

/// Model Context Protocol over Streamable HTTP (JSON responses, no server-initiated stream).
/// Endpoint: http://127.0.0.1:47701/mcp, bearer token required.
final class MCPServer {
    /// 47701, or the next free one (47720–47729) when another program (e.g. a second Atalaya host) already uses it.
    static let port: UInt16 = PortPicker.firstFree([47701] + Array(47720...47729), loopbackOnly: true) ?? 47701
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]

    let token: String
    let tools: AgentTools
    private var http: LocalHTTPServer?
    private var sessions: [String: String] = [:]   // session id -> agent display name
    private let lock = NSLock()

    var url: String { "http://127.0.0.1:\(Self.port)/mcp" }

    var claudeCodeCommand: String {
        "claude mcp add --scope user --transport http atalaya \(url) --header \"Authorization: Bearer \(token)\""
    }

    init(controller: HostController) {
        if let data = Keychain.read(account: "mcp-token"), let saved = String(data: data, encoding: .utf8) {
            token = saved
        } else {
            var bytes = [UInt8](repeating: 0, count: 24)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            let fresh = bytes.map { String(format: "%02x", $0) }.joined()
            Keychain.write(account: "mcp-token", data: Data(fresh.utf8))
            token = fresh
        }
        tools = AgentTools(controller: controller)
    }

    func start() {
        let server = LocalHTTPServer(port: Self.port) { [weak self] request, reply in
            guard let self else { reply(.text("Gone", status: 500)); return }
            self.handle(request, reply)
        }
        do {
            try server.start()
            http = server
        } catch {
            hostLog("[MCP] could not start on \(Self.port): \(error)")
        }
    }

    // MARK: Request handling

    private func handle(_ request: HTTPRequest, _ reply: @escaping (HTTPResponse) -> Void) {
        let path = request.path.split(separator: "?").first.map(String.init) ?? request.path
        guard path == "/mcp" else { reply(.text("Not found", status: 404)); return }

        // DNS-rebinding guard: browsers send Origin; local CLI agents don't.
        if let origin = request.headers["origin"],
           !(origin.hasPrefix("http://localhost") || origin.hasPrefix("http://127.0.0.1")) {
            reply(.text("Forbidden origin", status: 403))
            return
        }
        guard request.headers["authorization"] == "Bearer \(token)" else {
            reply(.text("Missing or wrong bearer token", status: 401))
            return
        }

        switch request.method {
        case "POST":
            handlePost(request, reply)
        case "DELETE":
            if let sid = request.headers["mcp-session-id"] {
                _ = lock.withLock { sessions.removeValue(forKey: sid) }
            }
            reply(HTTPResponse(status: 200))
        default:
            reply(HTTPResponse(status: 405, headers: ["Allow": "POST, DELETE"]))
        }
    }

    private func handlePost(_ request: HTTPRequest, _ reply: @escaping (HTTPResponse) -> Void) {
        guard let message = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
            reply(.json(Self.error(id: NSNull(), code: -32700, message: "Parse error"), status: 400))
            return
        }
        guard let method = message["method"] as? String else {
            reply(HTTPResponse(status: 202))   // a response to something we never asked; ignore
            return
        }
        guard let id = message["id"] else {
            reply(HTTPResponse(status: 202))   // notification, e.g. notifications/initialized
            return
        }
        let params = message["params"] as? [String: Any] ?? [:]
        let sessionID = request.headers["mcp-session-id"]

        if method != "initialize", let sid = sessionID, lock.withLock({ sessions[sid] == nil }) {
            reply(.json(Self.error(id: id, code: -32001, message: "Unknown session; initialize again"), status: 404))
            return
        }
        let agent = sessionID.flatMap { sid in lock.withLock { sessions[sid] } } ?? "Agent"

        switch method {
        case "initialize":
            let sid = UUID().uuidString
            let clientName = (params["clientInfo"] as? [String: Any])?["name"] as? String ?? "Agent"
            lock.withLock { sessions[sid] = Self.prettyName(clientName) }
            let requested = params["protocolVersion"] as? String ?? ""
            let version = Self.supportedVersions.contains(requested) ? requested : Self.supportedVersions[0]
            let result: [String: Any] = [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "atalaya", "version": "0.1.0"],
                "instructions": AgentTools.instructions
            ]
            reply(.json(Self.result(id: id, result), headers: ["Mcp-Session-Id": sid]))

        case "ping":
            reply(.json(Self.result(id: id, [String: Any]())))

        case "tools/list":
            reply(.json(Self.result(id: id, ["tools": AgentTools.definitions])))

        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            Task {
                let r = await self.tools.call(name: name, arguments: arguments, agent: agent)
                reply(.json(Self.result(id: id, ["content": r.content, "isError": r.isError])))
            }

        default:
            reply(.json(Self.error(id: id, code: -32601, message: "Method not found: \(method)")))
        }
    }

    // MARK: JSON-RPC helpers

    static func result(id: Any, _ result: Any) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    static func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    /// "claude-code" -> "Claude Code"
    static func prettyName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized
    }
}
