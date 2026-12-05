#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
cp Tests/CommandInteractions.swift "$D/main.swift"; cp model-scope.ts queue-control.ts Tests/compact-fixture.ts "$D/"
# Isolate session files and preferences; disable quota polling. Keep the real Pi RPC,
# installed deletion extension, navigation bridge and production command dispatch.
python3 - <<'PY'
import os,pathlib
p=pathlib.Path(os.environ['D']);s=pathlib.Path('Workspace.swift').read_text()
for a,b in [('"-e",scopeBridge,"--session"','"-e",scopeBridge,"-e",store.appendingPathComponent("compact-fixture.ts").path,"--session"'),('let store=home.appendingPathComponent("Library/Application Support/PiDesktop")','let store=URL(fileURLWithPath:ProcessInfo.processInfo.environment["D"]!)'),('func tick(force:Bool=false){','func tick(force:Bool=false){if true{return};'),('UserDefaults.standard','UserDefaults(suiteName:"test-"+store.lastPathComponent)!'),('if chat.sideOf != nil{p.arguments?', 'if chat.sideOf == nil{p.arguments?.append(contentsOf:["--session-dir",store.path])};if chat.sideOf != nil{p.arguments?')]:
 assert a in s,a;s=s.replace(a,b)
(p/'Workspace.swift').write_text(s)
PY
swiftc "$D/Workspace.swift" ChatImage.swift "$D/main.swift" -o "$D/test"
"$D/test"
