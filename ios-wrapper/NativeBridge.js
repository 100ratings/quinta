(function(){
"use strict";
const handler=window.webkit.messageHandlers.quinta;
const ask=(op,extra={})=>handler.postMessage({op,...extra});
window.__quintaNative=true;
window.__quintaInteracted=false;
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
 if(method==="GET"&&u.origin===location.origin&&u.pathname==="/version.json"){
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
})();
