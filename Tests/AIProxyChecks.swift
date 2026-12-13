import Foundation
import Network

private final class ProxyUpstreamProbe: URLProtocol {
    static let hanging = DispatchSemaphore(value: 0)
    static let cancelled = DispatchSemaphore(value: 0)
    private static let lock = NSLock()
    private static var paths: [String] = []
    static func reset() { lock.lock(); paths = []; lock.unlock() }
    static func seen() -> [String] { lock.lock(); defer { lock.unlock() }; return paths }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let client else { fatalError("Missing simulated transport") }
        let route = url.pathComponents[1]
        Self.lock.lock(); Self.paths.append(route); Self.lock.unlock()
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer upstream-fixture-" + route)
        if route == "hang" { Self.hanging.signal(); return }
        if route == "dns" {
            client.urlProtocol(self, didFailWithError: URLError(.dnsLookupFailed)); return
        }
        let status = route == "limit" ? 429 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Retry-After": "17", "Content-Type": "text/event-stream"])!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if route == "large" {
            let payload = Data(repeating: 65, count: 16_384)
            for _ in 0..<64 { client.urlProtocol(self, didLoad: payload) }
            client.urlProtocolDidFinishLoading(self); return
        }
        client.urlProtocol(self, didLoad: Data((status == 200 ? "data: fixture-one\n\n" : "upstream-fixture-limit").utf8))
        if route == "disconnect" {
            client.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return
        }
        client.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8))
        client.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {
        if request.url?.pathComponents.dropFirst().first == "hang" { Self.cancelled.signal() }
    }
}

