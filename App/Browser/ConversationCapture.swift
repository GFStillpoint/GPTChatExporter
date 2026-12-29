import WebKit
import Foundation

// Experimental web source. Only invoked for explicitly enabled, authorized
// export of the conversation currently open in the WebKit page.
enum ConversationCapture {
    static let script = #"""
(() => {
  'use strict';
  if (location.origin !== 'https://chatgpt.com' || window.__gptExporterCapture) return;
  const nativeFetch = window.fetch;
  const LIMIT = 100000000, MAX_PAGES = 300;
  const routeID = () => location.pathname.match(/\/c\/([0-9a-f-]{36})(?:\/|$)/i)?.[1]?.toLowerCase();
  let current = null, job = null, serial = 0, controller = null;
  let checkpointTimer = null;
  const idOf = m => m?.id || m?.message?.id;
  const isTree = data => data?.mapping && typeof data.current_node === 'string';
  const isFlat = data => Array.isArray(data?.messages) &&
    typeof data?.page_info?.has_previous_page === 'boolean' &&
    typeof data?.page_info?.has_next_page === 'boolean';
  const matches = (data,id) => {
    const declared = data?.conversation_id || data?.id;
    return !declared || String(declared).toLowerCase() === id;
  };
  const inspect = (url, method) => {
    try {
      const u = new URL(url,location.href);
      const m = u.pathname.match(/^\/backend-api\/conversations?\/([0-9a-f-]{36})(?:\/messages)?\/?$/i);
      if (u.origin !== location.origin || method.toUpperCase() !== 'GET' || !m) return null;
      return {url:u,id:m[1].toLowerCase(),older:u.searchParams.has('before') || u.searchParams.has('after')};
    } catch { return null; }
  };
  async function read(response, cap) {
    if (!response.body || Number(response.headers.get('content-length') || 0) > cap) throw 413;
    if (!(response.headers.get('content-type') || '').toLowerCase().includes('json')) throw 422;
    const reader = response.body.getReader(), decoder = new TextDecoder();
    let size = 0, text = '';
    try {
      while (true) {
        const {done,value} = await reader.read();
        if (done) break;
        size += value.byteLength;
        if (size > cap) throw 413;
        text += decoder.decode(value,{stream:true});
      }
      text += decoder.decode();
      try { return {data:JSON.parse(text),size}; } catch { throw 422; }
    } catch (e) {
      try { await reader.cancel(); } catch {}
      throw e;
    } finally { reader.releaseLock(); }
  }
  function stop() {
    clearTimeout(checkpointTimer); checkpointTimer = null;
    if (controller) controller.abort();
    controller = null; job = null;
  }
  function status(code, count=0, pages=0) { return {status:code,count,pages}; }
  function pageIDs(data) {
    const ids = data.messages.map(idOf);
    if (!ids.length || ids.some(x => typeof x !== 'string' || !x.length) || new Set(ids).size !== ids.length) throw 422;
    return ids;
  }
  function signature(v) {
    if (v === null || typeof v !== 'object') return JSON.stringify(v);
    if (Array.isArray(v)) return '['+v.map(signature).join(',')+']';
    return '{'+Object.keys(v).sort().map(k=>JSON.stringify(k)+':'+signature(v[k])).join(',')+'}';
  }
  // A batch contains only the new rows. Never build a second whole-conversation
  // array or stringify the complete history across the WebKit boundary.
  function deliver(active, index) {
    const chunk = active.chunks[index];
    const {title,create_time,update_time} = active.first;
    const record = {id:active.id,title,create_time,update_time,messages:chunk.messages};
    const done = index + 1 === active.pages && !active.previous;
    const result = {status:done?200:206, pages:index+1, count:chunk.count,
      text:JSON.stringify(record), cached:index+1 < active.pages, tree:false};
    if (done) stop();
    return result;
  }
  function boundary(active, messages) {
    const ids=pageIDs({messages});
    const firstKnown=ids.findIndex(key=>active.ids.has(key));
    if(firstKnown===-1) return messages;
    if(firstKnown===0) throw 422;
    // The duplicate suffix must exactly equal the beginning of the received
    // history, including order and payload. It may span several earlier batches.
    let offset=firstKnown;
    for(let k=active.chunks.length-1;k>=0 && offset<messages.length;k--){
      for(const known of active.chunks[k].messages){
        if(offset===messages.length) break;
        if(ids[offset]!==idOf(known) || signature(known)!==signature(messages[offset])) throw 422;
        offset++;
      }
    }
    if(offset!==messages.length)throw 422;
    return messages.slice(0,firstKnown);
  }
  function sentMessage(url, method) {
    if (method.toUpperCase() !== 'POST') return false;
    try {
      const u = new URL(url,location.href);
      return u.origin === location.origin && /^\/backend-api\/(?:f\/)?conversation\/?$/.test(u.pathname);
    } catch { return false; }
  }
  const generating = () => typeof document !== 'undefined' && !!document.querySelector('[data-testid="stop-button"]');
  // Observe only ordinary, successful, top-frame conversation detail reads.
  // The Request template remains inside this page; no individual credential is
  // extracted, returned through the bridge, stored on disk or logged.
  window.fetch = function(input,init) {
    const url = typeof input === 'string' || input instanceof URL ? String(input) : input?.url;
    const method = init?.method || input?.method || 'GET';
    if (sentMessage(url,method) && routeID()) {
      // Invalidate only. Never inspect a message submission or its body.
      ++serial; stop(); current={id:routeID(),code:412};
    }
    const match = inspect(url,method);
    let ticket, template;
    if (match && !match.older && !match.url.pathname.endsWith('/messages')) {
      ticket = ++serial;
      stop(); current = null;
      try {
        template = new Request(input instanceof Request ? input : new URL(url,location.href),init);
      } catch {}
    }
    return nativeFetch.apply(this,arguments).then(response=>{
      if (!template || ticket !== serial) return response;
      if (!response.ok) {
        current={id:match.id,code:response.status};
        return response;
      }
      try {
        const clone = response.clone();
        read(clone,LIMIT).then(({data,size})=>{
          if (ticket !== serial || !matches(data,match.id)) return;
          if (isTree(data) || (isFlat(data) && data.page_info.has_next_page === false)) {
            current={id:match.id,code:200,data,size,template};
          } else current={id:match.id,code:206};
        }).catch(e=>{if(ticket===serial)current={id:match.id,code:typeof e==='number'?e:422};});
      } catch {}
      return response;
    });
  };
  Object.defineProperty(window,'__gptExporterCapture',{value:{
    // Read only metadata from the already observed response; no requests.
    preview(id) {
      id=id.toLowerCase();
      if(routeID()!==id) return status(409);
      if(!current || current.id!==id) return status(0);
      if(current.code!==200) return status(current.code);
      if (generating()) return status(412);
      const data=current.data, tree=isTree(data);
      const single=tree || data.page_info.has_previous_page===false;
      const reported=data.page_info?.total_pages;
      return {status:200,revision:serial,pages:1,count:tree?Object.keys(data.mapping).length:data.messages.length,
        totalPages:single?1:(Number.isSafeInteger(reported)&&reported>1?reported:null),
        exact:single,title:typeof data.title==='string'?data.title:''};
    },
    valid(id,revision) {
      return revision===serial && current?.id===id.toLowerCase() && current.code===200 &&
        routeID()===current.id && !generating();
    },
    start(id, resume=false, revision=serial) {
      id=id.toLowerCase();
      if(revision!==serial || generating())return status(412);
      if(resume && job && job.id===id && routeID()===id && job.ticket===serial &&
         job.pausedAt && Date.now()-job.pausedAt < 120000) {
        clearTimeout(checkpointTimer); checkpointTimer=null;
        job.pausedAt=0; job.replay=1;
        return deliver(job,0);
      }
      stop();
      if(routeID()!==id) return status(409);
      if(!current || current.id!==id) return status(0);
      if(current.code!==200) return status(current.code);
      const data=current.data;
      if(isTree(data)) return {status:200,pages:1,count:Object.keys(data.mapping).length,tree:true,text:JSON.stringify(data)};
      try {
        const ids=pageIDs(data);
        job={id,first:data,chunks:[{messages:data.messages,count:ids.length}],count:ids.length,pausedAt:0,ids:new Set(ids),
          cursor:data.page_info.start_cursor,previous:data.page_info.has_previous_page,
          seen:new Set(),pages:1,bytes:current.size,template:current.template,ticket:serial};
        return deliver(job,0);
      } catch(e) { stop(); return status(typeof e==='number'?e:422); }
    },
    async step(id) {
      id=id.toLowerCase();
      if(!job || job.pausedAt || job.id!==id || routeID()!==id || job.ticket!==serial){stop();return status(409);}
      const active=job;
      if(generating()){stop();return status(412);}
      if(active.replay && active.replay<active.pages)return deliver(active,active.replay++);
      active.replay=0;
      if(active.pages>=MAX_PAGES || active.bytes>=LIMIT){stop();return status(413);}
      const cursor=active.cursor;
      if(typeof cursor!=='string'||!cursor.length||active.seen.has(cursor)){stop();return status(422);}
      active.seen.add(cursor);
      const url=new URL(active.template.url);
      if(url.origin!==location.origin || inspect(url.href,'GET')?.id!==id){stop();return status(403);}
      url.searchParams.delete('after');url.searchParams.set('before',cursor);
      // Same origin, same conversation, read-only. Refuse redirects and stop on
      // authorization/rate-limit responses. No alternate authentication path.
      const ac=new AbortController();controller=ac;
      const timer=setTimeout(()=>ac.abort(),20000);
      try {
        const response=await nativeFetch.call(window,new Request(url,{
          method:'GET',headers:active.template.headers,credentials:active.template.credentials,
          mode:'same-origin',redirect:'error',cache:'no-store',signal:ac.signal
        }));
        if(job!==active||routeID()!==id||active.ticket!==serial)throw 409;
        if(!response.ok)throw response.status;
        const {data,size}=await read(response,LIMIT-active.bytes);
        if(job!==active||routeID()!==id||active.ticket!==serial)throw 409;
        if(!matches(data,id)||!isFlat(data)||data.page_info.has_next_page!==true)throw 422;
        const additions=boundary(active,data.messages);
        for(const message of additions)active.ids.add(idOf(message));
        active.count+=additions.length;
        active.chunks.push({messages:additions,count:active.count});
        active.pages++;active.bytes+=size;
        active.previous=data.page_info.has_previous_page;active.cursor=data.page_info.start_cursor;
        if(active.previous && (typeof active.cursor!=='string'||!active.cursor.length||active.seen.has(active.cursor)))throw 422;
        return deliver(active,active.pages-1);
      } catch(e){
        const code=typeof e==='number'?e: (ac.signal.aborted?408:0);
        const result=status(code,active.count,active.pages);
        // Keep only already validated pages after a transient timeout or 5xx.
        // No automatic retry; authorization and rate-limit errors discard the checkpoint.
        if(job===active && routeID()===id && active.ticket===serial &&
           (code===408 || (code>=500 && code<=599))) {
          active.seen.delete(cursor); active.pausedAt=Date.now();
          checkpointTimer=setTimeout(()=>{if(job===active && active.pausedAt)stop();},120000);
          checkpointTimer?.unref?.();
        } else if(job===active) stop();
        return result;
      } finally {clearTimeout(timer);if(controller===ac)controller=null;}
    },
    cancel(){stop();},
    clear(){stop();current=null;serial++;}
  },configurable:false});
})();
"""#
    static func install(on controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }
}
