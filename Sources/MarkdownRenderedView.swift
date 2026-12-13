import AppKit
import SwiftUI
import WebKit

/// Document text is loaded as escaped HTML. Only our pinned distribution scripts run, in a separate WebKit world.
final class OfflineMarkdownPage: NSObject, WKNavigationDelegate {
    let view: WKWebView
    private let scriptsOK: Bool

    init(resources: URL? = Bundle.main.resourceURL?.appendingPathComponent("MarkdownRenderers")) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        var ready = true
        for name in ["mermaid.min.js","katex.min.js","preview.js"] {
            guard let url = resources?.appendingPathComponent(name), let js = try? String(contentsOf:url,encoding:.utf8) else { ready = false; break }
            let script = WKUserScript(source:js,injectionTime:.atDocumentEnd,forMainFrameOnly:true,in:.defaultClient)
            config.userContentController.addUserScript(script)
        }
        view = WKWebView(frame:.zero,configuration:config)
        scriptsOK = ready
        super.init()
        view.navigationDelegate = self
    }

    func load(_ document: MarkdownDocument) {
        do {
            let html = try MarkdownHTML.page(document)
            view.loadHTMLString(scriptsOK ? html : html.replacingOccurrences(of:"<main>",with:"<main><p>离线图表组件缺失，已显示原文。</p>"),baseURL:nil)
        } catch { view.loadHTMLString("<p>" + MarkdownHTML.escape(error.localizedDescription) + "</p>",baseURL:nil) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url?.scheme == "about", action.targetFrame?.isMainFrame == true {
            decisionHandler(.allow)
        } else {
            if action.navigationType == .linkActivated, let url = action.request.url, ["https","http"].contains(url.scheme ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }
    }
}

struct MarkdownRenderedView: NSViewRepresentable {
    let document: MarkdownDocument
    final class Coordinator {
        let page = OfflineMarkdownPage()
        var id: UUID?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.page.view }
    func updateNSView(_ view: WKWebView, context: Context) {
        if context.coordinator.id != document.id { context.coordinator.id = document.id; context.coordinator.page.load(document) }
    }
}
