// In-page examples are bundled with the site. Only an explicit trial can start
// the browser translator. No remote fallback, saved strings or clipboard reads.
(() => {
  'use strict';
  const $=id=>document.getElementById(id);
  const reader=$('reader'),passage=$('passage'),gloss=$('gloss');
  const groups=Array.from(passage.querySelectorAll('.sentence'));
  const words=Array.from(passage.querySelectorAll('.english span'));
  const glossary={
    'meet':'见面，碰头','at':'在（某处或某时）','the':'这，那个（定冠词）','east':'东，东边的','pier':'码头',
    'eight':'八','on':'在（某一天）','saturday':'星期六','morning':'早上','check':'查看，检查',
    'route':'路线','before':'在……之前','you':'你','leave':'离开，出发',
    'east pier':'东码头','the east pier':'东码头','at the east pier':'在东码头','meet at the east pier':'在东码头见面',
    'at eight':'在八点','saturday morning':'周六早上','on saturday morning':'在周六早上',
    'at eight on saturday morning':'周六早上八点','the route':'路线','check the route':'检查路线',
    'before you leave':'在你离开之前','you leave':'你离开'
  };
  const hints={word:'示例 · 点单词或划选英文',both:'示例 · 原文下方显示译文',only:'示例 · 只看译文',original:'示例 · 已恢复原文'};
  const controls=Array.from($('read-switch').querySelectorAll('button'));
  let hintTimer,pressed=false,lastFocus,wordIndex=2,wordEnd=4;
  const canHighlight=!!(globalThis.CSS?.highlights && globalThis.Highlight);
  function feedback(label){
    clearTimeout(hintTimer);$('read-hint').textContent=label;
    hintTimer=setTimeout(()=>$('read-hint').textContent=hints[reader.dataset.view],2200);
  }
  function flash(el,name){
    el.classList.remove(name);
    void el.offsetWidth;
    el.classList.add(name);
  }
  function show(view){
    reader.dataset.view=view;
    controls.forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.view===view)));
    clearTimeout(hintTimer);$('read-hint').textContent=hints[view];flash(reader,'fresh');
  }
  function mark(list,initial=false){
    if(!list.length)return;
    if(reader.dataset.view!=='word')show('word');
    const segment=list.map(w=>w.textContent).join(' ');
    const key=segment.toLowerCase().replace(/[.?!]+$/,'');
    const sentence=groups.filter(g=>list.some(w=>g.contains(w)));
    // For an unusual fragment, show the enclosing sentence with its label.
    const full=!glossary[key] && list.length!==sentence.reduce((n,g)=>n+g.querySelectorAll('.english span').length,0);
    const result=glossary[key] || sentence.map(g=>g.querySelector('.chinese').textContent).join('');
    $('picked').textContent=full?'整句释义 · '+segment:segment;
    $('meaning').textContent=result;
    wordIndex=words.indexOf(list[0]);wordEnd=words.indexOf(list[list.length-1]);
    if(canHighlight){
      const ranges=sentence.map(g=>{
        const hit=list.filter(w=>g.contains(w)),r=document.createRange();
        r.setStartBefore(hit[0]);r.setEndAfter(hit[hit.length-1]);return r;
      });
      CSS.highlights.set('glide-word',new Highlight(...ranges));
    }
    words.forEach(w=>{
      const hit=list.includes(w);
      w.classList.toggle('marked',hit&&!canHighlight);
    });
    if(!initial){flash(gloss,'updated');feedback(full?'示例 · 显示所在句子的译文':'示例 · 换个词试试')}
  }
  controls.forEach(b=>b.onclick=()=>show(b.dataset.view));
  // Keep text spans non-focusable so the browser can start a drag on a word.
  function step(index){
    if(passage.contains(window.getSelection()?.anchorNode))window.getSelection().removeAllRanges();
    mark([words[(index+words.length)%words.length]]);
  }
  $('prior-word').onclick=()=>step(wordIndex-1);
  $('next-word').onclick=()=>step(wordEnd+1);
  function readSelection(){
    const s=window.getSelection();
    if(!s||s.isCollapsed||!s.rangeCount||!passage.contains(s.anchorNode)||!passage.contains(s.focusNode))return false;
    const r=s.getRangeAt(0);
    const list=words.filter(w=>{
      const n=w.firstChild;
      return r.intersectsNode(n) && !(r.startContainer===n&&r.startOffset===n.length) && !(r.endContainer===n&&r.endOffset===0);
    });
    if(!list.length)return false;
    mark(list);return true;
  }
  passage.addEventListener('pointerdown',e=>{
    if(e.button!==0 || !e.target.closest('.english'))return;
    pressed=true;reader.classList.add('dragging');
  });
  function endGesture(){
    if(!pressed)return;pressed=false;reader.classList.remove('dragging');readSelection();
  }
  document.addEventListener('pointerup',endGesture);
  document.addEventListener('pointercancel',endGesture);
  window.addEventListener('blur',endGesture);
  passage.addEventListener('click',e=>{
    const word=e.target.closest('.english span');
    if(word&&!readSelection())mark([word]);
  });
  // Long-press selection handles on mobile can change after pointerup.
  document.addEventListener('selectionchange',()=>{
    if(!pressed&&reader.dataset.view==='word'&&!$('local-try').open)readSelection();
  });
  mark(words.slice(2,5),true);
  async function copy(text,label){
    try { await navigator.clipboard.writeText(text);return true }
    catch {
      const range=document.createRange();range.selectNodeContents(label);
      const sel=window.getSelection();sel.removeAllRanges();sel.addRange(range);return false;
    }
  }
  $('copy-meaning').onclick=async()=>{
    const ok=await copy($('meaning').textContent,$('meaning'));
    feedback(ok?'已复制译文':'已选中，请手动复制');
  };
  $('copy-extensions').onclick=async()=>{
    const button=$('copy-extensions'), ok=await copy('chrome://extensions',button);
    let msg=$('address-feedback');
    if(!msg){
      msg=document.createElement('span');msg.id='address-feedback';msg.setAttribute('role','status');button.after(msg);
    }
    msg.textContent=ok?'（已复制）':'（已选中，请手动复制）';
    clearTimeout(button.reset);button.reset=setTimeout(()=>msg.textContent='',2200);
  };
  const dialog=$('local-try'),from=$('try-from'),to=$('try-to'),input=$('try-input'),start=$('begin-try');
  const available=!!globalThis.Translator?.availability && !!globalThis.Translator?.create;
  const info=message=>{$('try-info').textContent=message};
  const tip=available?'使用浏览器本机引擎。文字不上传，关闭后清空。':'当前浏览器不支持本机翻译。请用支持此功能的桌面版 Chrome 138+，或返回上方体验示例。';
  for(const [code,title] of Object.entries({en:'英语',zh:'简体中文',ja:'日语',ko:'韩语',fr:'法语',de:'德语',es:'西班牙语',it:'意大利语',pt:'葡萄牙语',ru:'俄语'})){
    for(const menu of [from,to])menu.add(new Option(title,code));
  }
  from.value='en';to.value='zh';
  let pending,ready=false;
  function sync(){
    for(const field of [from,to,input,$('swap-try')])field.disabled=!!pending||!available;
    start.textContent=pending?'取消':ready?'下载并翻译':'翻译';
    start.disabled=!pending&&(!available||!input.value.trim()||from.value===to.value);
    $('clear-try').disabled=!!pending||!input.value;
  }
  function reset(){
    const previous=pending;pending=null;previous?.abort();ready=false;
    $('try-out').hidden=true;$('try-result').textContent='';$('copy-result').textContent='复制译文';
    info(from.value===to.value?'请选择两种不同的语言。':tip);sync();
  }
  input.oninput=from.onchange=to.onchange=reset;
  $('swap-try').onclick=()=>{
    if(!$('try-out').hidden)input.value=$('try-result').textContent.slice(0,input.maxLength);
    [from.value,to.value]=[to.value,from.value];reset();
  };
  $('try-own').onclick=e=>{
    lastFocus=e.currentTarget;reset();dialog.showModal();if(available)input.focus();
  };
  dialog.addEventListener('close',()=>{input.value='';reset();lastFocus?.focus({preventScroll:true})});
  $('close-try').onclick=()=>dialog.close();
  $('clear-try').onclick=()=>{input.value='';reset();input.focus()};
  $('copy-result').onclick=async()=>{
    const text=$('try-result').textContent;
    const ok=await copy(text,$('try-result'));
    if(dialog.open && text===$('try-result').textContent)$('copy-result').textContent=ok?'已复制':'已选中，请手动复制';
  };
  input.addEventListener('keydown',e=>{
    if((e.metaKey||e.ctrlKey)&&!e.isComposing&&e.key==='Enter'){
      e.preventDefault();if(!pending)start.click();
    }
  });
  start.onclick=async()=>{
    if(pending){reset();info('已取消本次试译。');return}
    if(!available||!input.value.trim()||from.value===to.value)return;
    const session=pending=new AbortController(),{signal}=session;
    const active=()=>dialog.open && session===pending && !signal.aborted;
    const pair={sourceLanguage:from.value,targetLanguage:to.value};
    let engine,timer;
    const timeout=()=>{clearTimeout(timer);timer=setTimeout(()=>{if(active()){reset();info('长时间没有进度。请检查网络或浏览器语言包后重试。')}},60000)};
    sync();timeout();
    try{
      if(!ready){
        info('正在检查本机语言包…');
        const status=await Translator.availability(pair);
        if(!active())return;
        if(status==='unavailable'){info('此设备不支持这组语言，请换一组试试。');return}
        if(status!=='available'){
          ready=true;info('这组语言需要联网准备。确认后由浏览器下载语言包，原文留在本机。');return;
        }
      }
      info(ready?'正在准备语言包…':'正在本机翻译…');
      engine=await Translator.create({...pair,signal,monitor(m){
        m.addEventListener('downloadprogress',e=>{
          if(active()){timeout();info('语言包准备中　'+Math.round(e.loaded*100)+'%')}
        });
      }});
      if(!active())return;
      ready=false;info('正在本机翻译…');
      const result=await engine.translate(input.value.trim(),{signal});
      if(!active())return;
      $('try-result').textContent=result;$('try-out').hidden=false;info('已在本机翻译。关闭后清空原文与译文。');
    }catch{if(active())info('本机试译未完成，请检查语言包或换一组语言。没有切换到在线服务。')}
    finally{clearTimeout(timer);engine?.destroy();if(session===pending){pending=null;sync()}}
  };
})();
