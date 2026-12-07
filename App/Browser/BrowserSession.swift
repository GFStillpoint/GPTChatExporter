import SwiftUI
import WebKit
import ConversationCore

@MainActor
final class BrowserSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let view: WKWebView
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var hasConversation = false
    @Published private(set) var isLoading = false
    private var observation: NSKeyValueObservation?
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        observation = view.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshState() }
        }
        home()
    }
    func home() { if let url = URL(string: "https://chatgpt.com") { view.load(URLRequest(url: url)) } }
    func back() { view.goBack() }
    func forward() { view.goForward() }
    func reload() { view.reload() }
    private func refreshState() {
        canGoBack = view.canGoBack; canGoForward = view.canGoForward
        isLoading = view.isLoading
        hasConversation = currentID != nil
    }
    private var currentID: String? {
        guard let url = view.url, url.scheme == "https", url.host == "chatgpt.com" else { return nil }
        let path = url.pathComponents
        guard let index = path.lastIndex(of: "c"), path.indices.contains(index + 1),
              UUID(uuidString: path[index + 1]) != nil else { return nil }
        return path[index + 1]
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { refreshState() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { refreshState(); DebugJournal.shared.record(.pageFinished) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { refreshState(); DebugJournal.shared.record(.navigationFailed) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { refreshState(); DebugJournal.shared.record(.navigationFailed) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { refreshState(); DebugJournal.shared.record(.processTerminated) }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url, url.scheme == "https" {
            webView.load(navigationAction.request)
        }
        return nil
    }
    // Experimental, user-initiated, same-origin only. Never reads auth/session,
    // localStorage, cookies or bearer tokens. No requests after an auth failure.
    func loadCurrent() async throws -> Data {
        guard let id = currentID else { throw ExportFailure.noConversation }
        DebugJournal.shared.record(.webRequested)
        let result = try await view.callAsyncJavaScript(
            """
            if (location.origin !== 'https://chatgpt.com') return {status: 403};
            const response = await fetch('/backend-api/conversation/' + encodeURIComponent(id), {
                method: 'GET', credentials: 'same-origin', redirect: 'error',
                headers: {'Accept':'application/json'}, cache: 'no-store'
            });
            if (!response.ok) return {status: response.status};
            const text = await response.text();
            if (text.length > 100000000) return {status: 413};
            return {status: response.status, text: text};
            """, arguments: ["id": id], in: nil, contentWorld: .page)
        guard currentID == id, let object = result as? [String: Any], let status = object["status"] as? Int else { throw ExportFailure.invalidResponse }
        DebugJournal.shared.record(.webResponse, status: status)
        guard status == 200 else { throw status == 401 || status == 403 ? ExportFailure.notAuthorized : ExportFailure.invalidResponse }
        guard let text = object["text"] as? String, let data = text.data(using: .utf8) else { throw ExportFailure.invalidResponse }
        return data
    }
}

struct BrowserView: UIViewRepresentable {
    let session: BrowserSession
    func makeUIView(context: Context) -> WKWebView { session.view }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
