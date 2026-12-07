import { SettingsManager, resolveModelScopeWithDiagnostics, type ExtensionAPI, type ScopedModel } from '@earendil-works/pi-coding-agent';

// Desktop RPC adapter, pinned to Pi 1.8.0. CLI exposes get_available_models but no
// scope setter. In this release ctx.scopedModels returns AgentSession's actual array.
// Refuse edits if it is ever replaced by an immutable/copy-on-read SDK snapshot.
export default function (pi: ExtensionAPI) {
  let selection:string[]|null=null, initialized=false, dirty=false;
  pi.on('session_start',()=>{initialized=false;selection=null;dirty=false;});
  pi.registerCommand('pi-desktop-scope',{description:'Desktop model scope editor',handler:async(raw,ctx)=>{
    if(ctx.mode!=='rpc')return;
    let request: string | undefined;
    const emit=(payload:object)=>ctx.ui.setStatus('pi-desktop:scope-editor',JSON.stringify({request,...payload}));
    const settings=()=>SettingsManager.create(ctx.cwd,undefined,{projectTrusted:ctx.isProjectTrusted()});
    const key=(m:{provider:string,id:string})=>`${m.provider}/${m.id}`;
    const row=(m:{provider:string,id:string,name:string})=>({provider:m.provider,id:m.id,name:m.name});
    try{
      const input=JSON.parse(Buffer.from(raw.trim(),'base64').toString('utf8'));
      const {op,id,targets}=input;
      request=input.request;
      if(op!=='get' && (!ctx.isIdle() || ctx.hasPendingMessages()))throw Error('请等待当前任务和队列结束');
      const models=ctx.modelRegistry.getAvailable(), all=models.map(key), byId=new Map(models.map(m=>[key(m),m]));
      const live=ctx.scopedModels;
      if(!initialized){selection=live.length?live.map(s=>key(s.model)):null;
        if(!live.length){const sm=settings();if(sm.drainErrors().length)throw Error('无法读取已配置的范围');const patterns=sm.getEnabledModels();if(patterns?.length){const r=await resolveModelScopeWithDiagnostics(patterns,{getAvailable:async()=>models} as Parameters<typeof resolveModelScopeWithDiagnostics>[1]);selection=[...new Set([...r.scopedModels.map(s=>key(s.model)),...r.diagnostics.filter(d=>d.code==='no-match').map(d=>d.pattern)])];}}
        initialized=true;}
      let ids=selection===null?[...all]:[...selection];
      if(op==='save'){
        const sm=settings();if(sm.drainErrors().length)throw Error('读取设置失败，未覆盖原配置');
        const allEnabled=ids.length===all.length && ids.every(k=>byId.has(k));
        sm.setEnabledModels(selection===null || allEnabled?undefined:ids);await sm.flush();const errs=sm.drainErrors();if(errs.length)throw errs[0].error;
        dirty=false;
      }else if(op!=='get'){
        if(!Array.isArray(live) || ctx.scopedModels!==live || Object.isFrozen(live))throw Error('此 Pi 版本不支持实时编辑模型范围');
        if(['toggle','provider','up','down'].includes(op) && !byId.has(id) && !ids.includes(id))throw Error('模型列表已变化，请重新打开');
        const set=new Set(ids);
        if(op==='up'||op==='down'){const i=ids.indexOf(id),j=i+(op==='up'?-1:1);if(selection!==null && i>=0 && j>=0 && j<ids.length)[ids[i],ids[j]]=[ids[j],ids[i]];}
        else if(op==='toggle'){if(set.has(id))set.delete(id);else set.add(id);ids=[...set];}
        else if(op==='all'||op==='clear'||op==='provider'){
          const chosen=op==='provider'?models.filter(m=>m.provider===byId.get(id)?.provider).map(key):Array.isArray(targets)?targets.filter(k=>byId.has(k)||set.has(k)):op==='clear'?ids:all;
          const remove=op==='clear'||(op==='provider'&&chosen.every(k=>set.has(k)));for(const k of chosen){if(remove)set.delete(k);else set.add(k)}ids=[...set];
        }else throw Error('未知范围操作');
        const enabled=ids.filter(k=>byId.has(k));const effective=enabled.length===all.length?[]:enabled.map(k=>({model:byId.get(k)!}));
        const old=[...live];(live as ScopedModel[]).splice(0,live.length,...effective);
        if(ctx.scopedModels.map(s=>key(s.model)).join('\n')!==effective.map(s=>key(s.model)).join('\n')){(live as ScopedModel[]).splice(0,live.length,...old);throw Error('Pi 未应用模型范围');}
        const next=ids.length===all.length && enabled.length===all.length?null:ids;
        if(JSON.stringify(selection)!==JSON.stringify(next))dirty=true;
        selection=next;
      }
      const scope=ctx.scopedModels.map(s=>row(s.model));ctx.ui.setStatus('pi-desktop:model-scope',JSON.stringify(scope));
      emit({ok:true,models:models.map(row),enabled:selection??all,scope,dirty,saved:op==='save'});
    }catch(e){emit({ok:false,error:String(e)});}
  }});
}
