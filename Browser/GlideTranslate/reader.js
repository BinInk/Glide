// Isolated world, top document only. No network calls or storage of page text.
(() => {
  'use strict';
  if(globalThis.__glideReader || window.top!==window)return;
  globalThis.__glideReader=true;
  const restricted='script,style,noscript,template,svg,math,iframe,object,canvas,video,audio,code,pre,kbd,samp,var,textarea,input,select,button,option,form,[contenteditable]:not([contenteditable="false"]),[role=textbox],[role=searchbox],[role=button],[role=combobox],[translate=no],.notranslate,[data-glide-local],[hidden],[aria-hidden=true]';
  const blocks='h1,h2,h3,h4,h5,h6,p,li,blockquote,figcaption,dd,dt,td,th,summary,caption,article,section,div,header,main,footer,aside,nav,body';
  let job=null, notice='', revision=0, touched=false, needsPack=false;
  function info(){
    return {running:!!job,note:notice,needsPack,...(job?{options:job.options}:{})};
  }
  function report(text){
    notice=text;
    chrome.runtime.sendMessage({kind:'glide-progress',...info()}).catch(()=>{});
  }
  function progress(j){
    if(j!==job)return;
    if(j.count)report('已翻译 '+j.count+' 段'+(j.errors?'，'+j.errors+' 段保留原文。':'，滚动时继续。'));
    else if(j.errors)report('部分内容无法翻译，已保留原文。');
    else report('未找到适合翻译的正文，请检查原文语言或继续滚动。');
  }
  function undo(j,root) {
    const state=j.records.get(root);
    if(!state)return;
    j.records.delete(root);
    state.extra?.remove();
    for(const {node,before,after} of state.changes){
      // The site may have already replaced a live price, message or headline.
      if(node.data===after)node.data=before;
    }
  }
  function stop(){
    revision++;
    if(job) {
      const old=job;
      job=null;
      old.observer?.disconnect();old.visible?.disconnect();
      clearTimeout(old.timer);old.cancel.abort();old.engine?.destroy();
      for(const root of old.records.keys())undo(old,root);
      old.cache.clear();old.queue.clear();old.tracked.clear();
    }
    notice='';needsPack=false;
    return info();
  }
  const group=node=>node.parentElement?.closest(blocks);
  // Avoid text boxes, code, identifiers and unrequested translations of the target language.
  function useful(text,from) {
    const s=text.trim();
    if(!s || /^(https?:\/\/|www\.|\S+@\S+\.\S+$)/i.test(s))return false;
    if(from.startsWith('zh'))return /\p{Script=Han}/u.test(s);
    const script={ja:/[\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Han}]/u,ko:/\p{Script=Hangul}/u,
      ru:/\p{Script=Cyrillic}/u,uk:/\p{Script=Cyrillic}/u,ar:/\p{Script=Arabic}/u,hi:/\p{Script=Devanagari}/u,th:/\p{Script=Thai}/u}[from];
    if(script)return script.test(s);
    const latin=s.match(/\p{Script=Latin}/gu)?.length||0;
    return latin>=2 && latin>=(s.match(/\p{Letter}/gu)?.length||0)/2;
  }
  function collect(root) {
    const entries=[];
    const w=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
    while(w.nextNode()) {
      const n=w.currentNode;
      if(n.data.trim() && group(n)===root && !n.parentElement.closest(restricted))entries.push({node:n,before:n.data});
    }
    return entries;
  }
  async function translate(j,input){
    const text=input.trim();
    if(!text || text.length>16000)return text;
    if(j.cache.has(text))return j.cache.get(text);
    const pieces=text.match(/[\s\S]{1,2000}(?:\s+|$)|[\s\S]{1,2000}/gu)||[];
    const result=[];
    for(const piece of pieces){
      if(job!==j)throw Error('cancelled');
      result.push(await j.engine.translate(piece,{signal:j.cancel.signal}));
    }
    const value=result.join(' ').trim()||text;
    if(j.cache.size>=320)j.cache.delete(j.cache.keys().next().value);
    j.cache.set(text,value);
    return value;
  }
  // Translate the whole sentence first, preserving grammatical order around
  // inline links/emphasis when their translations can be aligned unambiguously.
  // Leave complex DOM and ambiguous matches to the node-preserving fallback.
  async function align(j,root,nodes) {
    if(nodes.length<3 || nodes.length>15 || nodes.length%2===0 ||
       root.childNodes.length!==nodes.length)return null;
    for(const [i,{node}] of nodes.entries()){
      if(i%2===0){if(node!==root.childNodes[i])return null}
      else if(node.parentNode!==root.childNodes[i] || node.parentNode.childNodes.length!==1 ||
              !node.parentElement.matches('a,em,strong,b,i,mark,span'))return null;
    }
    const whole=await translate(j,nodes.map(n=>n.before).join(''));
    let cursor=0;
    const segments=[];
    for(let i=1;i<nodes.length;i+=2){
      const label=nodes[i].before.trim();
      const token=useful(label,j.options.from)?await translate(j,label):label;
      const offset=whole.indexOf(token,cursor);
      if(offset<0 || !token || whole.indexOf(token)!==whole.lastIndexOf(token))return null;
      segments.push(whole.slice(cursor,offset),token);
      cursor=offset+token.length;
    }
    segments.push(whole.slice(cursor));
    segments[0]=nodes[0].before.match(/^\s*/)[0]+segments[0];
    segments[segments.length-1]+=nodes.at(-1).before.match(/\s*$/)[0];
    return nodes.map(({node,before},i)=>({node,before,after:segments[i]})).filter(c=>c.before!==c.after);
  }
  function valid(j,root,record) {
    return job===j && root.isConnected && !root.closest(restricted) && j.records.get(root)===record;
  }
  async function draw(j,root){
    if(!root.isConnected || root.closest(restricted) || j.records.has(root))return;
    const nodes=collect(root);
    if(!nodes.length)return;
    const original=nodes.map(n=>n.before).join(' ').trim();
    const {from,to,mode}=j.options;
    if(!useful(original,from))return;
    const record={changes:[]};
    j.records.set(root,record);
    const unchanged=()=>valid(j,root,record)&&nodes.every(n=>n.node.data===n.before && group(n.node)===root && !n.node.parentElement.closest(restricted));
    if(mode==='both'){
      const translated=await translate(j,original);
      if(!unchanged() || translated===original)return;
      const line=document.createElement('span');
      line.dataset.glideLocal='';line.lang=to;line.dir='auto';line.translate=false;
      line.style.cssText='display:block;white-space:pre-line;font-size:.96em;line-height:1.62;margin:.32em 0 .54em;opacity:.82;text-align:start;overflow-wrap:anywhere';
      line.textContent=translated;
      record.extra=line;
      const last=nodes.at(-1).node;
      let insert=last;
      while(insert.parentNode && insert.parentNode!==root)insert=insert.parentNode;
      insert.after(line);
    } else {
      // Update Text.data, never innerHTML. Existing links and event listeners survive.
      const aligned=await align(j,root,nodes);
      const changed=aligned||[];
      if(!aligned)for(const {node,before} of nodes){
        if(!useful(before,from))continue;
        const value=await translate(j,before);
        const after=before.replace(before.trim(),()=>value);
        if(after!==before)changed.push({node,before,after});
      }
      if(!unchanged() || !changed.length)return;
      record.changes=changed;
      for(const c of changed)c.node.data=c.after;
    }
    j.count++;
  }
  async function drain(j){
    if(j.busy || j!==job)return;
    j.busy=true;
    while(j===job && j.queue.size) {
      const root=j.queue.values().next().value;
      j.queue.delete(root);
      try { await draw(j,root) }
      catch {if(job!==j)break;j.errors++}
      if(j.count%12===1)progress(j);
    }
    j.busy=false;progress(j);
  }
  function observe(j,root,refresh=false){
    if(!root || root.closest(restricted) || !root.isConnected)return;
    if(refresh) {
      undo(j,root);
      j.visible.unobserve(root);
      j.tracked.delete(root);
    }
    if(j.tracked.has(root))return;
    j.tracked.add(root);j.visible.observe(root);
  }
  function discover(j,element){
    if(element.nodeType!==1 || element.closest(restricted))return;
    const walker=document.createTreeWalker(element,NodeFilter.SHOW_ELEMENT|NodeFilter.SHOW_TEXT,{
      acceptNode(n){
        if(n.nodeType===1)return n.matches(restricted)?NodeFilter.FILTER_REJECT:NodeFilter.FILTER_SKIP;
        return n.data.trim()?NodeFilter.FILTER_ACCEPT:NodeFilter.FILTER_SKIP;
      }
    });
    while(walker.nextNode())observe(j,group(walker.currentNode));
  }
  function watch(j){
    j.visible=new IntersectionObserver(items=>{
      if(job!==j)return;
      for(const item of items){
        if(item.isIntersecting)j.queue.add(item.target);
        else j.queue.delete(item.target);
      }
      drain(j);
    },{rootMargin:'500px 0px'});
    j.observer=new MutationObserver(changes=>{
      if(job!==j)return;
      const update=new Set(),added=new Set();
      for(const change of changes){
        const el=change.target.nodeType===1?change.target:change.target.parentElement;
        if(!el || el.closest(restricted))continue;
        const root=el.closest(blocks);
        if(change.type==='characterData'){
          if(j.records.get(root)?.changes.some(c=>c.node===change.target && c.after===change.target.data))continue;
        } else {
          const own=n=>n.nodeType===1 && n.hasAttribute('data-glide-local');
          if([...change.addedNodes,...change.removedNodes].every(own))continue;
          for(const n of change.addedNodes)if(n.nodeType===1 && !own(n))added.add(n);
        }
        if(root)update.add(root);
      }
      if(!update.size && !added.size)return;
      for(const el of j.tracked)if(!el.isConnected){
        undo(j,el);j.tracked.delete(el);j.queue.delete(el);j.visible.unobserve(el);
      }
      for(const el of update)observe(j,el,true);
      for(const el of added)discover(j,el);
    });
    j.observer.observe(document.body,{subtree:true,childList:true,characterData:true});
    discover(j,document.body);
    j.timer=setTimeout(()=>{if(!j.busy)progress(j)},700);
  }
  async function start(options){
    stop();
    const seq=revision;
    const {from,to}=options;
    if(!from || !to || from===to){report('请先选择不同的语言。');return info()}
    if(!globalThis.Translator){
      report(isSecureContext?'当前 Chrome 或页面不支持本机翻译。':'请在 HTTPS 网页使用本机翻译。');return info();
    }
    try {
      const pair={sourceLanguage:from,targetLanguage:to};
      const support=await Translator.availability(pair);
      if(seq!==revision)return info();
      if(support!=='available'){
        needsPack=support!=='unavailable';
        report(needsPack?'首次使用需要下载这组语言。':'这组语言暂不可用，请更换语言。');return info();
      }
      const engine=await Translator.create(pair);
      if(seq!==revision){engine.destroy();return info()}
      job={options,engine,count:0,errors:0,records:new Map(),tracked:new Set(),cache:new Map(),queue:new Set(),cancel:new AbortController()};
      report('正在本机翻译…');watch(job);
    }catch{
      if(seq===revision){stop();report('无法启动本机翻译，请检查语言包或页面权限。')}
    }
    return info();
  }
  chrome.runtime.onMessage.addListener((msg,sender,respond)=>{
    if(sender.id!==chrome.runtime.id || msg.kind!=='glide-reader')return;
    if(location.origin!==msg.origin){respond({error:'页面已切换，请重新打开 Glide。'});return}
    if(msg.action==='info'){respond(info());return}
    touched=true;
    if(msg.action==='stop' || (msg.action==='toggle' && job)){respond(stop());return}
    if(msg.action==='change'&&!job){notice='';needsPack=false;respond(info());return}
    start(msg.options).then(respond);return true;
  });
  const key='site:'+location.origin;
  chrome.storage.local.get(key).then(saved=>{
    if(saved[key] && !touched)start(saved[key]);
  }).catch(()=>{});
})();
