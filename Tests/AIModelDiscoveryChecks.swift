import Foundation

private final class ModelDiscoveryProbe: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let client, let url = request.url, url.host == "fixture.invalid" else { fatalError("Unexpected model host") }
        var status = 200
        var headers = [String:String]()
        var body = Data(#"{"data":[{"id":"fixture-1"},{"id":"fixture-2"},{"id":"fixture-1"},{"id":"图像 / 多语言"},{"id":"KEY-CANARY"}]}"#.utf8)
        switch url.path {
        case "/v1/models": break
        case "/many/models":
            body = try! JSONSerialization.data(withJSONObject: ["has_more": true, "data": (0..<38).map { ["id":"m-\($0)"] }])
        case "/native/models": body = Data(#"{"models":[{"name":"local:3b"}]}"#.utf8)
        case "/bad/models": body = Data("BODY-CANARY".utf8)
        case "/secret/models": status = 403; body = Data(#"{"error":{"message":"BODY-CANARY"}}"#.utf8)
        case "/redirect/models":
            status = 302
            headers["Location"] = "https://unexpected.invalid/models"
        case "/large/models": headers["Content-Length"] = String(AIModelDiscovery.sizeLimit + 1)
        case "/stream/models": body = Data(repeating: 65, count: AIModelDiscovery.sizeLimit + 1)
        case "/slow/models":
            client.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        default: fatalError("Unexpected model path")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: body)
        client.urlProtocolDidFinishLoading(self)
    }
}

func checkAIModelDiscovery() throws {
    var profile = AIChannel()
    let key = "KEY-CANARY"
    for wire in AIWire.allCases {
        profile.wire = wire
        profile.base = "https://fixture.invalid/v1/" + wire.route + "/"
        let request = try AIModelDiscovery.request(profile: profile, key: key)
        precondition(request.url?.absoluteString == "https://fixture.invalid/v1/models")
        precondition(request.httpMethod == "GET" && request.httpBody == nil && request.timeoutInterval == 12)
        if wire == .messages {
            precondition(request.value(forHTTPHeaderField: "x-api-key") == key)
            precondition(request.value(forHTTPHeaderField: "anthropic-version") != nil)
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        } else { precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key) }
    }
    profile.wire = .messages
    profile.bearerForMessages = true
    profile.base = "https://fixture.invalid/v1"
    let bearer = try AIModelDiscovery.request(profile: profile, key: key)
    precondition(bearer.value(forHTTPHeaderField: "x-api-key") == nil && bearer.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
    profile.base = "http://127.0.0.1:11434/v1"
    let local = try AIModelDiscovery.request(profile: profile, key: nil)
    precondition(local.value(forHTTPHeaderField: "Authorization") == nil)
    profile.base = "http://fixture.invalid/v1"
    precondition((try? AIModelDiscovery.request(profile: profile, key: key)) == nil)
    let picker = AIModelDiscovery()
    func load(_ path: String) {
        profile.base = "https://fixture.invalid/" + path
        picker.fetch(make: { try AIModelDiscovery.request(profile: profile, key: key) },
                     initial: [], protocols: [ModelDiscoveryProbe.self])
    }
    func wait() {
        let deadline = Date().addingTimeInterval(5)
        while picker.loading && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(!picker.loading)
    }
    load("v1")
    wait()
    precondition(picker.filtered == ["fixture-1","fixture-2","图像 / 多语言"])
    picker.toggle("fixture-2", single: false)
    picker.query = "语言 图像"
    precondition(picker.filtered == ["图像 / 多语言"])
    picker.toggle("图像 / 多语言", single: false)
    precondition(picker.selected == ["fixture-2", "图像 / 多语言"])
    picker.toggle("fixture-1", single: true)
    precondition(picker.selected == ["fixture-1"])
    picker.close()
    load("many")
    wait()
    precondition(picker.listing?.partial == true)
    for id in picker.filtered { picker.toggle(id, single: false) }
    precondition(picker.selected.count == 32 && picker.selected.last == "m-31")
    picker.toggle("m-0", single: false)
    picker.toggle("m-37", single: false)
    precondition(picker.selected.first == "m-1" && picker.selected.last == "m-37")
    load("v1")
    load("native")
    wait()
    precondition(picker.filtered == ["local:3b"])
    for (path, fragment) in [("bad","兼容"), ("secret","鉴权"), ("redirect","重定向"), ("large","4 MB"), ("stream","4 MB"), ("slow","超时")] {
        load(path)
        wait()
        precondition(picker.error.contains(fragment), "unexpected error for \(path): \(picker.error)")
        precondition(picker.filtered.isEmpty && !picker.error.contains("CANARY"))
    }
    load("native")
    picker.close()
    RunLoop.main.run(until: Date().addingTimeInterval(0.06))
    precondition(!picker.presented && !picker.loading && picker.filtered.isEmpty && picker.error.isEmpty)
    print("PASS: GET model discovery, local and hosted auth, redaction, strict size bounds, cancellation, search and ordered selection")
}
