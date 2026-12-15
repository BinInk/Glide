// Four browser-only exercises. No screen capture, clipboard reads or persistence.
(() => {
  'use strict';
  const $ = s=>document.querySelector(s), all = s=>[...document.querySelectorAll(s)];
  const clamp = (n,a,b)=>Math.min(b,Math.max(a,n));
  const tip = $('#tip');
  const tips = {
    shot:'直接画框，再点颜色或线宽修改它。拖动四角调整截图范围。',
    scroll:'在路线里向下滚。右侧保留已拼出的部分。',
    clip:'搜「帆船」或「码头」。这里只使用示例记录。',
    jot:'写下一件事，回车保存。练习内容仅留在本页。'
  };
  const lake=$('#lake'),stage=$('.panorama'),crop=$('.crop'),pad=$('#pad'),text=$('#labeltext');
  let page='shot',tool='box',color='#20201f',pen=3,marks=[],past=[],recent=null,future=[],box,drag,entry,base;
  const hint=msg=>{tip.textContent=msg || tips[page]};
  const night = matchMedia('(prefers-color-scheme:dark)');
  // Files opened with file:// have separate security origins, including sibling images.
  // Use our local, identical data URI only when saving from that context.
  let embedded;
  function sourceImage(){
    if(location.protocol!=='file:')return Promise.resolve(lake);
    if(!embedded) embedded=new Promise((resolve,reject)=>{
      const js=document.createElement('script');
      js.src='media/offline-lake.js';
      js.onload=()=>{const img=new Image();img.src=window.glideDemoLake;img.decode().then(()=>resolve(img),reject)};
      js.onerror=reject;document.head.append(js);
    });
    return embedded;
  }
  const bounds=()=>({w:stage.clientWidth,h:stage.clientHeight,bottom:Math.floor(stage.clientHeight*.8)});
  function resetBox(){
    const {w,h}=bounds();
    const width=Math.min(w-48,Math.max(415,Math.min(w*.4,705)));
    const height=h*.46;
    box={x:(w-width)/2,y:h*.34,w:width,h:height};
    base={w,h};
  }
  function size(){
    const {w,h}=bounds();
    const r=Math.max(w/3200,h/1200);
    return {r,x:(w-3200*r)*.5,y:(h-1200*r)*.62};
  }
  function paint(ctx,m,r) {
    const a=m.path[0],b=m.path.at(-1);
    ctx.save();
    ctx.scale(r,r);ctx.lineCap='round';ctx.lineJoin='round';
    ctx.strokeStyle=ctx.fillStyle=m.color;ctx.lineWidth=m.pen;
    if(m.tool==='box'){
      ctx.strokeRect(...a,b[0]-a[0],b[1]-a[1]);
    }else if (m.tool==='pen'){
      ctx.beginPath();ctx.moveTo(...a);m.path.forEach(p=>ctx.lineTo(...p));ctx.stroke();
      if(m.path.length===1){ctx.beginPath();ctx.arc(...a,m.pen/2,0,2*Math.PI);ctx.fill()}
    }else if(m.tool==='arrow'){
      const theta=Math.atan2(b[1]-a[1],b[0]-a[0]),length=Math.hypot(b[1]-a[1],b[0]-a[0]);
      const end=Math.min(length,m.pen*3.4+5);
      ctx.translate(...a);ctx.rotate(theta);ctx.beginPath();ctx.moveTo(0,0);ctx.lineTo(Math.max(0,length-end*.55),0);ctx.stroke();
      ctx.beginPath();ctx.moveTo(length,0);ctx.lineTo(length-end,end*.31);ctx.lineTo(length-end*.7,0);ctx.lineTo(length-end,-end*.31);ctx.closePath();ctx.fill();
    }else if(m.tool==='mask'){
      ctx.fillRect(...a,b[0]-a[0],b[1]-a[1]);
    }else if(m.tool==='text'){
      ctx.font='540 '+(16+m.pen)+'px -apple-system,BlinkMacSystemFont,sans-serif';
      ctx.textBaseline='middle';
      ctx.fillText(m.value,a[0],a[1]);
    }
    ctx.restore();
  }
  function draw(){
    if(!box||page!=='shot')return;
    const {x,y,w,h}=box;
    Object.assign(crop.style,{left:x+'px',top:y+'px',width:w+'px',height:h+'px'});
    const r=1/size().r;
    const width=Math.round(w*r),height=Math.round(h*r);
    if(pad.width!==width || pad.height!==height){pad.width=width;pad.height=height;}
    const ctx=pad.getContext('2d');ctx.clearRect(0,0,width,height);
    for(const m of marks) paint(ctx,m,r);
    if(drag?.mark)paint(ctx,drag.mark,r);
    $('#pixels').textContent=width+' × '+height;
    $('#undo').disabled=!past.length;$('#redo').disabled=!future.length;
  }
  function remember(step){
    past.push(step);
    if(past.length>100)past.shift();
    future=[];draw();
  }
  function push(m){
    marks.push(m);recent=m.tool==='mask'?null:m;
    remember({m});
  }
  // Keep one path per mark even when there are multiple undoable style edits.
  function storedMarks(){return new Set([...marks,...future.map(step=>step.m)])}
  function style(key,value){
    if(!recent || recent!==marks.at(-1) || recent.tool!==tool || recent[key]===value)return;
    const before=recent[key];recent[key]=value;
    remember({m:recent,key,before,after:value});
  }
  function undo(reverse=false){
    commit();
    const step=(reverse?future:past).pop();
    if(!step)return;
    (reverse?past:future).push(step);
    if(step.key){
      step.m[step.key]=reverse?step.after:step.before;
    }else if(reverse){
      marks.push(step.m);
      recent=step.m.tool===tool && tool!=='mask'?step.m:null;
    }else{marks.pop();recent=null}
    if(recent) {
      $('#color b').style.background=recent.color;
      $('#weight em').style.height=recent.pen+'px';
    }
    draw();
  }
  function commit(cancel=false){
    if(!entry)return;
    const m=entry;entry=null;text.hidden=true;
    if(!cancel && text.value.trim())push({...m,value:text.value.trim()});
    text.value='';
  }
  function mode(name){
    commit();tool=name;recent=null;pad.classList.toggle('move',name==='move');
    $('#color').disabled=$('#weight').disabled=['move','mask'].includes(name);
    $('#color b').style.background=color;$('#weight em').style.height=pen+'px';
    all('[data-mode]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.mode===name));
    hint({arrow:'从起点拖向箭头所指的位置。',text:'点击图片输入文字，按回车确认。',pen:'按住拖动，自由画线。',mask:'拖出一个实心矩形，遮住图片的一部分。',move:'按住图片移动范围，也可用方向键微调。'}[name]);
  }
  function point(e){const b=crop.getBoundingClientRect();return [clamp(e.clientX-b.left,0,b.width),clamp(e.clientY-b.top,0,b.height)]}
  function move(x,y){
    const {w,bottom}=bounds();
    box.x=clamp(x,14,w-14-box.w);box.y=clamp(y,69,bottom-box.h);
  }
  function resize(anchor,old,dx,dy){
    const {w,bottom}=bounds();
    const left=anchor==='a'||anchor==='c',top=anchor==='a'||anchor==='b';
    const x=left ? clamp(old.x+dx,14,old.x+old.w-118) : old.x;
    const y=top ? clamp(old.y+dy,69,old.y+old.h-66) : old.y;
    const right=left ? old.x+old.w:clamp(old.x+old.w+dx,old.x+118,w-14);
    const end=top ? old.y+old.h:clamp(old.y+old.h+dy,old.y+66,bottom);
    box={x,y,w:right-x,h:end-y};
    // Preserve locations relative to the artwork as the origin changes.
    if(left||top) for(const m of storedMarks())for(const p of m.path){p[0]+=drag.prev.x-x;p[1]+=drag.prev.y-y}
    drag.prev={x,y};
  }
  crop.addEventListener('pointerdown',e=>{
    if(drag || e.button!==0 || e.target===text)return;
    commit();recent=null;
    const handle=e.target.closest('.nub')?.classList[1];
    const origin=point(e);
    const mark={tool,color:tool==='mask'?'#171715':color,pen,path:[origin]};
    if(tool==='text'&&!handle){
      e.preventDefault();
      entry=mark;text.hidden=false;
      const x=clamp(origin[0],0,box.w-92);
      Object.assign(text.style,{left:x+'px',top:origin[1]+'px',width:Math.min(225,box.w-x)+'px'});
      text.focus();return;
    }
    if(!handle)pad.focus({preventScroll:true});
    drag={id:e.pointerId,x:e.clientX,y:e.clientY,old:{...box},prev:{...box},handle};
    if(!handle && tool!=='move')drag.mark=mark;
    crop.setPointerCapture(e.pointerId);
  });
  crop.addEventListener('pointermove',e=>{
    if(!drag || drag.id!==e.pointerId)return;
    const dx=e.clientX-drag.x,dy=e.clientY-drag.y;
    if(drag.handle)resize(drag.handle,drag.old,dx,dy);
    else if(tool==='move')move(drag.old.x+dx,drag.old.y+dy);
    else if(drag.mark){if(tool==='pen')drag.mark.path.push(point(e));else drag.mark.path[1]=point(e)}
    draw();
  });
  function end(e){
    if(drag?.id!==e.pointerId)return;
    const m=drag.mark;drag=null;
    if(e.type==='pointerup' && m && (m.tool==='pen'||m.path.length>1))push(m);
    else draw();
  }
  ['pointerup','pointercancel','lostpointercapture'].forEach(event=>crop.addEventListener(event,end));
  all('[data-mode]').forEach(b=>b.addEventListener('click',()=>mode(b.dataset.mode)));
  text.addEventListener('blur',()=>commit());
  text.addEventListener('keydown',e=>{
    if(!e.isComposing && e.keyCode!==229 && ['Enter','Escape'].includes(e.key)){
      e.preventDefault();commit(e.key==='Escape');pad.focus({preventScroll:true});
    }
  });
  $('#color').onclick=()=>{
    color=(recent?.color??color)==='#20201f'?'#fff':'#20201f';style('color',color);$('#color b').style.background=color;
    hint(color==='#fff'?'纸白，适合标在深色山脊。':'墨黑，适合标在浅色湖面。');
  };
  $('#weight').onclick=()=>{
    const current=recent?.pen??pen;pen=current===3?6:current===6?1.5:3;style('pen',pen);$('#weight em').style.height=pen+'px';hint('线宽 '+pen+' px');
  };
  $('#undo').onclick=()=>undo();$('#redo').onclick=()=>undo(true);
  pad.addEventListener('keydown',e=>{
    if(e.isComposing || e.altKey)return;
    if(e.key==='Escape' && drag?.mark){
      const id=drag.id;drag=null;
      if(crop.hasPointerCapture(id))crop.releasePointerCapture(id);
      draw();hint('已取消这一笔。');return;
    }
    if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='z'){e.preventDefault();undo(e.shiftKey);return}
    if(e.ctrlKey||e.metaKey)return;
    const v={ArrowUp:[0,-1],ArrowDown:[0,1],ArrowLeft:[-1,0],ArrowRight:[1,0]}[e.key];
    if(v){e.preventDefault();const d=e.shiftKey?10:1;move(box.x+v[0]*d,box.y+v[1]*d);draw()}
    const name={r:'box',a:'arrow',p:'pen',t:'text',v:'move'}[e.key.toLowerCase()];if(name)mode(name);
  });
  async function save(){
    commit();
    const c=document.createElement('canvas'),ctx=c.getContext('2d'),s=size();
    c.width=pad.width;c.height=pad.height;
    try{
      const source=await sourceImage();await source.decode();
      if(night.matches)ctx.filter='invert(.96) brightness(.75)';
      ctx.drawImage(source,(box.x-s.x)/s.r,(box.y-s.y)/s.r,c.width,c.height,0,0,c.width,c.height);
      ctx.filter='none';ctx.drawImage(pad,0,0);
      const blob=await new Promise((resolve,reject)=>c.toBlob(b=>b?resolve(b):reject(),'image/png'));
      const url=URL.createObjectURL(blob),a=document.createElement('a');a.href=url;a.download='Glide-湖上.png';a.click();
      setTimeout(()=>URL.revokeObjectURL(url),10000);
      hint('已生成 PNG · '+c.width+' × '+c.height+' px');
    }catch{hint('暂时无法导出图片，请重试。')}
  }
  $('#save').onclick=save;
  function initShot(){
    resetBox();marks=[];past=[];future=[];recent=null;mode('box');color='#20201f';pen=3;
    if(night.matches)color='#fff';
    $('#color b').style.background=color;$('#weight em').style.height='3px';draw();
  }
  // Clip the same itinerary to the maximum area visited. Scrolling back preserves the result.
  const route=$('#route'),mirror=$('#mirror');
  let reached=0;
  const places=['东岸码头','旧桥','林间步道','石滩','河堤','咖啡小店','老车站','北岸公园','红叶路','终点'];
  route.innerHTML='<div class="article"><h3>沿江骑行手记</h3><img src="media/lake.jpg" alt="湖畔山景">'+places.map((p,i)=>'<p>'+String(i+1).padStart(2,'0')+'　'+p+'<span>'+(6+4*i)+' km</span></p>').join('')+'</div>';
  mirror.append(route.firstElementChild.cloneNode(true));mirror.setAttribute('aria-hidden','true');
  function follow(){
    if(page!=='scroll'||!route.clientWidth)return;
    const ratio=Math.min(160/route.scrollHeight,($('.miniature').clientWidth-9)/route.clientWidth);
    reached=Math.min(route.scrollHeight,Math.max(reached,route.scrollTop+route.clientHeight));
    Object.assign(mirror.style,{width:route.clientWidth*ratio+'px',height:reached*ratio+'px'});
    Object.assign(mirror.firstElementChild.style,{width:route.clientWidth+'px',transform:'scale('+ratio+')'});
    $('#length').textContent=reached>=route.scrollHeight-1?'已拼到终点':Math.floor(100*reached/route.scrollHeight)+'% 已拼接';
  }
  route.onscroll=follow;
  route.querySelector('img').onload=follow;
  $('#again').onclick=()=>{reached=0;route.scrollTop=0;follow()};
  const records=[
    ['湖上 · 帆船','晨雾中的帆船，东岸码头见。','图片'],
    ['周末集合','周六早晨 7:30，到东岸码头集合。','文字'],
    ['骑行手记.md','沿江骑行，途经旧桥和林间步道。','文件'],
    ['行前清单','头盔、手套、水壶、补胎工具。','文字']
  ];
  const find=$('#find'),items=$('#items'),inspector=$('#inspector');
  let list=[],index=0;
  function choose(n) {
    index=clamp(n,0,Math.max(0,list.length-1));
    [...items.children].forEach((el,i)=>el.setAttribute('aria-selected',i===index));
    inspector.replaceChildren();
    $('#pick').disabled=!list.length;
    if(!list.length){inspector.textContent='没有匹配的记录';return}
    const record=list[index];
    if(record[2]==='图片'){let img=new Image();img.src=lake.src;img.alt=record[0];inspector.append(img)}
    inspector.append(record[1]);
    const selected=items.children[index];
    if(selected.offsetTop-items.firstElementChild.offsetTop<items.scrollTop || selected.offsetTop-items.firstElementChild.offsetTop+selected.clientHeight>items.scrollTop+items.clientHeight)items.scrollTop=selected.offsetTop-items.firstElementChild.offsetTop;
  }
  function search(){
    list=records.filter(r=>r.join('').toLowerCase().includes(find.value.trim().toLowerCase()));
    items.replaceChildren();$('#result').textContent='↑ ↓ 选择　 ↩ 取回';
    list.forEach((r,i)=>{
      const el=document.createElement('button');el.textContent=r[0];el.setAttribute('role','option');el.onclick=()=>{choose(i);$('#result').textContent='↑ ↓ 选择　 ↩ 取回'};el.ondblclick=()=>pick();items.append(el);
    }); choose(0);
  }
  function pick(){
    if(!list.length)return;
    $('#result').textContent='已取回 · '+list[index][0];
    hint('已在网页中取回示例，没有改动系统剪贴板。');
  }
  find.oninput=search;
  $('.clip').addEventListener('keydown',e=>{
    if(e.isComposing || e.keyCode===229)return;
    if(e.key==='ArrowDown'||e.key==='ArrowUp'){e.preventDefault();choose(index+(e.key==='ArrowDown'?1:-1));find.focus({preventScroll:true})}
    if(e.key==='Enter'&&e.target!==$('#pick')){e.preventDefault();pick()}
  });
  $('#pick').onclick=pick;
  let kind='todo',notes=[];
  const note=$('#note'),notesEl=$('#notes');
  $('#date').textContent=new Intl.DateTimeFormat('zh-CN',{month:'long',day:'numeric',weekday:'short'}).format(new Date());
  function kindOf(name){
    kind=name;all('[data-kind]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.kind===name));
    note.placeholder=name==='todo'?'接下来要做什么？':'记下刚才的想法…';
  }
  all('[data-kind]').forEach(b=>b.onclick=()=>{kindOf(b.dataset.kind);note.focus({preventScroll:true})});
  function renderNotes(){
    notesEl.replaceChildren();
    notes.forEach((n,i)=>{
      const row=document.createElement('div');row.className='entry'+(n.done?' done':'');
      if(n.kind==='todo'){
        const t=document.createElement('button');t.textContent=n.done?'◉':'○';t.setAttribute('aria-label',n.done?'恢复待办':'完成待办');
        t.onclick=()=>{n.done=!n.done;renderNotes()};row.append(t);
      }else row.append('≡');
      const v=document.createElement('span');v.textContent=n.value;v.title=n.value;
      const rm=document.createElement('button');rm.textContent='×';rm.setAttribute('aria-label','删除这条示例');
      rm.onclick=()=>{notes.splice(i,1);renderNotes()};row.append(v,rm);notesEl.append(row);
    });
  }
  note.addEventListener('keydown',e=>{if(e.key==='Enter'&&(e.isComposing||e.keyCode===229))e.preventDefault()});
  $('#jotform').onsubmit=e=>{
    e.preventDefault();const value=note.value.trim();if(!value)return;
    notes.unshift({kind,value});note.value='';renderNotes();notesEl.scrollTop=0;note.focus({preventScroll:true});hint('已添加到网页示例，刷新页面即清空。');
  };
  function reset(){
    commit(true);drag=null;
    if(page==='shot')initShot();
    if(page==='scroll')$('#again').click();
    if(page==='clip'){find.value='';search()}
    if(page==='jot'){kindOf('todo');note.value='';notes=[{value:'核对沿江路线的补给点',kind:'todo'}];renderNotes()}
    hint();
  }
  const scenes=all('[data-scene]');
  function open(b){
    commit();page=b.dataset.scene;
    scenes.forEach(el=>el.setAttribute('aria-pressed',String(el===b)));
    all('[data-page]').forEach(el=>el.hidden=el.dataset.page!==page);
    if(page==='shot')fit();
    if(page==='clip'){search();find.focus({preventScroll:true})}
    if(page==='scroll'){follow();route.focus({preventScroll:true})}
    if(page==='jot')note.focus({preventScroll:true});
    hint();
  }
  scenes.forEach((b,i)=>{
    b.onclick=()=>open(b);
    b.onkeydown=e=>{
      if(!['ArrowLeft','ArrowRight'].includes(e.key))return;
      e.preventDefault();const next=scenes[(i+(e.key==='ArrowLeft'?3:1))%4];open(next);next.focus();
    };
  });
  // Keep the demo accessible by Tab without claiming system-wide browser shortcuts.
  all('[data-jump]').forEach(key=>key.addEventListener('click',e=>{
    if(e.metaKey||e.ctrlKey||e.shiftKey||e.altKey)return;
    e.preventDefault();
    if(key.dataset.jump==='film'){
      $('.play').click();
      return;
    }
    const target=scenes.find(el=>el.dataset.scene===key.dataset.jump);
    open(target);
    target.focus({preventScroll:true});
    $('#demo').scrollIntoView({block:'start'});
  }));
  $('#reset').onclick=reset;
  night.addEventListener('change',()=>{
    color=night.matches?'#fff':'#20201f';
    $('#color b').style.background=color;
  });
  function fit(){
    if(page==='scroll'){follow();return}
    if(page!=='shot')return;
    const {w,h}=bounds();
    if(base && (w!==base.w||h!==base.h)){
      commit();drag=null;
      const old={...box};resetBox();
      for(const m of storedMarks())for(const p of m.path){p[0]*=box.w/old.w;p[1]*=box.h/old.h}
    }
    draw();
  }
  notes=[{kind:'todo',value:'核对沿江路线的补给点'}];renderNotes();reset();
  new ResizeObserver(fit).observe(stage);
  if(location.protocol==='file:' && new URLSearchParams(location.search).get('local')==='1'){
    // Only a local package build produces the readiness marker beside the DMG.
    const dmg='../build/Glide-0.12.1';
    const marker=new Image();
    marker.onload=()=>{
      $('#download').href=dmg+'.dmg';$('#digest').href=dmg+'.dmg.sha256';
      $('#source').hidden=true;$('#local').hidden=false;
      $('#place').textContent='打开 DMG，将 Glide 拖入「应用程序」';
      $('#get-label').textContent='获取本机版';
      const first=$('.opening .get-app');
      first.href=dmg+'.dmg';first.download='';
      $('#platform').textContent='0.12.1 本机开发版 · macOS 14+';
      $('.trust').textContent='本机固定签名 · 仅供本机使用';
    };
    marker.src=dmg+'.png';
  }
})();
