import Foundation
import SwiftUI

/// State is scoped to one editor. Results are never cached across credentials.
final class AIModelDiscovery: ObservableObject {
    static let sizeLimit = 4 * 1024 * 1024
    static let selectionLimit = 32

    static func request(profile: AIChannel, key: String?) throws -> URLRequest {
        let endpoint = try profile.baseURL().appendingPathComponent("models")
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if profile.wire == .messages { request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        if let key, !key.isEmpty {
            guard !key.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw AIError("密钥包含无效字符。")
            }
            if profile.wire == .messages && !profile.bearerForMessages {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
            } else { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        }
        return request
    }

    struct Listing {
        let ids: [String]
        let partial: Bool
    }

    static func parse(_ data: Data, credential: String?) throws -> Listing {
        guard data.count <= sizeLimit else { throw AIError("模型列表超过 4 MB，可手动填写模型 ID。") }
        guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let values = (payload["data"] ?? payload["models"]) as? [Any] else {
            throw AIError("未收到兼容的模型列表。请检查地址，或手动填写模型 ID。")
        }
        var seen = Set<String>(), ids = [String]()
        for case let item as [String: Any] in values {
            guard let value = (item["id"] ?? item["name"] ?? item["model"]) as? String else { continue }
            let id = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, id.utf8.count <= 512,
                  !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  !id.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else { continue }
            // Gateways can accidentally echo credentials even in successful responses.
            if let key = credential, !key.isEmpty, id == key || (key.utf8.count > 5 && id.contains(key)) { continue }
            if seen.insert(id).inserted { ids.append(id) }
            if ids.count == 5000 { break }
        }
        guard !ids.isEmpty else { throw AIError("没有可选模型。可检查账户权限、本地模型，或手动填写。") }
        return Listing(ids: ids, partial: payload["has_more"] as? Bool == true || ids.count == 5000)
    }

    @Published var presented = false
    @Published var cursor: String?
    @Published var query = "" { didSet { if oldValue != query { cursor = nil } } }
    @Published private(set) var listing: Listing?
    @Published private(set) var loading = false
    @Published private(set) var error = ""
    @Published private(set) var selected = [String]()
    private var session: URLSession?
    private var generation = UUID()

    func close() {
        generation = UUID()
        session?.invalidateAndCancel()
        session = nil
        loading = false
        error = ""
        query = ""
        selected = []
        cursor = nil
        listing = nil
        presented = false
    }

    deinit { session?.invalidateAndCancel() }

    func fetch(make: () throws -> URLRequest, initial: [String], protocols: [AnyClass]? = nil) {
        let token = UUID()
        generation = token
        session?.invalidateAndCancel()
        session = nil
        presented = true
        selected = []
        cursor = nil
        listing = nil
        error = ""
        do {
            let request = try make()
            let receiver = ModelListReceiver { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    self.session = nil
                    self.loading = false
                    switch result {
                    case .success(let listing):
                        self.listing = listing
                        let available = Set(listing.ids)
                        self.selected = Array(initial.filter(available.contains).prefix(Self.selectionLimit))
                    case .failure(let failure): self.error = failure.message
                    }
                }
            }
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.urlCredentialStorage = nil
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.timeoutIntervalForResource = 20
            if let protocols { config.protocolClasses = protocols }
            let session = URLSession(configuration: config, delegate: receiver, delegateQueue: nil)
            self.session = session
            loading = true
            session.dataTask(with: request).resume()
        } catch {
            loading = false
            self.error = (error as? AIError)?.message ?? "无法读取渠道设置，请检查基础地址和密钥。"
        }
    }

    var filtered: [String] {
        guard let listing else { return [] }
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if terms.isEmpty { return listing.ids }
        return listing.ids.filter { id in terms.allSatisfy { id.localizedCaseInsensitiveContains($0) } }
    }

