// No credentials, no prompt. Use from either OS: node windows/check-rpc.mjs <node> <cli.js>
// or node windows/check-rpc.mjs <pi.exe>. Pass full paths. This is not a WPF test.
import {spawn} from 'node:child_process';
import {mkdtempSync,mkdirSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {strict as assert} from 'node:assert';
const input=process.argv.slice(2); if(input.length<1||input.length>2)throw Error('Usage: node windows/check-rpc.mjs <node.exe> <cli.js> | <pi.exe>');
const [exe,...args]=input.map(p=>resolve(p)); const root=mkdtempSync(join(tmpdir(),'pi-win-rpc-')); const cwd=join(root,'中文 project');mkdirSync(cwd);
const env={};for(const [k,v] of Object.entries(process.env))if(/^(path|systemroot|windir|comspec|pathext|temp|tmp|tmpdir)$/i.test(k))env[k]=v;
Object.assign(env,{HOME:root,USERPROFILE:root,APPDATA:join(root,'Roaming'),LOCALAPPDATA:join(root,'Local'),PI_CODING_AGENT_DIR:join(root,'agent'),PI_OFFLINE:'1',PI_DESKTOP_RPC:'1',NO_COLOR:'1'});
args.push('--mode','rpc','--no-session');for(const f of ['model-scope','scope-editor','queue-control','session-share'])args.push('-e',fileURLToPath(new URL(`../frontend/${f}.ts`,import.meta.url)));
const child=spawn(exe,args,{cwd,env,windowsHide:true,stdio:'pipe'});let err='',buf='',fault,timer,seen=new Set();
const fail=e=>{fault??=e;child.kill();};child.stderr.setEncoding('utf8').on('data',s=>{err=(err+s).slice(-3500);});child.stdin.on('error',fail);
child.stdout.setEncoding('utf8').on('data',s=>{try{buf+=s;let i;while((i=buf.indexOf('\n'))!==-1){const raw=buf.slice(0,i);buf=buf.slice(i+1);if(!raw.trim())continue;const x=JSON.parse(raw);if(x.type!=='response'||!['state','commands'].includes(x.id))continue;assert.equal(x.success,true,x.error);if(x.id==='commands'){const n=new Set(x.data.commands.map(c=>c.name));for(const v of ['tree','scope','cancel-guide','share'])assert(n.has('pi-desktop-'+v),'missing bridge: '+v);}seen.add(x.id);if(seen.size===2)child.stdin.end();}}catch(e){fail(e);}});
try{const result=new Promise((ok,no)=>{child.once('error',no);child.once('close',(code,signal)=>ok({code,signal}));});timer=setTimeout(()=>fail(Error('RPC/EOF timeout')),30000);child.stdin.write('{"type":"get_state","id":"state"}\n{"type":"get_commands","id":"commands"}\n');const r=await result;if(fault)throw fault;assert.equal(r.code,0,JSON.stringify(r));assert.equal(seen.size,2);console.log('PASS: get_state + four bridge registrations + clean EOF. No inference or GUI test.');}catch(e){console.error(String(e),err);process.exitCode=1;}finally{clearTimeout(timer);rmSync(root,{recursive:true,force:true,maxRetries:3,retryDelay:150});}
