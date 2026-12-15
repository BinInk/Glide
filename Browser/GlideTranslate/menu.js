'use strict';
const $=id=>document.getElementById(id);
const names={en:'英语',zh:'简体中文','zh-Hant':'繁體中文',ja:'日语',ko:'韩语',fr:'法语',de:'德语',es:'西班牙语',it:'意大利语',ru:'俄语',pt:'葡萄牙语',ar:'阿拉伯语',vi:'越南语',th:'泰语',id:'印尼语',hi:'印地语',tr:'土耳其语',nl:'荷兰语',pl:'波兰语',uk:'乌克兰语'};
let current=null, running=false, mode='both', shortcut='', busy=false, last=0, needsPack=false, download=null;
function status(text){$('status').textContent=text}
function paint() {
  $('action').textContent=busy?'取消准备':needsPack?'下载并翻译':(running?'显示原文':'翻译此页')+(shortcut?'   '+shortcut:'');
  for(const id of ['both','only'])$(id).setAttribute('aria-pressed',String(id===mode));
  for(const id of ['action','auto','both','only','swap','from','to'])$(id).disabled=busy||!current;
  $('action').disabled = !busy && (!current || (!running && $('from').value===$('to').value));
  $('details').hidden=$('simple').checked;
}
function options(){return {from:$('from').value,to:$('to').value,mode}}
function setOptions(config){
  $('from').value=config.from;$('to').value=config.to;mode=config.mode;paint();
}
for(const [key,label] of Object.entries(names))for(const id of ['from','to'])$(id).add(new Option(label,key));
setOptions({from:'en',to:'zh',mode:'both'});
async function send(action){
  if(!current)return;
  const seq=++last;
  try{
    const res=await chrome.runtime.sendMessage({...current,action,options:action==='info'?undefined:options()});
    if(seq!==last)return;
    if(res.error)throw Error(res.error);
    if(res.options)setOptions(res.options);
    if('auto' in res)$('auto').checked=res.auto;
    if('running' in res)running=res.running;
    if('needsPack' in res)needsPack=res.needsPack;
    if(action==='autoOff')status('已关闭本站自动翻译并释放本站权限。');
    else status(res.note || (running?'按需翻译可见段落，滚动时继续。':'在本机处理，原文留在浏览器。'));
    paint();
  }catch(e){
    if(seq!==last)return;
    if(action==='autoOn'||action==='autoOff')$('auto').checked=action==='autoOff';
    status(e.message);paint();
  }
}
async function listSites(){
  const entries=Object.keys(await chrome.storage.local.get(null)).filter(k=>k.startsWith('site:'));
  $('sites').replaceChildren();
  for(const key of entries) {
    const origin=key.slice(5),div=document.createElement('div'),remove=document.createElement('button');
    div.textContent=origin;remove.textContent='关闭';
    remove.onclick=async()=>{
      const result=await chrome.runtime.sendMessage({action:'forget',origin});
      if(result.error){status(result.error);return}
      if(current?.origin===origin)$('auto').checked=false;
      await listSites();
    };
    div.append(remove);$('sites').append(div);
  }
}
$('simple').onchange=()=>{paint();chrome.storage.local.set({simple:$('simple').checked})};
$('action').onclick=()=>{
  if(download){download.abort();return}
  if(needsPack){prepare(true);return}
  send(running?'stop':'start');
};
function change(){
  paint();
  if($('from').value===$('to').value){status('请选择不同的原文和译文语言。');return}
  send('change');
}
$('from').onchange=$('to').onchange=change;
$('swap').onclick=()=>{const temp=$('from').value;$('from').value=$('to').value;$('to').value=temp;change()};
for(const id of ['both','only'])$(id).onclick=()=>{if(mode!==id){mode=id;change()}};
$('auto').onchange=async()=>{
  if(!current)return;
  const on=$('auto').checked;
  try{
    if(on){
      const url=new URL(current.origin);
      if(!await chrome.permissions.request({origins:[url.protocol+'//'+url.hostname+'/*']})){
        $('auto').checked=false;status('未授权，不会自动翻译本站。');return;
      }
    }
    await send(on?'autoOn':'autoOff');
    await listSites();
  }catch{$('auto').checked=!on;status('无法修改本站权限，请检查 Chrome 扩展设置。')}
};
$('pack').onclick=()=>prepare(false);
async function prepare(startAfter){
  if(!globalThis.Translator){status('本机 Chrome 不支持内置翻译。请使用支持此功能的桌面版本。');return}
  if(busy)return;
  download=new AbortController();
  const signal=download.signal;
  let stalled=false,timeout;
  const rearm=()=>{
    clearTimeout(timeout);
    timeout=setTimeout(()=>{stalled=true;download?.abort()},60000);
  };
  rearm();
  let prepared=false;
  $('pack').disabled=true;busy=true;paint();
  const {from,to}=options();
  try{
    status('正在检查语言包，请保持此窗口打开…');
    const t=await Translator.create({signal,sourceLanguage:from,targetLanguage:to,monitor(m){
      m.addEventListener('downloadprogress',e=>{if(signal.aborted)return;rearm();status('正在准备语言包 '+Math.round(e.loaded*100)+'%，请保持窗口打开。')});
    }});
    t.destroy();signal.throwIfAborted();prepared=true;needsPack=false;status('语言包已就绪，可以翻译。');
  }catch{
    status(stalled?'下载长时间没有进度。请检查 Chrome 组件更新和网络后重试。':signal.aborted?'已取消本次准备。':'未能准备这组语言，请检查网络、设备支持和 Chrome 设置。')
  }
  finally{clearTimeout(timeout);download=null;$('pack').disabled=false;busy=false;paint()}
  if(prepared && startAfter)await send('start');
};
chrome.runtime.onMessage.addListener((msg,sender)=>{
  if(sender.tab?.id===current?.tab && msg.kind==='glide-progress' && !busy){
    running=msg.running;needsPack=msg.needsPack;status(msg.note);paint();
  }
});
(async()=>{
  const [tab]=await chrome.tabs.query({currentWindow:true,active:true});
  const saved=await chrome.storage.local.get(['simple','options']);
  $('simple').checked=!!saved.simple;
  if(saved.options)setOptions(saved.options);
  shortcut=(await chrome.commands.getAll()).find(c=>c.name==='toggle-translation')?.shortcut||'';
  await listSites();
  if(!tab?.url || !/^https?:\/\//i.test(tab.url)){status('请切换到普通网页。Chrome 内部页面不支持翻译。');paint();return}
  current={tab:tab.id,origin:new URL(tab.url).origin};
  $('host').textContent=current.origin;
  await chrome.action.setBadgeText({tabId:tab.id,text:''});
  await send('info');
})().catch(()=>{status('无法访问此页，请刷新页面后重试。')});
