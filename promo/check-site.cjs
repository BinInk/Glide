// Default to local assets. Opt into the anonymous Pages checks with --public.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const http = require('node:http');
const { pathToFileURL } = require('node:url');
const site = path.resolve(__dirname, '../website');
const types = {'.webp':'image/webp','.css':'text/css','.js':'text/javascript','.html':'text/html','.mp4':'video/mp4',
  '.jpg':'image/jpeg','.svg':'image/svg+xml','.png':'image/png','.vtt':'text/vtt'};
const server = http.createServer((req,res) => {
  const pathname = new URL(req.url, 'http://127.0.0.1').pathname;
  const name = pathname === '/Glide/' ? 'index.html' : pathname.replace(/^\/Glide\//, '');
  const file = path.resolve(site, name);
  const type = types[path.extname(file)];
  if (!req.url.startsWith('/Glide/') || !file.startsWith(site + path.sep) || !type || !fs.existsSync(file)) {
    res.writeHead(404).end();
    return;
  }
  const size = fs.statSync(file).size;
  const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range || '');
  const start = range ? Number(range[1]) : 0;
  const end = range && range[2] ? Math.min(size-1, Number(range[2])) : size-1;
  const headers = {'Content-Type':type,'Content-Length':end-start+1,'Accept-Ranges':'bytes'};
  if (range) headers['Content-Range']='bytes '+start+'-'+end+'/'+size;
  res.writeHead(range ? 206 : 200,headers);
  const read = fs.createReadStream(file,{start,end});
  res.on('close', () => read.destroy());
  read.pipe(res);
});
async function run() {
  const source = fs.readFileSync(path.join(site,'site.js'),'utf8');
  const vtt = fs.readFileSync(path.join(site,'media/zh.vtt'),'utf8');
  assert.ok(source.includes(vtt),'Offline captions and media/zh.vtt must match');
  const film = fs.readFileSync(path.join(__dirname, 'Film.swift'), 'utf8');
  assert.ok(film.includes('github.com/BinInk/Glide'), 'Check the rendered end card before publishing');
  const browser = await chromium.launch({headless:true,channel:'chrome',args:['--mute-audio']});
  try {
    const published = process.argv.includes('--public');
    if(!published) await new Promise(resolve => server.listen(0,'127.0.0.1',resolve));
    const url = published ? 'https://binink.github.io/Glide/' : 'http://127.0.0.1:' + server.address().port + '/Glide/';
    const hasLocal = fs.existsSync(path.join(site,'../build/Glide-0.13.0.png'));
    const local = pathToFileURL(path.join(site,'index.html')).href+(hasLocal?'?local=1':'');
    for (const [width,height,dark,file] of [[1440,930,false,false],[390,844,false,false],
      [1024,768,true,false],[768,960,true,false],[320,690,true,false],[1280,800,false,true]]) {
      if(published && ![1440,390,1024].includes(width))continue;
      const page = await browser.newPage({viewport:{width,height},colorScheme:dark ? 'dark' : 'light',
        reducedMotion: dark ? 'reduce' : 'no-preference'});
      page.setDefaultTimeout(published ? 35000 : 8000);
      const errors = [];
      const movies = new Set();
      page.on('pageerror',error => errors.push(error.message));
      page.on('console',message=>{if (message.type()==='error') errors.push(message.text());});
      page.on('response',res=>{if(res.status()>=400)errors.push(res.status()+' '+res.url());});
      page.on('request',req=>{
        if (req.url().includes('.mp4')) movies.add(path.basename(req.url()));
        if(!req.url().startsWith('blob:') && !req.url().startsWith(file?'file://':url)) errors.push('external request: '+req.url());
      });
      await page.addInitScript(()=>{
        // Never access or change a system clipboard in a test run.
        Object.defineProperty(navigator,'clipboard',{value:{writeText:async s=>{window.saved=s}}});
      });
      const response=await page.goto(file?local:url);
      if(published) assert.equal(response.status(),200,'Public homepage status');
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width);
      assert.deepEqual(await page.locator('.shortcuts dd').allTextContents(),['⇧⌘X','⇧⌘V','⇧⌘L']);
      assert.equal(movies.size,0,'No eager movie requests');
      await page.waitForFunction(()=>document.querySelector('#pad').width>300);
      const preview = async tag=>{
        if(process.env.GLIDE_PREVIEW_DIR && [1440,390,320,1024,1280].includes(width)){
          await page.waitForTimeout(345);
          await page.screenshot({path:path.join(process.env.GLIDE_PREVIEW_DIR,tag+'-'+width+'.png')});
        }
      };
      const dmgURL='https://github.com/BinInk/Glide/releases/download/v0.13.0/Glide-0.13.0-arm64.dmg';
      if(!file || !hasLocal) {
        assert.deepEqual(await page.locator('.get-app').evaluateAll(links=>links.map(a=>a.href)),[dmgURL,dmgURL]);
        assert.equal(await page.locator('.versions a').first().getAttribute('href'),dmgURL+'.sha256');
        assert.ok((await page.innerText('.trust')).includes('公证'));
      }
      const entryMotion=await page.locator('.keyfaces i').evaluateAll(nodes=>nodes.map(n=>getComputedStyle(n).animationName));
      assert.deepEqual(entryMotion,Array(6).fill(dark?'none':'seat'));
      await page.evaluate(()=>Promise.all(document.getAnimations().filter(a=>a.animationName==='seat').map(a=>a.finished)));
      await preview('front');
      await page.locator('[data-jump=shot]').hover();
      await page.waitForTimeout(350);
      assert.equal(await page.locator('.keyboard-art').evaluate(el=>el.style.getPropertyValue('--ry')!==''),!dark);
      await page.mouse.move(1,1);
      if(width===1440 && process.env.GLIDE_PREVIEW_DIR){
        await page.screenshot({fullPage:true,path:path.join(process.env.GLIDE_PREVIEW_DIR,'site-long.png')});
      }
      const extURL='https://github.com/BinInk/Glide/releases/download/v0.13.0/GlideTranslate-0.13.0.zip';
      assert.deepEqual(await page.locator('.extension-link').evaluateAll(nodes=>nodes.map(n=>n.href)),[extURL]);
      assert.equal(await page.getAttribute('.native-first','href'),'#get');
      assert.ok((await page.innerText('.reading-copy')).includes('不用装插件'));
      assert.equal(await page.getAttribute('#extension-sha','href'),extURL+'.sha256');
      await page.click('.try-link');
      await page.waitForFunction(()=>Math.abs(document.getElementById('translate').getBoundingClientRect().top-10)<2);
      assert.equal(await page.textContent('#meaning'),'东码头');
      if(process.env.GLIDE_PREVIEW_DIR)await page.locator('#translate').screenshot({path:path.join(process.env.GLIDE_PREVIEW_DIR,'translation-'+width+'.png')});
      await page.click('#next-word');assert.equal(await page.textContent('#picked'),'at');
      await page.click('#prior-word');assert.equal(await page.textContent('#meaning'),'码头');
      const words=page.locator('#passage .english span');
      await words.nth(12).click();assert.equal(await page.textContent('#meaning'),'路线');
      await page.click('#copy-meaning');assert.equal(await page.evaluate(()=>window.saved),'路线');
      if(width>=1024){
        await page.locator("#translate").evaluate(el=>el.scrollIntoView({behavior:"instant",block:"start"}));
        const a=await words.nth(8).boundingBox(),b=await words.nth(9).boundingBox();
        await page.mouse.move(a.x+2,a.y+a.height/2);await page.mouse.down();
        await page.mouse.move(b.x+b.width-4,b.y+b.height/2,{steps:15});await page.mouse.up();
        assert.equal(await page.textContent('#meaning'),'周六早上');
      }
      for(const mode of ['both','only','original','word']){
        await page.click('#read-switch [data-view='+mode+']');
        assert.equal(await page.locator('.english').first().isVisible(),mode!=='only');
        assert.equal(await page.locator('.chinese').first().isVisible(),['both','only'].includes(mode));
      }
      await page.click('#try-own');
      assert(await page.locator('#local-try').isVisible());
      if(await page.locator('#try-input').isEnabled()){
        await page.fill('#try-input','Close without saving this test.');
        await page.selectOption('#try-to','en');
        assert(await page.locator('#begin-try').isDisabled());
      }
      await page.keyboard.press('Escape');
      await page.waitForFunction(()=>!document.querySelector('#local-try').open&&!document.querySelector('#try-input').value);
      await page.click('#copy-extensions');
      assert.equal(await page.evaluate(()=>window.saved),'chrome://extensions');
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width);
      assert.equal(await page.locator('[data-scene]').count(),4);
      await page.locator('.keyboard img').evaluate(img=>img.decode());
      for(const name of ['clip','jot','shot']){
        await page.evaluate(()=>window.scrollTo({top:0,behavior:'instant'}));
        await page.locator('[data-jump='+name+']').click();
        await page.waitForFunction(()=>Math.abs(document.getElementById('demo').getBoundingClientRect().top-10)<2);
        assert.equal(await page.locator('[data-scene='+name+']').getAttribute('aria-pressed'),'true');
        assert.equal(await page.locator('[data-page='+name+']').isVisible(),true);
      }
      await page.locator('#pad').scrollIntoViewIfNeeded();
      let pad = await page.locator('#pad').boundingBox();
      const gesture=async (x,y,X,Y)=>{
        await page.mouse.move(x,y);
        await page.mouse.down();
        await page.mouse.move(X,Y,{steps:7});
        await page.mouse.up();
      };
      const px=await page.locator('#pixels').innerText();
      await gesture(pad.x,pad.y,pad.x+25,pad.y+14);
      assert.notEqual(await page.innerText('#pixels'),px);
      pad=await page.locator('#pad').boundingBox();
      const draw=()=>gesture(pad.x+33,pad.y+21,pad.x+pad.width*.62,pad.y+pad.height*.65);
      assert.equal(await page.getAttribute('[data-mode=box]','aria-pressed'),'true');
      assert.match(await page.getAttribute('#pad','aria-label'),/默认拖动画矩形/);
      await draw();
      const pixels=()=>page.locator('#pad').evaluate(c=>c.toDataURL());
      const drawn=await pixels();
      await page.click('#color');
      const recolored=await pixels();
      assert.notEqual(recolored,drawn);
      await page.click('#weight');
      assert.notEqual(await pixels(),recolored);
      await page.click('#undo');
      assert.equal(await pixels(),recolored);
      await page.click('#undo');
      assert.equal(await pixels(),drawn);
      assert.equal(await page.isEnabled('#undo'),true);
      await page.click('#undo');
      assert.equal(await page.isEnabled('#undo'),false);
      if(width>=356)await page.click('#redo');
      else await draw();
      await page.click('[data-mode=text]');
      await page.locator('#pad').click({position:{x:29,y:44}});
      await page.fill('#labeltext','在这里集合');
      await page.locator('#labeltext').dispatchEvent('keydown',{key:'Enter',isComposing:true});
      assert.ok(await page.isVisible('#labeltext'));
      await page.keyboard.press('Enter');
      assert.ok(!await page.isVisible('#labeltext'));
      await page.click('[data-mode=mask]');
      await gesture(pad.x+52,pad.y+80,pad.x+127,pad.y+105);
      const [download]=await Promise.all([page.waitForEvent('download'),page.click('#save')]);
      assert.equal(download.suggestedFilename(),'Glide-湖上.png');
      const img=fs.readFileSync(await download.path());
      assert.equal(img.subarray(1,4).toString(),'PNG');
      assert.equal(img.readUint32BE(16)+' × '+img.readUint32BE(20),await page.innerText('#pixels'));
      await page.click('[data-scene=scroll]');
      await page.locator('#route').evaluate(el=>{el.scrollTop=el.scrollHeight});
      await page.waitForFunction(()=>document.querySelector('#length').textContent.includes('终点'));
      await preview('route');
      await page.click('#again');
      assert.ok(!(await page.innerText('#length')).includes('终点'));
      await page.click('[data-scene=clip]');
      await preview('clip');
      await page.fill('#find','帆船');
      await page.locator('#find').dispatchEvent('keydown',{key:'Enter',isComposing:true});
      assert.ok(!(await page.innerText('#result')).includes('已取回'));
      assert.equal(await page.locator('#items button').count(),1);
      await page.keyboard.press('Enter');
      assert.ok((await page.innerText('#result')).includes('帆船'));
      await page.fill('#find','没有这个词');assert.ok(await page.isDisabled('#pick'));
      await page.click('[data-scene=jot]');
      await page.fill('#note','周六码头集合');
      await page.keyboard.press('Enter');
      assert.ok((await page.innerText('#notes')).includes('周六码头集合'));
      await page.click('#notes .entry:first-child button:first-child');
      assert.equal(await page.locator('.entry.done').count(),1);
      await page.click('[data-kind=note]');
      await page.fill('#note','第二条速记');await page.keyboard.press('Enter');
      await preview('jot');
      await page.click('#reset');assert.equal(await page.locator('.entry').count(),1);
      await page.click('[data-scene=shot]');
      await page.click('.play');
      async function checkPlay(t) {
        await page.waitForFunction(t=>{
          const v=document.querySelector('video');
          return !v.paused && v.readyState>=2 && v.currentTime>t+.04 && v.currentTime<t+1.5;
        },t);
      }
      await checkPlay(0);
      const repo = 'https://github.com/BinInk/Glide';
      assert.equal(await page.getAttribute('a.repo','href'),repo);
      assert.ok((await page.textContent('#cmd')).includes(repo + '.git'));
      assert.equal(await page.getAttribute('.play time','datetime'),'PT48S');
      assert.equal(await page.locator('a[href^="https://github.com/"]').evaluateAll(
        (links,repo)=>links.every(a=>a.href===repo || a.href.startsWith(repo+'/')),repo),true);
      assert.deepEqual(await page.locator('[data-play]').evaluateAll(
        links=>links.map(a=>Number(a.dataset.play))),[0,0,0,0,6.75,13.5,19.5,26.25,33,39,33,39,6.75,13.5]);
      assert.equal(await page.locator('.scenes [data-play]').evaluateAll(
        links=>links.every(a=>a.hash==='#t='+a.dataset.play)),true);
      assert.equal(await page.evaluate(()=>document.querySelector('video').videoWidth),width<=610?1080:1920);
      assert.equal(await page.evaluate(()=>Math.round(document.querySelector('video').duration)),48);
      {
        await page.evaluate(()=>{document.querySelector('video').textTracks[0].mode='showing';});
        await page.waitForFunction(()=>document.querySelector('video').textTracks[0].cues?.length===15);
      }
      for(const pos of [0,6.75,13.5,19.5,26.25,33,39]) {
        await page.click('[data-cue="'+pos+'"]');
        await checkPlay(pos);
        await page.waitForFunction(t=>{
          const cues=document.querySelector('video').textTracks[0].activeCues;
          return cues && cues.length===1 && Math.abs(cues[0].startTime-t)<0.01;
        },pos);
      }
      if (process.env.GLIDE_PREVIEW_DIR) {
        await page.waitForTimeout(750);
        await page.screenshot({path:path.join(process.env.GLIDE_PREVIEW_DIR,'film-'+width+'.png')});
      }
      await page.evaluate(()=>{document.querySelector('video').currentTime=46.25;});
      await checkPlay(46.25);
      await page.waitForFunction(()=>document.querySelector('video').textTracks[0]
        .activeCues?.[0]?.text.includes('github.com/BinInk/Glide'));
      await page.keyboard.press('Escape');
      await page.waitForFunction(()=>!document.querySelector('#film').open && document.querySelector('video').paused);
      assert.equal(await page.evaluate(()=>document.activeElement.className.includes('play')),true);
      for (const picture of ['scroll','paste','quick','today','ink']) {
        await page.click('[data-picture='+picture+'] summary');
        await page.locator('#shot').evaluate(img=>img.decode());
        const src = await page.getAttribute('#shot','src');
        assert.equal(src,'media/'+((dark && picture==='quick')?'night':picture)+'.png');
        assert.equal(await page.getAttribute('#zoom','href'),src);
        assert.equal(await page.locator('.scenes [open]').count(),1);
      }
      for(const [name,start] of [['会议',19.5],['新建文件',26.25]]){
        await page.click('.cue-list a[data-play="'+start+'"]');
        await checkPlay(start);
        await page.click('.close');
      }
      await page.click('.scenes [data-picture=ink] a');
      await checkPlay(33);
      await page.click('.close');
      if(!file)assert.equal(await page.isVisible('#download'),false);
      if(file && hasLocal) {
        assert.equal(await page.isVisible('#download'),true);
        const [dmg] = await Promise.all([page.waitForEvent('download'),page.click('#download')]);
        assert.equal(dmg.suggestedFilename(),'Glide-0.13.0.dmg');
        const bytes=fs.readFileSync(await dmg.path());
        assert.ok(bytes.equals(fs.readFileSync(path.join(site,'../build/Glide-0.13.0.dmg'))));
        const [checksum]=await Promise.all([page.waitForEvent('popup'),page.click('#digest')]);
        await checksum.waitForLoadState('domcontentloaded');
        assert.equal((await checksum.innerText('body')).trim().split(/\s+/)[0],
                     require('node:crypto').createHash('sha256').update(bytes).digest('hex'));
        await checksum.close();
      }
      if(file){

        await page.locator('.install').scrollIntoViewIfNeeded();
        await preview('install');
      }
      await page.click('.build summary');
      await page.click('#copybtn');
      assert.equal(await page.evaluate(()=>window.saved),await page.textContent('#cmd'));
      await page.click('#media summary');
      assert.equal(await page.locator('#media a[download]').count(),3);
      assert.deepEqual(await page.locator('#media a[download]').evaluateAll(links=>links.map(a=>a.getAttribute('href'))),
        await page.locator('video').evaluate(v=>[v.dataset.landscape,v.dataset.portrait,v.getAttribute('poster')]));
      assert.equal(await page.locator('video').evaluate(v=>v.currentSrc),
        await page.locator('#media a[download]').nth(width<=610?1:0).evaluate(a=>a.href));
      assert.equal(movies.size,1);
      assert.deepEqual(errors,[]);
      console.log('PASS',width+'x'+height,dark?'dark/reduced':'light',file?'file':'/Glide/',[...movies][0]);
      await page.close();
    }
  } finally {
    if(server.listening)server.close();
    await browser.close();
  }
}
run().catch(error=>{console.error(error);process.exitCode=1});
