#!/bin/bash
set -eu
PI_TEST_RUNTIME=$(cd "${1:?Pass the extracted Pi Desktop.app/Contents/Resources/runtime directory}" && pwd)
export PI_TEST_RUNTIME
cd "$(dirname "$0")/.."
export D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
export HOME="$D/home" PI_CODING_AGENT_DIR="$D/agent" PI_OFFLINE=1
mkdir -p "$HOME" "$PI_CODING_AGENT_DIR/prompts"
printf '%s\n\n%s' 'Research Problem' '$ARGUMENTS' > "$PI_CODING_AGENT_DIR/prompts/review.md"
cp Tests/CommandInteractions.swift "$D/main.swift"; cp model-scope.ts scope-editor.ts queue-control.ts Tests/compact-fixture.ts "$D/"
# Use the bundled Pi and extensions, but isolate state and load an offline fixture.
python3 - <<'PY'
import os,pathlib
p=pathlib.Path(os.environ['D']);s=pathlib.Path('Workspace.swift').read_text()
for a,b in [('"-e",scopeBridge,"--session"','"-e",scopeBridge,"-e",store.appendingPathComponent("compact-fixture.ts").path,"--session"'),('let store=home.appendingPathComponent("Library/Application Support/PiDesktopMac")','let store=URL(fileURLWithPath:ProcessInfo.processInfo.environment["D"]!)'),('let home=FileManager.default.homeDirectoryForCurrentUser','let home=URL(fileURLWithPath:ProcessInfo.processInfo.environment["HOME"]!)'),('Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/runtime", isDirectory: true)','URL(fileURLWithPath:ProcessInfo.processInfo.environment["PI_TEST_RUNTIME"]!,isDirectory:true)'),('func tick(force:Bool=false){','func tick(force:Bool=false){if true{return};'),('UserDefaults.standard','UserDefaults(suiteName:"test-"+store.lastPathComponent)!'),('if chat.sideOf != nil{p.arguments?', 'if chat.sideOf == nil{p.arguments?.append(contentsOf:["--session-dir",store.path])};if chat.sideOf != nil{p.arguments?')]:
 assert a in s,a;s=s.replace(a,b)
(p/'Workspace.swift').write_text(s)
PY
swiftc "$D/Workspace.swift" ChatImage.swift "$D/main.swift" -o "$D/test"
env -i PATH=/usr/bin:/bin HOME="$HOME" D="$D" PI_TEST_RUNTIME="$PI_TEST_RUNTIME" \
    PI_CODING_AGENT_DIR="$PI_CODING_AGENT_DIR" PI_OFFLINE=1 "$D/test"
