(() => {
  'use strict';
  const $ = (selector) => document.querySelector(selector);
  const all = (selector) => Array.from(document.querySelectorAll(selector));
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const dark = matchMedia('(prefers-color-scheme: dark)');
  const scenes = all('.scenes details');
  const shot = $('#shot');
  function showScene(item) {
    const i = scenes.indexOf(item);
    const asset = item.dataset.picture;
    const picture = asset === 'quick' && dark.matches ? 'night' : asset;
    const src = 'media/' + picture + '.png';
    $('.screen').dataset.view = asset;
    $('.screen').href = $('#zoom').href = src;
    $('.caption').textContent = '0' + (i + 1) + '　/　' + item.querySelector('summary').firstChild.textContent.trim();
    [shot.width,shot.height] = item.dataset.size.split(' ').map(Number);
    shot.alt = item.dataset.alt;
    shot.classList.remove('reveal');
    shot.onload = () => shot.classList.add('reveal');
    shot.src = src;
  }
  scenes.forEach((item,i) => {
    // Keep one active preview, including in browsers without grouped details.
    item.querySelector('summary').addEventListener('click', e => {
      e.preventDefault();
      scenes.forEach(node => {node.open = node === item;});
      showScene(item);
      const screen = $('.screen');
      if (matchMedia('(max-width:820px)').matches && screen.getBoundingClientRect().top < -28) {
        screen.scrollIntoView({behavior:reduced.matches ? 'instant' : 'smooth',block:'start'});
      }
    });
  });
  dark.addEventListener('change', () => showScene(scenes.find(el => el.open) || scenes[0]));
  const film = $('#film');
  const video = $('video');
  // Browsers isolate file:// documents. Keep local captions usable when opening index.html directly.
  if (location.protocol === 'file:') {
    const localVTT = `WEBVTT

00:00:00.000 --> 00:00:02.220 line:3%
刚复制的集合地点，又得翻回去找？

00:00:02.250 --> 00:00:05.470 line:3%
开启记录后，⇧⌘V 搜「码头」，回车取回。

00:00:05.500 --> 00:00:07.720 line:3%
按 ⌘V 粘贴集合地点，点发送。

00:00:07.750 --> 00:00:09.720 line:3%
回了条消息，刚要做什么来着？

00:00:09.750 --> 00:00:12.720 line:3%
⇧⌘L 记下「核对山地路线的补给点」，回车保存。

00:00:12.750 --> 00:00:15.220 line:3%
做完打个勾，⌘W 收起工作台。

00:00:15.250 --> 00:00:17.220 line:3%
临时开会，边听边记跟不上？

00:00:17.250 --> 00:00:19.770 line:3%
征得参与者同意后，录下麦克风声音。

00:00:19.800 --> 00:00:22.470 line:3%
停止保存，再点「本机转录」。示例已加速。

00:00:22.500 --> 00:00:25.370 line:3%
启用访达扩展后，在文件夹空白处右键，选新建文件。

00:00:25.400 --> 00:00:28.470 line:3%
选 Markdown，填好文件名，点「创建」。

00:00:28.500 --> 00:00:29.720 line:3%
⇧⌘X 点选窗口，Esc 取消。

00:00:29.750 --> 00:00:32.970 line:3%
默认画矩形，画完直接改颜色和线宽。⌘↩ 复制返回。

00:00:33.000 --> 00:00:36.970 line:3%
截图时按 2，框住正文向下滚，右侧预览长图。

00:00:37.000 --> 00:00:40.000 line:3%
[音乐渐弱] Glide · github.com/BinInk/Glide
`;
    video.querySelector('track').src = 'data:text/vtt;charset=utf-8,' + encodeURIComponent(localVTT);
  }
  const chapters = all('[data-cue]');
  const failure = $('.failure');
  function playback(start) {
    failure.hidden = true;
    const to = Number(start);
    // The first play may start before a browser accepts seeks on metadata-less media.
    video.onloadedmetadata = () => { if (to && film.open) video.currentTime = to; };
    video.currentTime = to;
    video.play().catch(error => {
      if (error.name !== 'AbortError' && error.name !== 'NotAllowedError') failure.hidden = false;
    });
  }
  if (typeof film.showModal === 'function') {
    all('[data-play]').forEach(link => link.addEventListener('click', event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      // Select once per opening so rotation never resets the current chapter.
      const vertical = matchMedia('(max-width: 610px) and (orientation: portrait)').matches;
      film.classList.toggle('portrait', vertical);
      const movie = video.dataset[vertical ? 'portrait' : 'landscape'];
      if (video.querySelector('source').getAttribute('src') !== movie) {
        video.querySelector('source').setAttribute('src', movie);
        video.load();
      }
      film.showModal();
      playback(link.dataset.play);
    }));
    $('.close').addEventListener('click', () => film.close());
    film.addEventListener('click', event => {
      const rect = film.getBoundingClientRect();
      if (event.target === film && (event.clientX < rect.left || event.clientX > rect.right ||
          event.clientY < rect.top || event.clientY > rect.bottom)) film.close();
    });
    film.addEventListener('close', () => video.pause());
    chapters.forEach(b => b.addEventListener('click', () => playback(b.dataset.cue)));
    video.addEventListener('timeupdate', () => {
      chapters.forEach((b,i) => {
        const active = video.currentTime >= Number(b.dataset.cue) &&
          (i+1 === chapters.length || video.currentTime < Number(chapters[i+1].dataset.cue));
        b.setAttribute('aria-current', String(active));
      });
    });
  }
  let feedback;
  $('#copybtn').addEventListener('click', async () => {
    const label = $('#copybtn span');
    clearTimeout(feedback);
    try {
      await navigator.clipboard.writeText($('#cmd').textContent);
      label.textContent = '已复制';
    } catch {
      const range = document.createRange();
      range.selectNodeContents($('#cmd'));
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      label.textContent = '已选中，请手动复制';
    }
    feedback = setTimeout(() => label.textContent = '复制命令', 2800);
  });
})();

