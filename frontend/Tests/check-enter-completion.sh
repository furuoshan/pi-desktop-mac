#!/bin/bash
# Test real menu search + Enter dispatch; no destructive command handlers are invoked.
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
python3 - "$d/main.swift" <<'PY'
from pathlib import Path
import sys,re,json
s=Path('Composer.swift').read_text(); logic=s[s.index('    private func rank('):s.index('    private var canSend:')]
w=Path('Workspace.swift').read_text(); names=set(re.findall(r'"([^"\n]+)"\s*:',next(x for x in w.splitlines() if 'let builtins=[' in x)))
a=Path.home()/'.pi/agent'; names.update(p.stem for p in (a/'prompts').glob('*.md'));names.update('skill:'+p.parent.name for p in (a/'skills').glob('*/SKILL.md'));names.update(['quota','fast','ultrafast','del']);assert {'model','thinking','compact','side','new'}<=names
Path(sys.argv[1]).write_text('''struct Command { let name:String }
let names='''+json.dumps(sorted(names))+'''
final class Channel { let commands=names.map{Command(name:$0)};var canWriteSession=true,browsingPrompts=false,draft="";var sends:[String]=[];func send(followUp:Bool=false){sends.append(draft)};func cancelLatestGuide()->Bool{false} }
final class Probe {let c=Channel();var index=0,choseSuggestion=false,hidden=false
'''+logic+'''}
var n=0
for name in names {for size in 1...name.count {let p=Probe(),prefix=String(name.prefix(size));let items=names.filter{$0.hasPrefix(prefix)};p.c.draft="/"+prefix;assert(p.choices.map{$0.name}==items);assert(p.key(36,false));let first="/"+items[0];if size==name.count{assert(p.c.sends==["/"+name])}else if first != "/"+prefix {assert(p.c.sends.isEmpty && p.c.draft==first);assert(p.key(36,false) && p.c.sends==[first])};let q=Probe();q.c.draft="/"+prefix;for _ in 0..<items.firstIndex(of:name)! {assert(q.key(125,false))};assert(q.key(36,false));assert(size==name.count ? q.c.sends==["/"+name] : q.c.sends.isEmpty && q.c.draft=="/"+name);n+=1}}
for raw in ["/","/unknown","/model gpt","/compact 请保留路径"] {let p=Probe();p.c.draft=raw;assert(p.key(36,false) && p.c.sends==[raw])}
let p=Probe();p.c.draft="/mode";assert(p.key(36,false) && p.c.draft=="/model" && p.c.sends.isEmpty);p.c.draft="/mode";assert(p.key(53,false) && p.key(36,false) && p.c.sends==["/mode"])
print("PASS:",names.count,"commands;",n,"command/prefix cases; /mode, Escape, arguments and unknown input")''')
PY
swift "$d/main.swift"