func checkLocalAIProxy() throws {
    let token = "local-client-fixture"
    let upstream = URLSessionConfiguration.ephemeral
    upstream.protocolClasses = [ProxyUpstreamProbe.self]
    let localConfig = URLSessionConfiguration.ephemeral
    localConfig.connectionProxyDictionary = [:]
    localConfig.timeoutIntervalForRequest = 3
    let local = URLSession(configuration: localConfig)
    defer { local.invalidateAndCancel() }
    func endpoint(_ route: String) -> AIProxyEndpoint {
        var channel = AIChannel()
        channel.model = "example"; channel.name = route; channel.wire = .responses
        channel.base = "https://provider.test/" + route
        return AIProxyEndpoint(channel: channel, credential: "upstream-fixture-" + route)
    }

    func scenario(_ route: String, auth: Bool = true, tools: Bool = false, spoofHost: Bool = false) throws -> (Int?, String?, String) {
        ProxyUpstreamProbe.reset()
        let server = try AIProxyServer(primary: endpoint(route), fallback: endpoint("backup"),
                                       token: token, configuration: upstream, event: { _ in })
        defer { server.stop() }
        var port: UInt16?
        let ready = DispatchSemaphore(value: 0)
        server.start { result in port = try? result.get(); ready.signal() }
        precondition(ready.wait(timeout: .now() + 3) == .success && port != nil, "Loopback listener unavailable")
        let url = URL(string: "http://127.0.0.1:\(port!)/v1/responses")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if spoofHost { request.setValue("unapproved.invalid", forHTTPHeaderField: "Host") }
        request.setValue("Bearer " + (auth ? token : "incorrect"), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["input": "fixture", "model": "example", "stream": true]
        if tools { body["tools"] = [["type": "function"]] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let done = DispatchSemaphore(value: 0)
        let reply = ProxyReply()
        let task = local.dataTask(with: request) { data, response, _ in
            reply.http = response as? HTTPURLResponse
            reply.body = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            done.signal()
        }
        task.resume()
        if route == "hang" {
            precondition(ProxyUpstreamProbe.hanging.wait(timeout: .now() + 2) == .success)
            task.cancel()
            precondition(ProxyUpstreamProbe.cancelled.wait(timeout: .now() + 2) == .success, "Dropped client left upstream request running")
        }
        precondition(done.wait(timeout: .now() + 5) == .success)
        return (reply.http?.statusCode, reply.http?.value(forHTTPHeaderField: "Retry-After"), reply.body)
    }

    let blocked = try scenario("ok", auth: false)
    precondition(blocked.0 == 401 && ProxyUpstreamProbe.seen().isEmpty)
    let spoof = try scenario("ok", spoofHost: true)
    precondition(spoof.0 == 400 && ProxyUpstreamProbe.seen().isEmpty)
    _ = try scenario("hang")
    precondition(ProxyUpstreamProbe.seen() == ["hang"])
    let streamed = try scenario("ok")
    precondition(streamed.0 == 200 && streamed.2.contains("fixture-one") && streamed.2.contains("[DONE]") && ProxyUpstreamProbe.seen() == ["ok"])
    let large = try scenario("large")
    precondition(large.0 == 200 && large.2.utf8.count == 1_048_576 && ProxyUpstreamProbe.seen() == ["large"])
    let recovered = try scenario("dns")
    precondition(recovered.0 == 200 && ProxyUpstreamProbe.seen() == ["dns", "backup"])
    let guarded = try scenario("dns", tools: true)
    precondition(guarded.0 == 502 && ProxyUpstreamProbe.seen() == ["dns"])
    let limited = try scenario("limit")
    precondition(limited.0 == 429 && limited.1 == "17" && !limited.2.contains("upstream-fixture") && ProxyUpstreamProbe.seen() == ["limit"])
    _ = try scenario("disconnect")
    precondition(ProxyUpstreamProbe.seen() == ["disconnect"], "Partial response was replayed")
    try checkUpstreamRedirectIsStopped()
}

private final class ProxyReply: @unchecked Sendable {
    var http: HTTPURLResponse?
    var body = ""
}

private func checkUpstreamRedirectIsStopped() throws {
    let queue = DispatchQueue(label: "local.mackit.test.redirect")
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    let listener = try NWListener(using: parameters)
    defer { listener.cancel() }
    let listening = DispatchSemaphore(value: 0)
    listener.stateUpdateHandler = { if case .ready = $0 { listening.signal() } }
    var paths: [String] = []
    listener.newConnectionHandler = { conn in
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, _ in
            let request = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            paths.append(request.components(separatedBy: "\r\n").first ?? "")
            let header = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:\(listener.port!.rawValue)/bounce\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(header.utf8), completion: .contentProcessed { _ in conn.cancel() })
        }
    }
    listener.start(queue: queue)
    precondition(listening.wait(timeout: .now() + 2) == .success)
    var channel = AIChannel()
    channel.model = "example"; channel.name = "redirect-test"; channel.wire = .responses
    channel.base = "http://127.0.0.1:" + String(listener.port!.rawValue) + "/v1"
    let server = try AIProxyServer(primary: AIProxyEndpoint(channel: channel, credential: "upstream-private-fixture"),
                                   fallback: nil, token: "local-only", event: { _ in })
    defer { server.stop() }
    var port: UInt16?
    let ready = DispatchSemaphore(value: 0)
    server.start { port = try? $0.get(); ready.signal() }
    precondition(ready.wait(timeout: .now() + 2) == .success && port != nil)
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port!)/v1/responses")!)
    request.httpMethod = "POST"
    request.setValue("Bearer local-only", forHTTPHeaderField: "Authorization")
    request.httpBody = Data(#"{"model":"example","input":"hello"}"#.utf8)
    let done = DispatchSemaphore(value: 0)
    let reply = ProxyReply()
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    session.dataTask(with: request) { data, response, _ in
        reply.http = response as? HTTPURLResponse
        reply.body = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
        done.signal()
    }.resume()
    precondition(done.wait(timeout: .now() + 4) == .success)
    precondition(reply.http?.statusCode == 302 && !reply.body.contains("upstream-private-fixture"))
    precondition(queue.sync { paths == ["POST /v1/responses HTTP/1.1"] }, "Upstream redirect was followed")
}
