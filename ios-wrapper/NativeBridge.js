(function(){
"use strict";
const handler=window.webkit.messageHandlers.quinta;
const ask=(op,extra={})=>handler.postMessage({op,...extra});
window.__quintaNative=true;
window.__quintaInteracted=false;
const keys=new Set(["quinta2_settings_v1","quinta2_last_number_v1"]);
const saved=window.__quintaSaved||{};
function save(key,value){if(keys.has(String(key)))ask("save",{key:String(key),value}).catch(()=>{});}
try{
 const storage=window.localStorage;
 const set=Storage.prototype.setItem,remove=Storage.prototype.removeItem,clear=Storage.prototype.clear;
 for(const key of keys){
  if(typeof saved[key]==="string")set.call(storage,key,saved[key]);
  else {const value=storage.getItem(key);if(value!==null)save(key,value);}
 }
 Storage.prototype.setItem=function(key,value){const result=set.call(this,key,value);if(this===storage)save(key,String(value));return result;};
 Storage.prototype.removeItem=function(key){const result=remove.call(this,key);if(this===storage)save(key,null);return result;};
 Storage.prototype.clear=function(){const result=clear.call(this);if(this===storage)for(const key of keys)save(key,null);return result;};
}catch(_){
 const data=Object.assign(Object.create(null),saved);
 const storage={getItem:k=>Object.prototype.hasOwnProperty.call(data,k)?data[k]:null,
  setItem(k,v){data[k]=String(v);save(k,data[k]);},removeItem(k){delete data[k];save(k,null);},
  clear(){for(const k of Object.keys(data)){delete data[k];save(k,null);}},
  key:i=>Object.keys(data)[i]??null,get length(){return Object.keys(data).length;}};
 try{Object.defineProperty(window,"localStorage",{value:storage,configurable:true});}catch(_){}
}
for(const event of ["pointerdown","touchstart","keydown","click","input","change"]){
 document.addEventListener(event,e=>{if(e.isTrusted)window.__quintaInteracted=true;},{capture:true,passive:true});
}
try{Object.defineProperty(navigator,"standalone",{value:true,configurable:true});}catch(_){}
let insets=null,started=false,complete=false;
function applyInsets(){
 if(!document.documentElement||!insets)return;
 for(const edge of ["top","bottom","left","right"]){
  document.documentElement.style.setProperty("--quinta-safe-"+edge,Math.max(0,Number(insets[edge])||0)+"px");
 }
}
window.__quintaInsets=value=>{if(value&&value.width>0&&value.height>0){insets=value;applyInsets();}};
const nextFrame=()=>new Promise(resolve=>requestAnimationFrame(resolve));
function sample(){
 const ids=[".topbar",".card","#number","#leftBtn","#rightBtn","#nextBtn"];
 const geometry=ids.map(selector=>{const element=document.querySelector(selector);if(!element)return null;
  const r=element.getBoundingClientRect();return [r.x,r.y,r.width,r.height];});
 return [innerWidth,innerHeight,...geometry.flatMap(x=>x||[0,0,0,0]),...["top","bottom","left","right"].map(k=>insets?.[k]??0)];
}
async function begin(){
 if(started||complete||document.readyState==="loading")return;
 started=true;
 try{
  const until=performance.now()+550;
  let last=null,consistent=0;
  while(!complete&&performance.now()<until){
   window.__quintaInsets(await ask("insets"));
   await nextFrame();
   const current=sample();
   if(last&&current.every((value,i)=>Math.abs(value-last[i])<.5)&&insets?.top>0&&innerWidth>0&&document.querySelector("#number")?.getBoundingClientRect().width>0)consistent++;else consistent=0;
   last=current;
   if(consistent>=2){
    const reply=await ask("ready",{insets});
    if(reply.accepted){complete=true;return;}
    window.__quintaInsets(reply.insets);consistent=0;
   }
  }
 }catch(_){}
 finally{started=false;}
}
window.__quintaBegin=begin;
ask("insets").then(window.__quintaInsets).catch(()=>{});
document.addEventListener("DOMContentLoaded",()=>{applyInsets();begin();},{once:true});
window.addEventListener("load",begin,{once:true});
window.addEventListener("resize",()=>{if(!complete)begin();});
const originalFetch=window.fetch.bind(window);
window.fetch=async function(input,init){
 const u=new URL(typeof input==="string"?input:(input.url||input.href),location.href);
 const method=(init?.method||input?.method||"GET").toUpperCase();
 if(method==="GET"&&u.protocol==="file:"&&u.pathname===new URL("version.json",location.href).pathname){
  const v=await ask("version");
  return new Response(JSON.stringify(v),{status:200,headers:{"Content-Type":"application/json"}});
 }
 return originalFetch(input,init);
};
window.__quintaUpdate=async function(version,auto){
 if(auto&&window.__quintaInteracted)return "deferred";
 await ask("stage",{version});
 if(auto&&window.__quintaInteracted)return "deferred";
 const r=await ask("activate",{version,auto});
 return r.activated?"activated":"deferred";
};
function decode(base64){return Uint8Array.from(atob(base64),c=>c.charCodeAt(0));}
async function encode(blob){
 const bytes=new Uint8Array(await blob.arrayBuffer());
 let binary="";
 for(let i=0;i<bytes.length;i+=0x6000)binary+=String.fromCharCode(...bytes.subarray(i,i+0x6000));
 return btoa(binary);
}
async function pool(items,action){
 const queue=[...items],result=[];
 async function worker(){while(queue.length){const item=queue.shift();result.push(await action(item));}}
 await Promise.all(Array.from({length:Math.min(6,queue.length)},worker));
 return result;
}
let audioBusy=false, voiceToken=0;
let audioNames=new Set(Array.isArray(window.__quintaAudioNames)?window.__quintaAudioNames:[]);
window.__quintaAudio={
 count(){return audioNames.size;},
 has(name){return audioNames.has(name);},
 play(name,onDone){
  if(!audioNames.has(name))return false;
  const token=++voiceToken;
  ask("audioPlay",{name}).then(result=>{
   if(token===voiceToken&&typeof onDone==="function")onDone(result.completed===true);
  }).catch(()=>{if(token===voiceToken&&typeof onDone==="function")onDone(false);});
  return true;
 },
 stop(){voiceToken++;ask("audioStop").catch(()=>{});},
 async load(){const {names}=await ask("audioList");audioNames=new Set(names);return [];},
 async save(clips){
  if(audioBusy)throw Error("Audio import busy");audioBusy=true;
  try{
   await ask("audioBegin",{names:clips.map(c=>c.name)});
   for(const clip of clips)await ask("audioPut",{name:clip.name,data:await encode(clip.blob)});
   const result=await ask("audioCommit");audioNames=new Set(result.names||clips.map(c=>c.name));
  }catch(e){await ask("audioAbort").catch(()=>{});throw e;}finally{audioBusy=false;}
 },
 async clear(){if(audioBusy)throw Error("Audio import busy");this.stop();await ask("audioClear");audioNames.clear();}
};
})();
