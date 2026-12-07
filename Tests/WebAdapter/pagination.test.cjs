const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const script = fs.readFileSync('App/Browser/ConversationCapture.swift','utf8').split('#"""')[1].split('"""#')[0];
const ID='12345678-1234-1234-1234-123456789abc';
const base='https://chatgpt.com/backend-api/conversations/'+ID;
const msg=id=>({id,author:{role:'user'},content:{parts:[id]}});
const page=(ids,previous,next,cursor)=>({id:ID,messages:ids.map(msg),page_info:{has_previous_page:previous,has_next_page:next,start_cursor:cursor}});
function env(replies){
  let calls=[];
  const window={fetch:async(input,init)=>{
    const req=new Request(input,init);
    calls.push(req);
    const data=replies.shift();
    if(!data)throw Error('unexpected request');
    return new Response(JSON.stringify(data.body||data),{status:data.status||200,headers:{'content-type':'application/json'}});
  }};
  vm.runInNewContext(script,{window,location:{origin:'https://chatgpt.com',href:'https://chatgpt.com/c/'+ID,pathname:'/c/'+ID},
    URL,Request,Response,TextDecoder,AbortController,setTimeout,clearTimeout});
  return {window,calls,adapter:window.__gptExporterCapture};
}
async function begin(e){
  await e.window.fetch(base,{headers:{'X-Test-Context':'fixture'}});
  for(let i=0;i<30;i++){
    const result=e.adapter.start(ID);
    if(result.status!==0)return result;
    await new Promise(r=>setTimeout(r,10));
  }
  throw Error('capture did not settle');
}
test('three disjoint cursor-linked pages, chronological order, no requests before export step',async()=>{
 const e=env([page(['e','f'],true,false,'e'),page(['c','d'],true,true,'c'),page(['a','b'],false,true,'a')]);
 let r=await begin(e);assert.equal(r.status,206);assert.equal(e.calls.length,1);
 r=await e.adapter.step(ID);assert.equal(r.status,206);assert.equal(r.pages,2);
 r=await e.adapter.step(ID);assert.equal(r.status,200);assert.equal(r.pages,3);
 assert.deepEqual(JSON.parse(r.text).messages.map(x=>x.id),['a','b','c','d','e','f']);
 assert.equal(new URL(e.calls[1].url).searchParams.get('before'),'e');
 assert.equal(new URL(e.calls[2].url).searchParams.get('before'),'c');
 assert.equal(e.calls[1].headers.get('X-Test-Context'),'fixture');
});
test('identical overlap deduplicates',async()=>{
 const e=env([page(['b','c'],true,false,'b'),page(['a','b'],false,true,'a')]);
 await begin(e);const r=await e.adapter.step(ID);assert.equal(r.status,200);
 assert.deepEqual(JSON.parse(r.text).messages.map(x=>x.id),['a','b','c']);
});
test('authorization or rate limit does not retry',async()=>{
 for(const code of [401,403,429]){
  const e=env([page(['b'],true,false,'b'),{status:code,body:{}}]);
  await begin(e);const r=await e.adapter.step(ID);assert.equal(r.status,code);
  assert.equal(e.calls.length,2);assert.equal((await e.adapter.step(ID)).status,409);
 }
});
test('repeated cursor and no-progress page are rejected',async()=>{
 const e=env([page(['b'],true,false,'b'),page(['a'],true,true,'b')]);
 await begin(e);const r=await e.adapter.step(ID);assert.equal(r.status,422);
 assert.equal(e.calls.length,2);
 const f=env([page(['b'],true,false,'b'),page(['b'],false,true,'b')]);
 await begin(f);assert.equal((await f.adapter.step(ID)).status,422);
});
test('single complete page does not make another request',async()=>{
 const e=env([page(['a','b'],false,false,'a')]);const r=await begin(e);
 assert.equal(r.status,200);assert.equal(e.calls.length,1);
});
test('cancel prevents following page',async()=>{
 const e=env([page(['b'],true,false,'b')]);await begin(e);e.adapter.cancel();
 assert.equal((await e.adapter.step(ID)).status,409);assert.equal(e.calls.length,1);
});

test('preflight is read-only and unknown total stays unknown',async()=>{
 const e=env([page(['b','c'],true,false,'b')]);
 await begin(e);
 e.adapter.cancel();
 const p=e.adapter.preview(ID);
 assert.equal(p.status,200);assert.equal(p.count,2);assert.equal(p.totalPages,null);assert.equal(p.exact,false);
 assert.equal(e.calls.length,1);
 assert.equal((await e.adapter.step(ID)).status,409);
});
test('preflight confirms one complete page without fetching',async()=>{
 const e=env([page(['a','b'],false,false,'a')]);await begin(e);
 const p=e.adapter.preview(ID);assert.equal(p.totalPages,1);assert.equal(p.exact,true);assert.equal(e.calls.length,1);
});

test('explicit transient retry resumes validated pages without re-reading them',async()=>{
 const e=env([page(['e'],true,false,'e'),page(['c','d'],true,true,'c'),{status:503,body:{}},page(['a','b'],false,true,'a')]);
 await begin(e);assert.equal((await e.adapter.step(ID)).pages,2);
 const failure=await e.adapter.step(ID);assert.equal(failure.status,503);assert.equal(failure.pages,2);
 const resumed=e.adapter.start(ID,true);assert.equal(resumed.pages,2);assert.equal(resumed.status,206);
 const done=await e.adapter.step(ID);assert.equal(done.status,200);
 assert.deepEqual(JSON.parse(done.text).messages.map(x=>x.id),['a','b','c','d','e']);
 assert.equal(e.calls.length,4);
});
test('rate limit discards checkpoint and does not automatically retry',async()=>{
 const e=env([page(['e'],true,false,'e'),page(['c'],true,true,'c'),{status:429,body:{}}]);
 await begin(e);await e.adapter.step(ID);assert.equal((await e.adapter.step(ID)).status,429);
 assert.equal(e.calls.length,3);
 assert.equal(e.adapter.start(ID,true).pages,1);
});
