import Foundation
import Network
import Security

struct AIProxyEndpoint {
    var channel: AIChannel
    var credential: String?
    var display: String { channel.name + " / " + (channel.selectedOption?.label ?? channel.model) }

    func upstream(body: [String: Any], listeningPort: UInt16) throws -> URLRequest {
        let base = try channel.baseURL()
        if ["127.0.0.1", "localhost", "::1", "[::1]"].contains(base.host?.lowercased() ?? ""), base.port == Int(listeningPort) {
            throw AIError("渠道地址指向本代理，请修改配置。")
        }
        var request = try channel.request(text: "", key: credential)
        var payload = body
        payload["model"] = channel.model
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }
}

struct AIProxyRequest {
    let body: [String: Any]
    let allowsFailover: Bool
    static func decode(_ bytes: Data, headers: [String: String], requestLine: String,
                       token: String, channel: AIChannel) throws -> AIProxyRequest {
        let authorization = headers["authorization"]
        guard authorization == "Bearer " + token || headers["x-api-key"] == token else { throw HTTPFailure(401, "Invalid local credential") }
        guard requestLine == "POST /v1/" + channel.wire.route + " HTTP/1.1" ||
                requestLine == "POST /v1/" + channel.wire.route + " HTTP/1.0" else { throw HTTPFailure(404, "Unsupported endpoint") }
        guard let body = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
              let model = body["model"] as? String, [channel.model, channel.selectedOption?.label].contains(model) else {
            throw HTTPFailure(400, "Select the configured local model")
        }
        // Requests involving tools or existing state never transfer to another provider.
        let reusableFields: Set<String> = ["model", "messages", "input", "instructions", "system", "stream", "max_tokens",
            "max_output_tokens", "max_completion_tokens", "temperature", "top_p", "stop", "stop_sequences", "store"]
        let approvedShape = reusableFields.isSuperset(of: body.keys) && body["store"] as? Bool != true
        let stateful = ["tools", "functions", "tool_choice", "function_call", "previous_response_id",
                        "conversation", "background", "computer", "container", "mcp_servers"]
        func hasToolTurn(_ value: Any, depth: Int = 0) -> Bool {
            guard depth < 32 else { return true }
            if let dict = value as? [String: Any] {
                let kind = dict["type"] as? String ?? ""
                if dict["role"] as? String == "tool" || dict["tool_calls"] != nil || dict["tool_call_id"] != nil ||
                    kind.hasPrefix("tool_") || kind.hasPrefix("function_call") || kind.hasPrefix("computer_") { return true }
                return dict.values.contains { hasToolTurn($0, depth: depth + 1) }
            }
            return (value as? [Any])?.contains { hasToolTurn($0, depth: depth + 1) } ?? false
        }
        return AIProxyRequest(body: body, allowsFailover: approvedShape && !stateful.contains(where: { body[$0] != nil }) && !hasToolTurn(body))
    }
}

struct HTTPFailure: Error {
    let status: Int
    let reason: String
    init(_ status: Int, _ reason: String) { self.status = status; self.reason = reason }
}

final class AIProxyServer {
    typealias Event = (String) -> Void
    private let queue = DispatchQueue(label: "local.mackit.ai-proxy")
    private let listener: NWListener
    private var clients: [UUID: ProxyClient] = [:]
    private let primary: AIProxyEndpoint
    private let fallback: AIProxyEndpoint?
    private let token: String
    private let config: URLSessionConfiguration
    private let event: Event
    private var stopped = false

    init(primary: AIProxyEndpoint, fallback: AIProxyEndpoint?, token: String,
         configuration: URLSessionConfiguration = .ephemeral, event: @escaping Event) throws {
        if let fallback, fallback.channel.id == primary.channel.id { throw AIError("备用渠道必须独立于当前渠道。") }
        if let fallback, fallback.channel.wire != primary.channel.wire { throw AIError("备用模型须使用同一协议。") }
        self.primary = primary; self.fallback = fallback; self.token = token; self.event = event
        config = configuration
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        config.timeoutIntervalForResource = 300
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start(ready: @escaping (Result<UInt16, Error>) -> Void) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, !stopped else { return }
            switch state {
            case .ready: if let port = listener.port { ready(.success(port.rawValue)) }
            case .failed(let error): ready(.failure(error)); stop()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, !stopped, clients.count < 8, let port = listener.port else { connection.cancel(); return }
            let id = UUID()
            let client = ProxyClient(connection: connection, queue: queue, primary: primary, fallback: fallback,
                                     token: token, configuration: config, port: port.rawValue, event: event) { [weak self] in
                self?.clients.removeValue(forKey: id)
            }
            clients[id] = client
            client.start()
        }
        listener.start(queue: queue)
    }
    func stop() {
        queue.async { [self] in
            stopped = true; listener.cancel()
            for client in Array(clients.values) { client.close() }
            clients.removeAll()
        }
    }
}

