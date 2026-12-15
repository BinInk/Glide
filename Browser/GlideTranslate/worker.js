'use strict';
// activeTab access follows the action or its keyboard command. No page text
// passes through the service worker. Only explicit origin opt-ins persist.
const defaults = {from:'en',to:'zh',mode:'both'};
const siteKey = origin=>'site:'+origin;
const pattern = url=>url.protocol+'//'+url.hostname+'/*';
const scriptID = async origin=>'site-'+Array.from(new Uint8Array(await crypto.subtle.digest(
  'SHA-256',new TextEncoder().encode(origin))),n=>n.toString(16).padStart(2,'0')).join('');
async function site(tab, expected) {
  const t=await chrome.tabs.get(tab);
  if(!t.url || !/^https?:\/\//i.test(t.url)) throw Error('请在普通网页中打开 Glide。');
  const u=new URL(t.url);
  if(expected && expected!==u.origin) throw Error('页面已切换，请重新打开 Glide。');
  return u;
}
async function preferences(url) {
  const key=siteKey(url.origin), store=await chrome.storage.local.get([key,'options']);
  return {options:store[key]||store.options||defaults,auto:!!store[key]};
}
async function optIn(url,options) {
  const id=await scriptID(url.origin),matches=[pattern(url)];
  if(!await chrome.permissions.contains({origins:matches})) throw Error('未获得本网站授权。');
  const registration={id,matches,js:['reader.js'],runAt:'document_idle',persistAcrossSessions:true};
  if(!(await chrome.scripting.getRegisteredContentScripts({ids:[id]})).length) {
    await chrome.scripting.registerContentScripts([registration]);
  }
  await chrome.storage.local.set({[siteKey(url.origin)]:options});
}
async function optOut(url) {
  const id=await scriptID(url.origin);
  await chrome.storage.local.remove(siteKey(url.origin));
  if((await chrome.scripting.getRegisteredContentScripts({ids:[id]})).length)
    await chrome.scripting.unregisterContentScripts({ids:[id]});
  const keys=Object.keys(await chrome.storage.local.get(null)).filter(k=>k.startsWith('site:'));
  if(!keys.some(k=>pattern(new URL(k.slice(5)))===pattern(url)) &&
     !chrome.runtime.getManifest().host_permissions?.includes(pattern(url)))
    await chrome.permissions.remove({origins:[pattern(url)]});
}
async function read(tab,url,message){
  try {
    await chrome.scripting.executeScript({target:{tabId:tab},files:['reader.js']});
    const result=await chrome.tabs.sendMessage(tab,{kind:'glide-reader',origin:url.origin,...message},{frameId:0});
    if(!result || result.error)throw Error(result?.error||'当前页面不可用。');
    return result;
  } catch(e) {
    if(/cannot access|extensions gallery|chrome:\/\//i.test(e.message)) throw Error('Chrome 不允许在此页面翻译。');
    throw e;
  }
}
async function handle({tab,origin,action,options}) {
  if(action==='forget') {
    if((await chrome.storage.local.get(siteKey(origin)))[siteKey(origin)])await optOut(new URL(origin));
    return {auto:false};
  }
  const url=await site(tab,origin);
  const saved=await preferences(url);
  options=options||saved.options;
  if(action==='info')return {...saved,origin:url.origin,...await read(tab,url,{action})};
  if(action==='autoOff') {
    // Releasing optional host access must not depend on an injectable document.
    await optOut(url);return {auto:false};
  }
  if(action==='autoOn')await optIn(url,options);
  if(['start','autoOn','change'].includes(action)) {
    if(saved.auto)await chrome.storage.local.set({[siteKey(url.origin)]:options});
    await chrome.storage.local.set({options});
  }
  const result=await read(tab,url,{action:action==='autoOn'?'start':action,options});
  return {...result,auto:action==='autoOn'||saved.auto};
}
chrome.runtime.onMessage.addListener((msg,sender,respond)=>{
  if(sender.id!==chrome.runtime.id || sender.url!==chrome.runtime.getURL('menu.html'))return;
  handle(msg).then(respond).catch(e=>respond({error:e.message}));return true;
});
chrome.commands.onCommand.addListener(async (name,tab)=>{
  if(name!=='toggle-translation')return;
  if(!tab?.id)[tab]=await chrome.tabs.query({active:true,lastFocusedWindow:true});
  if(!tab?.id)return;
  try{
    const result=await handle({tab:tab.id,action:'toggle'});
    await chrome.action.setBadgeText({tabId:tab.id,text:result.needsPack||(!result.running && result.note)?'!':''});
  }catch{ await chrome.action.setBadgeText({tabId:tab.id,text:'!'}); }
});
chrome.permissions.onRemoved.addListener(async perms=>{
  if(!perms.origins?.length)return;
  for(const key of Object.keys(await chrome.storage.local.get(null)).filter(k=>k.startsWith('site:'))){
    const u=new URL(key.slice(5));
    if(!await chrome.permissions.contains({origins:[pattern(u)]}))await optOut(u);
  }
});
