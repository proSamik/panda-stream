//
//  HTTPServer.swift
//  StudioDesk
//
//  Minimal HTTP/1.1 server on Network.framework for the agent (MCP) endpoint. One request per
//  connection, bodies by Content-Length, capped at 1 MB. Same design as the Subclip iPhone editor.
//

import Foundation
import Network

nonisolated struct HTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data
}

nonisolated struct HTTPResponse: Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body = Data()

    static func json(_ object: Any, status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json"], body: data)
    }
}

nonisolated final class HTTPServer: @unchecked Sendable {
    static let maxRequestBytes = 1 << 20

    private let port: UInt16
    private let handler: @Sendable (HTTPRequest) async -> HTTPResponse
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "studiodesk.agent-http")

    init(port: UInt16, handler: @escaping @Sendable (HTTPRequest) async -> HTTPResponse) {
        self.port = port
        self.handler = handler
    }

    /// Starts listening on every interface. `onState` reports readiness or the bind error.
    func start(onState: @escaping @Sendable (Result<Void, NWError>) -> Void) throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue)
            self.receive(connection, buffer: Data())
        }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: onState(.success(()))
            case let .failed(error): onState(.failure(error))
            default: break
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    /// Parses one request from `buffer`; nil while more bytes are needed.
    static func parse(_ buffer: Data) -> HTTPRequest? {
        guard let headEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: buffer[..<headEnd.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = min(Int(headers["content-length"] ?? "0") ?? 0, maxRequestBytes)
        let bodyStart = headEnd.upperBound
        guard buffer.count - bodyStart >= length else { return nil }
        let parts = (lines.first ?? "").split(separator: " ")
        let target = parts.count > 1 ? String(parts[1]) : "/"
        let path = URLComponents(string: "http://x" + target)?.path ?? "/"
        return HTTPRequest(method: parts.first.map(String.init) ?? "GET", path: path, headers: headers,
                           body: Data(buffer[bodyStart ..< bodyStart + length]))
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                let handler = handler
                Task {
                    let response = await handler(request)
                    connection.send(content: Self.serialize(response), completion: .contentProcessed { _ in connection.cancel() })
                }
            } else if isComplete || error != nil || buffer.count > Self.maxRequestBytes + 16 * 1024 {
                connection.cancel()
            } else {
                receive(connection, buffer: buffer)
            }
        }
    }

    static func serialize(_ response: HTTPResponse) -> Data {
        let reasons = [200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 405: "Method Not Allowed"]
        var head = "HTTP/1.1 \(response.status) \(reasons[response.status] ?? "OK")\r\nConnection: close\r\n"
        for (key, value) in response.headers { head += "\(key): \(value)\r\n" }
        head += "Content-Length: \(response.body.count)\r\n\r\n"
        var out = Data(head.utf8)
        out.append(response.body)
        return out
    }
}

/// The iPad's IPv4 addresses on Wi-Fi, so the agent on the Mac knows where to connect.
nonisolated func localIPv4Addresses() -> [String] {
    var result: [String] = []
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
    defer { freeifaddrs(ifaddr) }
    for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
        let flags = Int32(pointer.pointee.ifa_flags)
        guard let address = pointer.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
              flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
        else { continue }
        if String(cString: pointer.pointee.ifa_name).hasPrefix("en") { result.append(String(cString: host)) }
    }
    return result
}