// Hit targets stay still while the keycaps tilt. Never take over browser shortcuts or scroll.
(() => {
  const board=document.querySelector('.keyboard'), view=board.querySelector('.keyboard-art');
  const reduced=matchMedia('(prefers-reduced-motion:reduce)'), mouse=matchMedia('(hover:hover) and (pointer:fine)');
  let raf, timer, observer;
  function settle() {
    cancelAnimationFrame(raf);
    view.style.removeProperty('--rx');view.style.removeProperty('--ry');
    delete board.dataset.press;
  }
  board.addEventListener('pointermove',e=>{
    if(reduced.matches||!mouse.matches||e.pointerType!=='mouse')return;
    cancelAnimationFrame(raf);
    raf=requestAnimationFrame(()=>{
      const b=board.getBoundingClientRect();
      view.style.setProperty('--rx',((.5-(e.clientY-b.top)/b.height)*8)+'deg');
      view.style.setProperty('--ry',(((e.clientX-b.left)/b.width-.5)*10)+'deg');
    });
  },{passive:true});
  board.addEventListener('pointerleave',settle);
  board.addEventListener('pointercancel',settle);
  board.addEventListener('pointerdown',e=>{
    const hit=e.target.closest('[data-jump]');
    if(!hit||reduced.matches||e.button!==0)return;
    board.dataset.press=hit.dataset.jump;
    clearTimeout(timer);timer=setTimeout(()=>delete board.dataset.press,160);
  });
  function motion(){
    settle();observer?.disconnect();
    document.querySelectorAll('[data-enter]').forEach(n=>{
      n.getAnimations().filter(a=>a.id==='glide-enter').forEach(a=>a.cancel());
    });
    if(reduced.matches||!window.IntersectionObserver||!Element.prototype.animate)return;
    observer=new IntersectionObserver(entries=>{
      for(const entry of entries){
        if(!entry.isIntersecting)continue;
        const n=entry.target;
        observer.unobserve(n);
        n.animate([{opacity:.18,transform:'translateY(25px)'},{opacity:1,transform:'none'}],
          {id:'glide-enter',duration:530,delay:Number(n.dataset.enter),easing:'cubic-bezier(.2,.78,.23,1)',fill:'backwards'});
      }
    },{rootMargin:'0px 0px -4% 0px'});
    for(const selector of ['.tour figure','.scenes','.shortcuts div','.gethead','.mount','.directions']){
      document.querySelectorAll(selector).forEach((n,i)=>{
        n.dataset.enter=String(i*65);
        observer.observe(n);
      });
    }
  }
  reduced.addEventListener('change',motion);
  motion();
})();
