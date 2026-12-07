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
        if UserDefaults.standard.bool(forKey: "experimentalWeb") { ConversationCapture.install(on: config.userContentController) }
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
    func configureCapture(_ enabled: Bool) {
        view.configuration.userContentController.removeAllUserScripts()
        if enabled { ConversationCapture.install(on: view.configuration.userContentController) }
        view.reload()
    }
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
    func cancelCapture() {
        view.evaluateJavaScript("window.__gptExporterCapture?.cancel()") { _, _ in }
    }

    struct Preview: Sendable {
        let id: String
        let title: String
        let initialRecords: Int
        let totalPages: Int?
        let exact: Bool
    }
    func previewCurrent() async throws -> Preview {
        guard let id = currentID else { throw ExportFailure.noConversation }
        guard UserDefaults.standard.bool(forKey: "experimentalWeb") else { throw ExportFailure.notAuthorized }
        for attempt in 0..<24 {
            try Task.checkCancellation()
            guard currentID == id else { throw ExportFailure.noConversation }
            let result = try await view.callAsyncJavaScript(
                """
                if (location.origin !== 'https://chatgpt.com') return {status:403};
                return window.__gptExporterCapture?.preview(id) || {status:0};
                """, arguments: ["id": id], in: nil, contentWorld: .page)
            guard let object = result as? [String: Any], let status = object["status"] as? Int else { throw ExportFailure.invalidResponse }
            if status == 200 {
                guard currentID == id else { throw ExportFailure.noConversation }
                let title = (object["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? view.title ?? "ChatGPT"
                return Preview(id: id, title: title, initialRecords: object["count"] as? Int ?? 0,
                               totalPages: object["totalPages"] as? Int, exact: object["exact"] as? Bool ?? false)
            }
            if status == 0 && attempt < 23 { try await Task.sleep(nanoseconds: 250_000_000); continue }
            throw Self.captureError(status)
        }
        throw ExportFailure.captureUnavailable
    }
    private static func captureError(_ status: Int) -> ExportFailure {
        switch status {
        case 401, 403: return .notAuthorized
        case 404: return .captureUnavailable
        case 408: return .requestTimeout
        case 409: return .noConversation
        case 413: return .inputTooLarge
        case 206, 422: return .partialConversation
        case 429: return .rateLimited
        case 500...599: return .serverUnavailable
        case 0: return .captureUnavailable
        default: return .invalidResponse
        }
    }

    func loadCurrent(expectedID: String, resume: Bool = false, onProgress: (Int, Int) -> Void = { _, _ in }) async throws -> Data {
        guard let id = currentID, id == expectedID else { throw ExportFailure.noConversation }
        guard UserDefaults.standard.bool(forKey: "experimentalWeb") else { throw ExportFailure.notAuthorized }
        DebugJournal.shared.record(.webRequested)
        var started = false
        let deadline = Date().addingTimeInterval(240)
        var waiting = 0
        do {
            while Date() < deadline {
                try Task.checkCancellation()
                guard currentID == id else { throw ExportFailure.noConversation }
                let pageStart = Date()
                let result = try await view.callAsyncJavaScript(
                    """
                    if (location.origin !== 'https://chatgpt.com') return {status: 403};
                    const capture = window.__gptExporterCapture;
                    if (!capture) return {status: 0};
                    return step ? await capture.step(id) : capture.start(id, resume);
                    """, arguments: ["id": id, "step": started, "resume": resume], in: nil, contentWorld: .page)
                try Task.checkCancellation()
                guard let object = result as? [String: Any], let status = object["status"] as? Int else { throw ExportFailure.invalidResponse }
                let pages = object["pages"] as? Int ?? 0
                let count = object["count"] as? Int ?? 0
                DebugJournal.shared.record(.webResponse, status: status, count: pages, elapsedMS: max(0, Int(Date().timeIntervalSince(pageStart) * 1000)))
                if status == 200, let text = object["text"] as? String, let data = text.data(using: .utf8) {
                    guard currentID == id else { throw ExportFailure.noConversation }
                    onProgress(max(1, pages), count)
                    return data
                }
                if status == 206 && pages > 0 {
                    started = true
                    onProgress(pages, count)
                    // Keep the existing conservative pacing. Never parallelize dependent cursors.
                    try await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                if status == 0 && !started && waiting < 40 {
                    waiting += 1
                    try await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                throw Self.captureError(status)
            }
            throw ExportFailure.partialConversation
        } catch {
            // Only transient errors may leave a validated in-memory checkpoint.
            if Task.isCancelled || ![ExportFailure.requestTimeout, .serverUnavailable].contains(error as? ExportFailure ?? .invalidResponse) { cancelCapture() }
            throw error
        }
    }
}

struct BrowserView: UIViewRepresentable {
    let session: BrowserSession
    func makeUIView(context: Context) -> WKWebView { session.view }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
