#!/bin/bash
# Model round trip across separate processes and AppKit window notifications. No Pi or real sessions.
set -euo pipefail
cd "$(dirname "$0")/.."
export D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
python3 - <<'PY'
import os,pathlib
p=pathlib.Path(os.environ['D']);s=pathlib.Path('Workspace.swift').read_text()
for a,b in [('let store=home.appendingPathComponent("Library/Application Support/PiDesktopMac")','let store=URL(fileURLWithPath:ProcessInfo.processInfo.environment["D"]!)'),('let home=FileManager.default.homeDirectoryForCurrentUser','let home=URL(fileURLWithPath:ProcessInfo.processInfo.environment["D"]!)'),('UserDefaults.standard','UserDefaults(suiteName:"RestoreTest-"+store.lastPathComponent)!')]:
 assert a in s,a;s=s.replace(a,b)
(p/'Workspace.swift').write_text(s)
PY
cp Tests/Reopen.swift "$D/main.swift"; swiftc "$D/Workspace.swift" ChatImage.swift WindowMemory.swift "$D/main.swift" -o "$D/test"
for step in write read clear window; do "$D/test" "$step"; done
