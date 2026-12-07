import type { ExtensionAPI, ExtensionContext } from '@earendil-works/pi-coding-agent';
import { createHash, randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';

// The 20s window runs from the first output chunk to assistant message_end per turn.
// The tail after the last chunk adds elapsed time, not output tokens.
const WINDOW=20_000;
type Segment={ms:number;tokens:number};
type UIContext={mode?:string;ui:{setStatus:(key:string,text:string|undefined)=>void}};
export default function(pi:ExtensionAPI){
  let segments:Segment[]=[], duration=0, first:number|undefined;
  const firstTextWaits:number[]=[];let waitingSince:number|undefined;
  const emptySpeed='速度 · — tok/s',emptyLatency='平均首字 · —';
  let speedText='',latencyText='',cacheFile='',dirty=false,writeTimer:ReturnType<typeof setTimeout>|undefined;
  let writes=Promise.resolve();
  let activeSession:{id:string;file:string|undefined}|undefined, generation=0;
  // Bind observations to the running session, never to its account, provider,
  // model, quota, or the usage totals recorded elsewhere on this machine.
  const isActive=(ctx:ExtensionContext)=>ctx.hasUI && activeSession!==undefined &&
    activeSession.id===ctx.sessionManager.getSessionId() && activeSession.file===ctx.sessionManager.getSessionFile();
  const latencyLabel=()=>firstTextWaits.length?`平均首字 · ${(firstTextWaits.reduce((a,b)=>a+b,0)/firstTextWaits.length/1000).toFixed(2)} s`:emptyLatency;
  function flush(){
    if(writeTimer){clearTimeout(writeTimer);writeTimer=undefined;}
    if(!cacheFile || !dirty)return writes;dirty=false;
    const file=cacheFile, json=JSON.stringify({speed:speedText,waits:firstTextWaits});
    writes=writes.then(async()=>{const tmp=file+'.'+randomUUID()+'.tmp';try{await mkdir(dirname(file),{recursive:true,mode:0o700});await writeFile(tmp,json,{mode:0o600});await rename(tmp,file);}catch{await rm(tmp,{force:true}).catch(()=>{});}});return writes;
  }
  function checkpoint(){if(!cacheFile)return;dirty=true;if(!writeTimer){writeTimer=setTimeout(()=>{void flush();},1000);writeTimer.unref?.();}}

  function status(ctx:UIContext,key:'token-speed'|'first-text-latency',text:string){
    if(key==='token-speed')speedText=text;else latencyText=text;
    checkpoint();
    if(ctx.mode!=='tui'){ctx.ui.setStatus(key,text);return;}
    ctx.ui.setStatus('token-speed',[speedText,latencyText].filter(Boolean).join('   ·   '));
  }
  function begin(){first=undefined;waitingSince=performance.now();}
  function completed(ctx:UIContext,tokens:number,ms:number){
    segments.push({ms,tokens});duration+=ms;
    // Usage is per response. Keep the shortest suffix of whole responses covering
    // 20s; splitting the oldest one would require inventing a token distribution.
    while(segments.length>1 && duration-segments[0].ms>=WINDOW)duration-=segments.shift()!.ms;
    const rate=1000*segments.reduce((n,s)=>n+s.tokens,0)/duration;
    status(ctx,'token-speed',`速度 · ${rate.toFixed(rate>=1?0:1)} tok/s`);
  }
  pi.on('session_start',async(_,ctx)=>{
    const current=++generation, id=ctx.sessionManager.getSessionId(), file=ctx.sessionManager.getSessionFile();
    activeSession=undefined;
    await flush();
    if(current!==generation)return;
    cacheFile='';segments=[];duration=0;firstTextWaits.length=0;first=waitingSince=undefined;speedText=emptySpeed;latencyText=emptyLatency;
    if(!ctx.hasUI)return;
    if(id && file){
      cacheFile=join(process.env.PI_CODING_AGENT_DIR||join(homedir(),'.pi','agent'),'cache','token-speed',createHash('sha256').update(id).digest('hex')+'.json');
      try{
        const saved=JSON.parse(await readFile(cacheFile,'utf8'));
        if(current!==generation)return;
        if(typeof saved.speed==='string' && /^速度 · \d+(?:\.\d+)? tok\/s$/.test(saved.speed))speedText=saved.speed;
        if(Array.isArray(saved.waits))firstTextWaits.push(...saved.waits.filter((v:unknown)=>typeof v==='number' && Number.isFinite(v) && v>=0).slice(-5));latencyText=latencyLabel();
      }catch{/* New sessions have no measurements. */}
    }
    if(current!==generation)return;
    activeSession={id,file};
    if(ctx.mode==='tui'){ctx.ui.setStatus('first-text-latency',undefined);ctx.ui.setStatus('token-speed',speedText+'   ·   '+latencyText);}
    else{ctx.ui.setStatus('pi-desktop:metric-seed',JSON.stringify({id,waits:firstTextWaits,speed:speedText}));ctx.ui.setStatus('token-speed',speedText);ctx.ui.setStatus('first-text-latency',latencyText);}
  });
  pi.on('session_shutdown',()=>{
    generation++;activeSession=undefined;first=waitingSince=undefined;
    return flush();
  });
  pi.on('turn_start',(_,ctx)=>{if(isActive(ctx))begin();});
  function firstOutput(ctx:UIContext,at:number){
    if(waitingSince!==undefined){
      first=at;firstTextWaits.push(at-waitingSince);waitingSince=undefined;if(firstTextWaits.length>5)firstTextWaits.shift();
      status(ctx,'first-text-latency',latencyLabel());
    }
  }
  pi.on('message_update',({assistantMessageEvent:e},ctx)=>{
    if(!isActive(ctx))return;const at=performance.now();
    if(e.type==='thinking_start' || e.type==='toolcall_start')firstOutput(ctx,at);
    if(!('delta' in e) || typeof e.delta!=='string' || !e.delta)return;
    if(['text_delta','thinking_delta','toolcall_delta'].includes(e.type))firstOutput(ctx,at);
  });
  pi.on('message_end',async({message},ctx)=>{
    if(!isActive(ctx) || message.role!=='assistant')return;
    if(message.stopReason==='aborted' || message.stopReason==='error'){
      first=waitingSince=undefined;await flush();return;
    }
    const end=performance.now();
    if(message.content.some(b=>b.type==='toolCall' || (b.type==='text' && b.text) || (b.type==='thinking' && b.thinking)))firstOutput(ctx,end);
    // This is the provider-reported output for this assistant response only.
    const output=message.usage?.output;
    if(first!==undefined && end>first && Number.isSafeInteger(output) && output>0)completed(ctx,output,end-first);
    first=waitingSince=undefined;await flush();
  });
}