    // A selection updates the editor draft only. It must already be reflected
    // when the user dismisses the popover and clicks Test or Save.
    func choose(_ id:String, in editor:AIChannelsModel, excluding:Set<String>) {
        guard !excluding.contains(id), listing?.ids.contains(id) == true, !loading,
              editor.checking == nil else { return }
        let previous = selected
        toggle(id,single:editor.editingExistingOption)
        guard selected != previous else { return }
        editor.draft.model = selected.first ?? ""
        editor.extraModelIDs = Array(selected.dropFirst())
        editor.formError = ""
    }

    func toggle(_ id: String, single: Bool) {
        guard listing?.ids.contains(id) == true else { return }
        if single { selected = [id] }
        else if let index = selected.firstIndex(of: id) { selected.remove(at: index) }
        else if selected.count < Self.selectionLimit { selected.append(id) }
    }
}

/// URLSession serializes delegate callbacks. Stop before buffering oversized or non-HTTP responses.
private final class ModelListReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var buffer = Data()
    private var failure: AIError?
    private let complete: (Result<AIModelDiscovery.Listing, AIError>) -> Void
    private let tooLarge = AIError("模型列表超过 4 MB，可手动填写模型 ID。")

    init(_ complete: @escaping (Result<AIModelDiscovery.Listing, AIError>) -> Void) {
        self.complete = complete
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if !(response is HTTPURLResponse) { failure = AIError("未收到 HTTP 响应。") }
        else if response.expectedContentLength > AIModelDiscovery.sizeLimit { failure = tooLarge }
        completionHandler(failure == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= AIModelDiscovery.sizeLimit - buffer.count else {
            failure = tooLarge
            dataTask.cancel()
            return
        }
        buffer.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if let failure { complete(.failure(failure)); return }
        if let error { complete(.failure(AIError(AIConnectionDiagnostic.transport(error)))); return }
        guard let http = task.response as? HTTPURLResponse else {
            complete(.failure(AIError("未收到 HTTP 响应。"))); return
        }
        guard (200..<300).contains(http.statusCode) else {
            let reason = http.statusCode == 404 || http.statusCode == 405
                ? "该地址没有提供模型列表，可手动填写模型 ID。"
                : AIConnectionDiagnostic.http(http, body: buffer)
            complete(.failure(AIError(reason)))
            return
        }
        let request = task.originalRequest
        let key = request?.value(forHTTPHeaderField: "x-api-key")
            ?? request?.value(forHTTPHeaderField: "Authorization").map { String($0.dropFirst("Bearer ".count)) }
        do { complete(.success(try AIModelDiscovery.parse(buffer, credential: key))) }
        catch { complete(.failure(error as? AIError ?? AIError("模型列表无法解析。"))) }
    }
}

struct AIModelDiscoveryView: View {
    @ObservedObject var model: AIChannelsModel
    @StateObject private var catalog = AIModelDiscovery()
    private var single: Bool { model.editingExistingOption }
    private var excluded: Set<String> {
        guard model.editingModelOnly || single else { return [] }
        let current = model.draft.selectedModelID ?? model.draft.id
        return Set(model.draft.options.filter {
            $0.wire == model.draft.wire && (!single || $0.id != current)
        }.map(\.model))
    }

    var body: some View {
        Button("获取模型", action: load)
            .fixedSize()
            .help("向当前地址请求模型列表，只发送认证信息")
            .popover(isPresented: $catalog.presented) { chooser }
            .onChange(of: catalog.presented) { _, visible in if !visible { catalog.close() } }
            .onChange(of: model.draft.base) { _, _ in catalog.close() }
            .onChange(of: model.draft.wire) { _, _ in catalog.close() }
            .onChange(of: model.draft.id) { _, _ in catalog.close() }
            .onChange(of: model.checking) { _, value in if value != nil { catalog.close() } }
            .onChange(of: model.newKey) { _, _ in catalog.close() }
            .onChange(of: model.removeKey) { _, _ in catalog.close() }
            .onDisappear { catalog.close() }
    }

