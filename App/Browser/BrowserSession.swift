import SwiftUI
import WebKit
import ConversationCore

@MainActor
final class BrowserSession: NSObject, ObservableObject, WebSource, WKNavigationDelegate, WKUIDelegate {
    let view: WKWebView
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var hasConversation = false
    @Published private(set) var isLoading = false
    @Published private(set) var host = "chatgpt.com"
    private var observation: NSKeyValueObservation?
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorSmoke.enabled { SimulatorSmoke.install(config) }
        #endif
        if UserDefaults.standard.bool(forKey: "experimentalWeb") { ConversationCapture.install(on: config.userContentController) }
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        observation = view.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshState() }
        }
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorSmoke.enabled { return }
        #endif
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
        if canGoBack != view.canGoBack { canGoBack = view.canGoBack }
        if canGoForward != view.canGoForward { canGoForward = view.canGoForward }
        if isLoading != view.isLoading { isLoading = view.isLoading }
        let available = currentID != nil
        if hasConversation != available { hasConversation = available }
        let domain = view.url?.host ?? ""
        if host != domain { host = domain }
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

    func previewCurrent() async throws -> WebPreview {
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
                guard let revision = object["revision"] as? Int else { throw ExportFailure.invalidResponse }
                return WebPreview(id: id, title: title, initialRecords: object["count"] as? Int ?? 0,
                               totalPages: object["totalPages"] as? Int, exact: object["exact"] as? Bool ?? false, revision: revision)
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
        case 412: return .staleConversation
        case 413: return .inputTooLarge
        case 206, 422: return .partialConversation
        case 429: return .rateLimited
        case 500...599: return .serverUnavailable
        case 0: return .captureUnavailable
        default: return .invalidResponse
        }
    }

    func loadCurrent(_ preview: WebPreview, resume: Bool,
                     onProgress: (Int, Int) -> Void, onFinishing: () -> Void) async throws -> SourceResult {
        guard let id = currentID, id == preview.id else { throw ExportFailure.noConversation }
        guard UserDefaults.standard.bool(forKey: "experimentalWeb") else { throw ExportFailure.notAuthorized }
        DebugJournal.shared.record(.webRequested)
        let assembler = WebPages(id: id)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(240))
        var lastRequest: ContinuousClock.Instant?
        var started = false
        var cached = true
        var worker: Task<Void, Error>?
        defer { worker?.cancel() }
        do {
            while clock.now < deadline {
                try Task.checkCancellation()
                if !cached, let previous = lastRequest {
                    let delay = HistoryPacing.wait(after: previous.duration(to: clock.now))
                    if delay > .zero { try await Task.sleep(for: delay) }
                }
                guard currentID == id else { throw ExportFailure.noConversation }
                let pageStart = clock.now
                if !cached { lastRequest = pageStart }
                let result = try await view.callAsyncJavaScript(
                    """
                    if (location.origin !== 'https://chatgpt.com') return {status:403};
                    const capture = window.__gptExporterCapture;
                    if (!capture) return {status:0};
                    return step ? await capture.step(id) : capture.start(id, resume, revision);
                    """, arguments: ["id": id, "step": started, "resume": resume, "revision": preview.revision],
                    in: nil, contentWorld: .page)
                try Task.checkCancellation()
                guard let object = result as? [String: Any], let status = object["status"] as? Int else {
                    throw ExportFailure.invalidResponse
                }
                let pages = object["pages"] as? Int ?? 0
                let count = object["count"] as? Int ?? 0
                let elapsed = pageStart.duration(to: clock.now).components
                DebugJournal.shared.record(.webResponse, status: status, count: pages,
                    elapsedMS: Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000))
                guard status == 206 || status == 200 else { throw Self.captureError(status) }
                guard let text = object["text"] as? String, pages > 0,
                      let tree = object["tree"] as? Bool else { throw ExportFailure.partialConversation }
                // At most one parse overlaps the next WebKit read. A slow consumer
                // applies back pressure instead of letting raw batches pile up.
                if let previous = worker {
                    try await withTaskCancellationHandler(operation: { try await previous.value }, onCancel: { previous.cancel() })
                }
                try Task.checkCancellation()
                let last = status == 200
                worker = Task {
                    let t = clock.now
                    try await assembler.append(text: text, page: pages, count: count, tree: tree, last: last)
                    let d = t.duration(to: clock.now).components
                    DebugJournal.shared.record(.pageDecoded, count: pages,
                        elapsedMS: Int(d.seconds * 1000 + d.attoseconds / 1_000_000_000_000_000))
                }
                onProgress(pages, count)
                if last, let final = worker {
                    onFinishing()
                    try await withTaskCancellationHandler(operation: { try await final.value }, onCancel: { final.cancel() })
                    let source = try await assembler.finish()
                    try Task.checkCancellation()
                    let valid = try await view.callAsyncJavaScript(
                        "return location.origin === 'https://chatgpt.com' && window.__gptExporterCapture?.valid(id, revision);",
                        arguments: ["id": id, "revision": preview.revision], in: nil, contentWorld: .page)
                    guard currentID == id, valid as? Bool == true else { throw ExportFailure.staleConversation }
                    return source
                }
                started = true
                cached = object["cached"] as? Bool ?? false
            }
            throw ExportFailure.partialConversation
        } catch {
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
