// Native Chromium input against local HTML only; no public chat submissions.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright-core');
const source=fs.readFileSync(path.join(__dirname,'../lib/services/official_composer_transport.dart'),'utf8').match(/static const submit = r'''([\s\S]*?)''';/)[1];
const layout=fs.readFileSync(path.join(__dirname,'../lib/services/official_danmaku_layout.dart'),'utf8').match(/static const install = r'''([\s\S]*?)''';/)[1];
const session=fs.readFileSync(path.join(__dirname,'../lib/services/official_danmaku_session.dart'),'utf8').match(/static const install = r'''([\s\S]*?)''';/)[1];
(async()=>{
 const browser=await chromium.launch({headless:true,executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe'});
 try {
  for(const rich of [false,true]) {
   const page=await browser.newPage({viewport:{width:375,height:400}});
   await page.setContent((rich?'<div contenteditable="true">旧草稿</div>':'<textarea>旧草稿</textarea>')+'<button>发送</button>');
   let edits=0;
   const cdp=await page.context().newCDPSession(page);
   await page.exposeFunction('nativeInput',async args=>{
    if(args.action==='edit') {edits++;await cdp.send('Input.insertText',{text:'统一输入[微笑] 👋'});}
    else for(const type of ['mousePressed','mouseReleased']) await cdp.send('Input.dispatchMouseEvent',{type,x:args.x,y:args.y,button:'left',clickCount:1});
    return true;
   });
   await page.evaluate(()=>{
    const input=document.querySelector('textarea,[contenteditable]'),button=document.querySelector('button');
    window.sends=[];
    button.onclick=event=>sends.push({trusted:event.isTrusted,text:input.value??input.textContent});
    window.editorReady=false;setTimeout(()=>window.editorReady=true,150);
    window.__simpleLiveOfficialEditor={inspect:()=>({status:window.editorReady?'ready':'loading'}),composerInput:()=>input,composerButton:()=>button};
    window.flutter_inappwebview={callHandler:(_,args)=>window.nativeInput(args)};
   });
   const submit=()=>page.evaluate(source=>new (Object.getPrototypeOf(async function(){}).constructor)('text','handler',source)('统一输入[微笑] 👋','fixture'),source);
   assert.equal((await submit()).status,'submitted');
   assert.deepEqual(await page.evaluate(()=>sends),[{trusted:true,text:'统一输入[微笑] 👋'}]);
   await page.locator('button').evaluate(e=>e.disabled=true);
   assert.equal((await submit()).status,'rejected');
   assert.equal(await page.evaluate(()=>sends.length),1);
   await page.clock.install();
   await page.evaluate(()=>window.editorReady=false);
   const editsBefore=edits;
   const blocked=submit();
   await page.clock.fastForward(12100);
   assert.equal((await blocked).status,'not_ready');
   assert.equal(edits,editsBefore,'never edit a draft while the page is not ready');
   assert.equal(await page.evaluate(()=>sends.length),1,'readiness timeout must not submit');
   await page.close();
  }
  for (const [domBridge,svg] of [[false,false],[true,false],[false,true],[true,true]]) {
   const page=await browser.newPage();
   const room='23406469421', canonical='7540000000000000001';
   const origin='https://live.douyin.com';
   const send=svg?'<svg class="webcast-chatroom___send-btn" width="28" height="28"><rect width="28" height="28"/></svg>':'';
   await page.route(origin+'/'+room,r=>r.fulfill({contentType:'text/html',body:
    '<div data-e2e="chat-input"><textarea placeholder="回车键(enter)输入评论"></textarea><div><svg width="12" height="12"></svg></div><div id="switch"><svg width="12" height="12"></svg></div>'+send+'</div>'}));
   await page.route(origin+'/webcast/room/chat/**',r=>r.fulfill({contentType:'application/json',body:'{"status_code":0}'}));
   await page.goto(origin+'/'+room);
   const cdp=await page.context().newCDPSession(page);
   await page.exposeFunction('nativeInput',async args=>{
    if(args.action==='edit') await cdp.send('Input.insertText',{text:'直播测试'});
    else if(args.enter) {
     for(const type of ['keyDown','keyUp']) await cdp.send('Input.dispatchKeyEvent',{type,key:'Enter',code:'Enter',windowsVirtualKeyCode:13});
    } else {
     for(const type of ['mousePressed','mouseReleased']) await cdp.send('Input.dispatchMouseEvent',{type,x:args.x,y:args.y,button:'left',clickCount:1});
    }
    return true;
   });
   await page.evaluate(({layout,session,room,canonical,domBridge})=>{
    window.__simpleLiveWindowsDouyinHost = !domBridge;
    window.reports=[]; window.requests=0; window.wrongClicks=0;
    window.flutter_inappwebview={callHandler:(name,data)=>name==='fixture'
     ? window.nativeInput(data)
     : Promise.resolve(window.reports.push(data))};
    new Function('site','expectedRoomIds',session)('douyin',[domBridge?canonical:room]);
    new Function('site','expectedRoomIds',layout)('douyin',[room]);
    const input=document.querySelector('textarea');
    document.querySelector('#switch').onclick=()=>wrongClicks++;
    const send=()=>{
     requests++;
     const xhr=new XMLHttpRequest();
     xhr.open('GET','/webcast/room/chat/?'+new URLSearchParams({room_id:canonical,content:input.value}));
     xhr.send();
    };
    input.addEventListener('keydown',e=>{if(e.key==='Enter') send();});
    document.querySelector('.webcast-chatroom___send-btn')?.addEventListener('click',send);
   },{layout,session,room,canonical,domBridge});
   const submit=expectedRoomIds=>page.evaluate(({source,domBridge,expectedRoomIds,confirmationRoomIds})=>
    new (Object.getPrototypeOf(async function(){}).constructor)(
     'text','handler','useDomBridge','expectedRoomIds','confirmationRoomIds',source
    )('直播测试','fixture',domBridge,expectedRoomIds,confirmationRoomIds),
    {source,domBridge,expectedRoomIds,confirmationRoomIds:[canonical]});
   if (!domBridge) {
    assert.equal((await submit(['previous-room'])).status,'not_ready');
    assert.equal(await page.evaluate(()=>requests),0);
   }
   const result=await submit([room]);
   assert.equal(result.status,'submitted');
   assert.deepEqual(await page.evaluate(()=>[requests,wrongClicks]),[1,0],svg?'native SVG send control must submit once':'Enter-only editor must not click an unrelated icon');
   await page.waitForFunction(()=>reports.some(r=>r.status==='sent'));
   await page.close();
  }
  console.log('PASS native and Android DOM input, including Douyin Enter-only editor and GET acknowledgement');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
