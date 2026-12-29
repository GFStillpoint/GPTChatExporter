#if DEBUG && targetEnvironment(simulator)
import Foundation
import WebKit
import ConversationCore

/// Only built into the simulator. No production account or remote resources.
@MainActor
enum SimulatorSmoke {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-offlineExportTest")
    static let id = "12345678-1234-1234-1234-123456789abc"
    static let address = URL(string: "https://chatgpt.com/c/" + id)!
    static let home = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static func mark(_ state: String) {
        try? Data(state.utf8).write(to: home.appendingPathComponent("test-state"), options: .atomic)
    }
    static func install(_ config: WKWebViewConfiguration) {
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: #"""
        window.fetch = async function(input) {
          const url = new URL(input.url || input);
          const index = Number(url.searchParams.get("before") || 15) - 1;
          if (index < 14) await new Promise(done => setTimeout(done, 340));
          const messages = Array.from({length:44},(_,j)=>{
             const n=index*44+j;
             return {id:String(n),role:n%2?"assistant":"user",content:"示例消息 "+n};
          });
          const obj={id:"12345678-1234-1234-1234-123456789abc", title:"周末的城市漫步",
            messages,page_info:{has_previous_page:index>0,has_next_page:index<14,
            start_cursor:String(index),total_pages:15}};
          return new Response(JSON.stringify(obj),{headers:{"content-type":"application/json"}});
        };
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }

    static func startIfRequested(browser: BrowserSession, state: ExportState) async {
        guard enabled else { return }
        mark("launching")
        let html = #"""
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none';style-src 'unsafe-inline';script-src 'unsafe-inline'">
        <style>:root{color-scheme:light dark}body{font:17px/1.65 -apple-system;margin:22px;}
        header{font-size:14px;color:gray;text-align:center;margin:18px 0 34px}
        aside{background:rgba(127,127,127,.12);padding:11px 17px;border-radius:22px;margin-left:16%;margin-bottom:26px;}
        h3{font-size:19px;margin:0}p{margin:6px 0 22px}small{color:gray;font-size:14px}</style>
        <header>离线测试 · 示例对话</header>
        <aside>周末想去老城区走走，半天就好。帮我排条轻松的路线。</aside>
        <h3>周末的城市漫步</h3>
        <p>从河边出发，穿过骑楼街，再去老市场吃午饭。全程约三公里，路上随时都能坐下来喝茶。</p>
        <small>09:00</small><br><b>沿河散步</b>
        <p>早一点到，沿堤岸往东走，看看码头和老桥。</p>
        <small>10:00</small><br><b>逛骑楼街</b>
        <p>顺着树荫拐进小巷，找间茶馆歇一会儿。</p>
        <small>11:30</small><br><b>在老市场吃午饭</b>
        <p>点一碗粿条汤，再买两样点心带回家。</p>
        <script>fetch('https://chatgpt.com/backend-api/conversations/12345678-1234-1234-1234-123456789abc')</script>
        """#
        browser.view.loadHTMLString(html, baseURL: address)
        do {
            for _ in 0..<150 {
                if browser.hasConversation && !browser.view.isLoading { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard browser.hasConversation else { mark("failed-url"); return }
            let preview = try await browser.previewCurrent()
            guard preview.totalPages == 15 else { mark("failed-preview"); return }
            mark("ready")
            for _ in 0..<240 {
                if FileManager.default.fileExists(atPath: home.appendingPathComponent("begin").path) { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            state.startCurrent(browser)
            for _ in 0..<300 {
                if state.phase == .reading && state.pagesLoaded >= 6 { mark("reading") }
                if state.phase == .completed || state.phase == .failed { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard let result = state.artifact, result.messageCount == 660, state.pagesLoaded == 15 else {
                mark("failed-" + (state.issue?.rawValue ?? state.phase.rawValue)); return
            }
            let source = try ConversationParser.parse(Data(contentsOf: result.url))
            guard source.conversations.first?.messages.map(\.id) == (0..<660).map({ String($0) }) else {
                mark("failed-order"); return
            }
            mark("passed")
        } catch { mark("failed-" + ((error as? ExportFailure)?.rawValue ?? "other")) }
    }
}
#endif