    private func load() {
        let previous = catalog.selected.isEmpty ? [model.draft.model] + model.extraModelIDs : catalog.selected
        let skipped = excluded
        catalog.fetch(make: model.discoveryRequest, initial: previous.filter { !skipped.contains($0) })
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(single ? "选择模型" : "选择模型 · 可多选").font(.system(size: 13, weight: .semibold))
                Spacer()
                if !catalog.loading {
                    Button(action: load) { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).accessibilityLabel("刷新模型列表").help("刷新模型列表")
                }
            }
            if catalog.loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在获取模型…")
                }.font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 52)
            } else if !catalog.error.isEmpty {
                Text(catalog.error).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    CommandField(modelPicker:true,text:$catalog.query,move:move,submit:submit,close:catalog.close)
                        .frame(height:21)
                    Text("↑↓  ↩").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal,8).padding(.vertical,4)
                    .background(GlideStyle.field,in:RoundedRectangle(cornerRadius:5))
                choices
            }
            Divider()
            HStack {
                if !catalog.selected.isEmpty {
                    Text("已选 \(catalog.selected.count)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(catalog.loading ? "取消" : "完成") { catalog.close() }
                    .buttonStyle(GlidePrimaryStyle()).keyboardShortcut(.cancelAction)
            }
        }.padding(14).frame(width: 336)
    }

    private var available:[String] {
        let skipped = excluded
        return catalog.filtered.filter { !skipped.contains($0) }
    }
    private func move(_ delta:Int) {
        let list = available
        guard !list.isEmpty else { return }
        let old = catalog.cursor.flatMap { list.firstIndex(of:$0) }
        let index = old.map { min(list.count-1,max(0,$0+delta)) } ?? (delta > 0 ? 0 : list.count-1)
        catalog.cursor = list[index]
    }
    private func submit() {
        let list = available
        guard let id = catalog.cursor ?? (list.count == 1 ? list.first : nil),list.contains(id) else {
            if let first = list.first { catalog.cursor = first }
            return
        }
        if !catalog.selected.contains(id) { catalog.choose(id,in:model,excluding:excluded) }
        if catalog.selected.contains(id) { catalog.close() }
    }
    private var choices: some View {
        let choices = catalog.filtered
        let skipped = excluded
        return VStack(alignment: .leading, spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(choices, id: \.self) { id in
                            option(id, skipped: skipped.contains(id))
                                .background(catalog.cursor == id ? Color.primary.opacity(0.09) : .clear,in:RoundedRectangle(cornerRadius:4))
                                .id(id)
                        }
                    }
                    if choices.isEmpty { Text("没有找到匹配的模型").font(.callout).foregroundStyle(.secondary).padding(.top, 20) }
                }.onChange(of:catalog.cursor) { _, value in if let value { proxy.scrollTo(value) } }
            }.frame(height: 182)
            Text(catalog.listing?.partial == true ? "当前只显示部分模型，其他 ID 可手动输入。" :
                    single ? "只更改当前模型，保存后生效。" : "勾选即填入草稿。首项用于测试，保存后切换。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func option(_ id: String, skipped: Bool) -> some View {
        let checked = catalog.selected.contains(id)
        return Button {
            catalog.cursor = nil
            catalog.choose(id,in:model,excluding:excluded)
            if single && catalog.selected.contains(id) { catalog.close() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? Color.primary : Color.secondary)
                Text(id).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 3)
                if skipped { Text("已有").font(.caption).foregroundStyle(.secondary) }
                else if !single && catalog.selected.first == id { Text("首选").font(.caption).foregroundStyle(.secondary) }
            }.font(.system(size: 12)).padding(.horizontal, 5).frame(height: 29)
        }.buttonStyle(GlideRowStyle()).help(id)
            .disabled(skipped || (!single && !checked && catalog.selected.count == AIModelDiscovery.selectionLimit))
            .accessibilityValue(skipped ? "已有" : checked ? "已选" : "未选")
    }
}
