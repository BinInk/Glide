// Smoke-test the real MV3 popup and reader in an isolated Chrome for Testing profile.
// A loopback-only host grant replaces clicking Chrome's toolbar, not the page API.
// A deterministic translation fixture exercises late replies and DOM restoration.
const {chromium}=require('playwright');
const fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const http=require('node:http'),assert=require('node:assert/strict');
const source=path.join(__dirname,'GlideTranslate');
const html='<!doctype html><html lang=en><title>Glide</title><body><article><h1>Reading locally</h1><p id="intro">Welcome to the <a href="#ok">old town</a>.</p><p id="sentence">Check the <a href="#route">route</a> before you leave.</p><p id="next">The meeting starts tomorrow.</p><p id="duplicate">The meeting starts tomorrow.</p><p id="skip" translate="no">Keep this text.</p><pre><code>do not translate this</code></pre><div contenteditable="true">Do not read this</div><input type="password" value="secret"><div style="height:2500px"></div><p id="late">The last paragraph.</p></article></body></html>';
const mock='globalThis.Translator=class{static async availability({sourceLanguage}){return sourceLanguage==="fr"?"downloadable":"available"}static async create(){return new this()}async translate(s){await new Promise(r=>setTimeout(r,35));if(s==="route")return "路线";if(s==="Check the route before you leave.")return "离开前检查路线。";return "译·"+s}destroy(){}};\n';
async function run(url,fixture){
  const temp=fs.mkdtempSync(path.join(os.tmpdir(),'glide-browser-')),ext=path.join(temp,'extension');
  fs.cpSync(source,ext,{recursive:true});
  const manifest=JSON.parse(fs.readFileSync(path.join(ext,'manifest.json')));
  assert.deepEqual(manifest.permissions,['activeTab','scripting','storage']);
  assert(!manifest.content_scripts && !manifest.host_permissions);
  manifest.host_permissions=['http://127.0.0.1/*'];
  fs.writeFileSync(path.join(ext,'manifest.json'),JSON.stringify(manifest));
  if(fixture)fs.writeFileSync(path.join(ext,'reader.js'),mock+fs.readFileSync(path.join(ext,'reader.js'),'utf8'));
  const ctx=await chromium.launchPersistentContext(path.join(temp,'profile'),{
    channel:'chromium',headless:true,args:['--disable-extensions-except='+ext,'--load-extension='+ext]
  });
  try {
    ctx.setDefaultTimeout(6500);
    const worker=ctx.serviceWorkers()[0]||await ctx.waitForEvent('serviceworker');
    const id=new URL(worker.url()).hostname;
    const p=await ctx.newPage(),menu=await ctx.newPage();
    const logs=[];
    for(const x of [p,menu])x.on('pageerror',e=>logs.push(e.message));
    await p.goto(url);
    await menu.goto('chrome-extension://'+id+'/menu.html');
    await p.bringToFront();
    async function open(){
      await menu.reload();await menu.waitForFunction(()=>!document.getElementById('action').disabled);
    }
    await open();
    const before=await p.locator('article').innerHTML();
    const status=()=>menu.locator('#status').textContent();
    const click=target=>menu.locator(target).click();
    const line='[data-glide-local]';
    await click('#action');
    if(!fixture){
      await menu.waitForFunction(()=>/语言|本机翻译|翻译可见/.test(document.querySelector('#status').textContent));
      const text=await status();
      console.log('Real Chrome language availability:',text);
      assert(!text.includes('请切换')&&!text.includes('无法访问'));
      return;
    }
    await p.waitForSelector('#duplicate '+line);
    assert.equal(await p.locator('#intro '+line).count(),1);
    assert.equal(await p.locator('#late '+line).count(),0);
    assert.equal(await p.locator('#skip '+line+',pre '+line+',[contenteditable] '+line).count(),0);
    assert.equal(await p.locator('#intro a').textContent(),'old town');
    if(process.env.GLIDE_EXTENSION_PREVIEWS){
      const folder=process.env.GLIDE_EXTENSION_PREVIEWS;
      fs.mkdirSync(folder,{recursive:true});
      for(const colorScheme of ['light','dark']){
        await menu.emulateMedia({colorScheme});
        await menu.locator('body').screenshot({path:path.join(folder,colorScheme+'.png')});
      }
    }
    await p.locator('#late').scrollIntoViewIfNeeded();await p.waitForSelector('#late '+line);
    await p.evaluate(()=>window.scrollTo(0,0));
    await click('#action');
    await p.waitForFunction(()=>document.querySelectorAll('[data-glide-local]').length===0);
    assert.equal(await p.locator('article').innerHTML(),before);
    await click('#only');await click('#action');
    await p.waitForFunction(()=>document.querySelector('a').textContent==='译·old town');
    await p.waitForFunction(()=>document.querySelector('#sentence').textContent==='离开前检查路线。');
    assert.equal(await p.locator('#sentence a').textContent(),'路线');
    await p.locator('#sentence a').click();assert.equal(new URL(p.url()).hash,'#route');
    await p.locator('#intro a').click();assert.equal(new URL(p.url()).hash,'#ok');
    await p.evaluate(()=>{
      document.querySelector('#next').firstChild.data='Fresh message';
      const p=document.createElement('p');p.id='new';p.textContent='New paragraph';document.querySelector('article').prepend(p)
    });
    await p.waitForFunction(()=>document.querySelector('#new').textContent==='译·New paragraph' && document.querySelector('#next').textContent==='译·Fresh message');
    await click('#action');
    await p.waitForFunction(()=>document.querySelector('#next').textContent==='Fresh message');
    assert.equal(await p.locator('#new').textContent(),'New paragraph');
    assert.equal(await p.locator('#intro a').textContent(),'old town');
    assert.equal(await p.locator('input').inputValue(),'secret');
    await click('#both');await click('#action');await click('#action');
    await p.waitForTimeout(260);
    assert.equal(await p.locator(line).count(),0);
    await menu.selectOption('#from','fr');await click('#action');
    await menu.waitForFunction(()=>document.querySelector('#status').textContent.includes('下载'));
    assert.equal(await menu.locator('#action').textContent(),'下载并翻译');
    await menu.evaluate(()=>{
      globalThis.Translator=class {
        static create({signal}) {
          return new Promise((_,reject)=>signal.addEventListener('abort',()=>reject(signal.reason)));
        }
      }
    });
    await click('#action');
    assert.equal(await menu.locator('#action').textContent(),'取消准备');
    await click('#action');
    await menu.waitForFunction(()=>document.querySelector('#status').textContent.includes('取消'));
    await menu.selectOption('#from','en');
    await click('#auto');
    await p.waitForSelector('#intro '+line);
    await p.reload();await p.waitForSelector('#intro '+line);
    await open();assert(await menu.isChecked('#auto'));
    await click('#auto');await menu.waitForFunction(()=>!document.querySelector('#auto').checked && !document.querySelector('#sites div'));
    assert.equal((await worker.evaluate(()=>chrome.scripting.getRegisteredContentScripts())).length,0);
    await p.reload();await p.waitForTimeout(300);assert.equal(await p.locator(line).count(),0);
    const saved=await worker.evaluate(()=>chrome.storage.local.get(null));
    assert(!Object.keys(saved).some(k=>k.startsWith('site:')));
    assert(!JSON.stringify(saved).includes('town'));
    assert.deepEqual(logs,[]);
    console.log('PASS Chrome popup, bilingual, lazy paragraphs, links, dynamic updates, stale replies, restore, language packs, per-site registration and removal');
  }catch(e){
    for(const p of ctx.pages())if(p.url().startsWith('chrome-extension:'))console.error((await p.locator('body').innerText()).slice(-290));
    throw e;
  }finally{await ctx.close();fs.rmSync(temp,{recursive:true,force:true})}
}
(async()=>{
  const srv=http.createServer((_,res)=>{res.setHeader('Content-Type','text/html; charset=utf-8');res.end(html)});
  await new Promise(resolve=>srv.listen(0,'127.0.0.1',resolve));
  const url='http://127.0.0.1:'+srv.address().port+'/';
  try {await run(url,false);await run(url,true)} finally {srv.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
