import WebKit
import Foundation

// Capture only successful conversation responses that the site itself requests.
// Opt-in, top-frame, same-origin, memory-only; never reads or copies credentials.
enum ConversationCapture {
    static let script = """
    (() => {
      if (location.origin !== 'https://chatgpt.com' || window.__gptExporterCapture) return;
      const originalFetch = window.fetch;
      const limit = 100000000;
      let capturedID = '', pages = new Map(), size = 0, status = 0, observed = 0, overflow = false;
      let generation = 0;
      const reset = id => {
        capturedID = id; pages.clear(); size = 0; status = 0; observed = 0; overflow = false;
        generation++;
      };
      const routeID = () => location.pathname.match(/\\/c\\/([0-9a-f-]{36})(?:\\/|$)/i)?.[1]?.toLowerCase();
      function inspect(url, method) {
        try {
          const u = new URL(url, location.href);
          const m = u.pathname.match(/^\\/backend-api\\/conversations?\\/([0-9a-f-]{36})\\/?$/i);
          if (u.origin !== location.origin || method.toUpperCase() !== 'GET' || !m) return null;
          return m[1].toLowerCase();
        } catch { return null; }
      }
      function observe(id, response) {
        if (capturedID !== id) reset(id);
        status = response.status; observed++;
        const epoch = generation;
        if (!response.ok) return;
        const contentType = response.headers.get('content-type') || '';
        if (!contentType.includes('json')) return;
        const length = Number(response.headers.get('content-length') || 0);
        if (length > limit) { overflow = true; return; }
        let clone;
        try { clone = response.clone(); } catch { return; }
        // Stream the clone; bound memory even when content-length is missing.
        (async () => {
          if (!clone.body) return;
          const reader = clone.body.getReader();
          let total = 0, text = '';
          const decoder = new TextDecoder();
          try {
            while (true) {
              const {done, value} = await reader.read();
              if (done) break;
              total += value.byteLength;
              if (generation !== epoch || total > limit) {
                if (generation === epoch) overflow = true;
                await reader.cancel(); return;
              }
              text += decoder.decode(value, {stream:true});
            }
            text += decoder.decode();
            if (generation !== epoch) return;
            let data;
            try { data = JSON.parse(text); } catch { return; }
            const recordID = String(data.conversation_id || data.id || id).toLowerCase();
            if (recordID !== id) return;
            if (data.mapping && typeof data.current_node === 'string') {
              pages.clear(); size = text.length;
              pages.set('tree', {text, data}); return;
            }
            if (!Array.isArray(data.messages) || !data.page_info) return;
            const p = data.page_info;
            if (typeof p.has_previous_page !== 'boolean' || typeof p.has_next_page !== 'boolean') return;
            const firstID = data.messages[0]?.id || data.messages[0]?.message?.id || '';
            const lastID = data.messages[data.messages.length-1]?.id || data.messages[data.messages.length-1]?.message?.id || '';
            const key = JSON.stringify([p.start_cursor || '', p.end_cursor || '', firstID, lastID, p.has_previous_page, p.has_next_page]);
            const previous = pages.get(key);
            const newSize = size - (previous?.text.length || 0) + text.length;
            if (newSize > limit || pages.size >= 300) { overflow = true; return; }
            pages.set(key, {text, data}); size = newSize;
          } catch { /* Never affect the website's own response. */ }
        })();
      }
      window.fetch = function(input, init) {
        const url = typeof input === 'string' || input instanceof URL ? String(input) : input?.url;
        const method = init?.method || input?.method || 'GET';
        const id = inspect(url, method);
        return originalFetch.apply(this, arguments).then(response => {
          if (id) { try { observe(id, response); } catch {} }
          return response;
        });
      };
      // No raw headers, auth objects, URLs or identifiers are returned to diagnostics.
      Object.defineProperty(window, '__gptExporterCapture', { value: {
        snapshot(id) {
          id = id.toLowerCase();
          if (routeID() !== id || capturedID !== id)
            return {status: 0, observed, pages: 0};
          if (overflow) return {status: 413, observed, pages: pages.size};
          if (pages.has('tree')) return {status: 200, observed, pages: pages.size, text: pages.get('tree').text};
          const records = [...pages.values()].map(x => x.data);
          // Only accept a single response whose pagination proves both ends.
          // A collection of disjoint partial pages is not evidence of completeness.
          const complete = records.find(x => x.page_info.has_previous_page === false && x.page_info.has_next_page === false);
          if (complete) return {status: 200, observed, pages: pages.size, text: JSON.stringify(complete)};
          if (records.length) return {status: 206, observed, pages: pages.size, text: JSON.stringify({exporter_page_bundle: 1, conversation_id: id, pages: records})};
          return {status, observed, pages: 0};
        },
        clear() { reset(''); }
      }, configurable: false });
    })();
    """
    static func install(on controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }
}