private final class ProxyClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let primary: AIProxyEndpoint
    private let fallback: AIProxyEndpoint?
    private let token: String
    private let config: URLSessionConfiguration
    private let port: UInt16
    private let event: AIProxyServer.Event
    private let closed: () -> Void
    private var input = Data()
    private var upstream: URLSession?
    private var task: URLSessionDataTask?
    private var request: AIProxyRequest?
    private var actual: AIProxyEndpoint?
    private var responseStarted = false
    private var complete = false
    private var closing = false
    private var pending = 0
    private var pausedUpstream = false
    private var acknowledgedContinue = false
    init(connection: NWConnection, queue: DispatchQueue, primary: AIProxyEndpoint, fallback: AIProxyEndpoint?,
         token: String, configuration: URLSessionConfiguration, port: UInt16, event: @escaping AIProxyServer.Event, closed: @escaping () -> Void) {
        self.connection = connection; self.queue = queue; self.primary = primary; self.fallback = fallback
        self.token = token; self.config = configuration; self.port = port; self.event = event; self.closed = closed
    }
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close() }
            if case .cancelled = state { self?.close() }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 20) { [weak self] in
            if let self, request == nil, !closing, !complete { reject(408, "Request timed out") }
        }
        read()
    }
    func close() {
        guard !complete else { return }
        complete = true; connection.cancel(); task?.cancel(); upstream?.invalidateAndCancel()
        upstream = nil; closed()
    }
    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, finished, error in
            guard let self, !closing, !complete else { return }
            if let data { input.append(data) }
            do {
                if let decoded = try decode() {
                    request = decoded; input.removeAll()
                    try forward(to: primary)
                    watchDisconnect()
                } else if finished || error != nil { close() }
                else { read() }
            } catch let failure as HTTPFailure { reject(failure.status, failure.reason) }
            catch { reject(502, "Unable to initialize upstream") }
        }
    }
    // Only one framed request per connection. Detect clients leaving while waiting for an upstream.
    private func watchDisconnect() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] data, _, ended, error in
            guard let self, !complete, !closing else { return }
            if ended || error != nil || data?.isEmpty == false { close() }
        }
    }
    private func decode() throws -> AIProxyRequest? {
        let maxHeader = 16 * 1024
        guard let delimiter = input.range(of: Data("\r\n\r\n".utf8)) else {
            if input.count > maxHeader { throw HTTPFailure(431, "Headers too large") }
            return nil
        }
        guard delimiter.lowerBound <= maxHeader,
              let header = String(data: input[..<delimiter.lowerBound], encoding: .ascii) else { throw HTTPFailure(400, "Invalid headers") }
        let lines = header.components(separatedBy: "\r\n")
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let split = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { throw HTTPFailure(400, "Malformed header") }
            let key = String(line[..<split]).lowercased()
            guard fields[key] == nil else { throw HTTPFailure(400, "Duplicate header") }
            fields[key] = String(line[line.index(after: split)...]).trimmingCharacters(in: .whitespaces)
        }
        let host = fields["host"]?.lowercased()
        guard host == "127.0.0.1:" + String(port) || host == "localhost:" + String(port) else {
            throw HTTPFailure(400, "Invalid loopback Host")
        }
        guard fields["authorization"] == "Bearer " + token || fields["x-api-key"] == token else { throw HTTPFailure(401, "Invalid local credential") }
        guard fields["transfer-encoding"] == nil, let spelling = fields["content-length"], !spelling.isEmpty,
              spelling.utf8.allSatisfy({ (48...57).contains($0) }), let length = Int(spelling), length > 0 else { throw HTTPFailure(411, "Content-Length required") }
        guard length <= 8 * 1024 * 1024 else { throw HTTPFailure(413, "Request too large") }
        let count = input.count - delimiter.upperBound
        if count < length {
            if fields["expect"]?.lowercased() == "100-continue", !acknowledgedContinue {
                acknowledgedContinue = true
                send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
            }
            return nil
        }
        guard count == length else { throw HTTPFailure(400, "Unexpected body length") }
        return try AIProxyRequest.decode(input[delimiter.upperBound...], headers: fields, requestLine: lines[0], token: token, channel: primary.channel)
    }
    private func forward(to endpoint: AIProxyEndpoint) throws {
        guard let request else { return }
        actual = endpoint
        let operationQueue = OperationQueue()
        operationQueue.maxConcurrentOperationCount = 1
        operationQueue.underlyingQueue = queue
        let session = URLSession(configuration: config, delegate: self, delegateQueue: operationQueue)
        upstream = session
        let dataTask = session.dataTask(with: try endpoint.upstream(body: request.body, listeningPort: port))
        task = dataTask
        dataTask.resume()
    }
    private func reject(_ status: Int, _ reason: String) {
        guard !complete && !closing else { return }
        closing = true
        let body = Data(("{\"error\":{\"message\":\"" + reason + "\"}}").utf8)
        var data = Data("HTTP/1.1 \(status) Error\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        send(data, end: true)
    }
    private func send(_ data: Data, end: Bool = false) {
        pending += data.count
        guard pending <= 8 * 1024 * 1024 else { close(); return }
        if pending > 512 * 1024, !pausedUpstream, let task, task.state == .running {
            pausedUpstream = true; task.suspend()
        }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            pending -= data.count
            if error != nil || end { close() }
            else if pausedUpstream && pending < 128 * 1024 && !complete && !closing {
                pausedUpstream = false; task?.resume()
            }
        })
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !complete, let http = response as? HTTPURLResponse, let actual else { completionHandler(.cancel); return }
        responseStarted = true
        let contentType = http.mimeType == "text/event-stream" ? "text/event-stream" : "application/json"
        // For failed requests, relay only a stable category so upstream bodies cannot echo a stored credential.
        let status = http.statusCode
        let limited = status == 429
        if status >= 300 {
            var retry = ""
            if limited, let value = http.value(forHTTPHeaderField: "Retry-After"),
               value.utf8.count <= 64, !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
                retry = "Retry-After: " + value + "\r\n"
            }
            event(actual.display + " · HTTP " + String(status) + (limited ? " · 请等待后重试" : ""))
            let body = Data("{\"error\":{\"message\":\"Upstream returned HTTP \(status)\"}}".utf8)
            var message = Data("HTTP/1.1 \(status) Error\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\(retry)Connection: close\r\n\r\n".utf8)
            message.append(body); closing = true; send(message, end: true); completionHandler(.cancel); return
        }
        event(actual.display + " · HTTP " + String(status))
        send(Data("HTTP/1.1 \(status) OK\r\nContent-Type: \(contentType)\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n".utf8))
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !complete, !closing, !data.isEmpty else { return }
        var chunk = Data((String(data.count, radix: 16) + "\r\n").utf8)
        chunk.append(data); chunk.append(Data("\r\n".utf8))
        send(chunk)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        guard !complete, !closing else { return }
        if let error = error as NSError? {
            if !responseStarted, actual?.channel.id == primary.channel.id, let fallback,
               request?.allowsFailover == true, error.domain == NSURLErrorDomain,
               [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorCannotConnectToHost].contains(error.code) {
                event(primary.display + " 连接未建立，改用 " + fallback.display)
                do { try forward(to: fallback) } catch { reject(502, "Fallback unavailable") }
            } else if responseStarted { event((actual?.display ?? "") + " · 响应中断"); close() }
            else { event((actual?.display ?? "") + " · 连接失败"); reject(502, "Upstream connection failed") }
        } else if responseStarted { closing = true; send(Data("0\r\n\r\n".utf8), end: true) }
        else { reject(502, "No upstream response") }
    }
}
