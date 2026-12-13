import Foundation

enum AIConnectionDiagnostic {
    static func transport(_ error: Error) -> String {
        let error = error as NSError
        guard error.domain == NSURLErrorDomain else { return "网络请求失败 · 检查服务地址与网络后重试。" }
        switch error.code {
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return "DNS 解析失败 · 检查服务域名、网络或 VPN。"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired:
            return "TLS 验证失败 · 检查证书、系统时间和代理设置。"
        case NSURLErrorTimedOut: return "连接超时 · 检查服务状态后重试。"
        case NSURLErrorCannotConnectToHost: return "连接被拒绝 · 检查服务是否启动和端口是否正确。"
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost: return "网络中断 · 恢复网络后重试。"
        default: return "网络请求失败（\(error.code)）· 检查服务地址与网络。"
        }
    }

    // Only stable, recognized server codes influence the report. A provider may echo the
    // authorization header, prompt or customer details in any free-form message.
    static func http(_ response: HTTPURLResponse, body: Data?) -> String {
        let status = response.statusCode
        let fields = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let detail = fields?["error"] as? [String: Any]
        let codes = [detail?["code"], detail?["type"]].compactMap { ($0 as? String)?.lowercased() }
        let reason: String
        switch status {
        case 401, 403: reason = "鉴权或权限失败 · 检查密钥、认证方式及模型授权。"
        case 429:
            if let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init), seconds >= 0 {
                reason = "限流或额度不足 · 至少等待 \(seconds) 秒后重试，并检查额度。"
            } else { reason = "限流或额度不足 · 检查额度并稍后重试。" }
        case 300..<400: reason = "服务要求重定向 · 请填写最终 API 地址。"
        case _ where codes.contains(where: { ["model_not_found", "unknown_model", "invalid_model", "model_not_available"].contains($0) }):
            reason = "模型不可用 · 核对模型 ID 和渠道的模型列表。"
        case 404: reason = "请求路径未找到 · 检查基础地址和协议。服务未明确指出缺失的资源。"
        case 400, 405, 415, 422: reason = "请求格式被拒绝 · 检查模型支持的协议和端点。"
        case 500..<600: reason = "渠道服务异常 · 查看服务商状态并稍后重试。"
        default: reason = "请求未成功 · 请核对渠道配置。"
        }
        return "HTTP \(status) · " + reason
    }
}
