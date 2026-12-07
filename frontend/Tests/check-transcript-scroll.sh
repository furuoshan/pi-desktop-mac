#!/bin/bash
# Run on a Mac with a WindowServer. No prompts, credentials or saved sessions used.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product PiDesktop
build=$(swift build -c release --show-bin-path)
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
python3 - "$d" <<'PY'
from pathlib import Path
import sys
out=Path(sys.argv[1]);s=Path('PiDesktop.swift').read_text(); marker='@main struct PiDesktop: App';assert marker in s
(out/'Scene.swift').write_text(s.split(marker)[0]);(out/'main.swift').write_text(Path('Tests/TranscriptScroll.swift').read_text())
PY
ln -s "$PWD/Fonts" "$d/Fonts"; ln -s "$build/SwiftMath_SwiftMath.bundle" "$d/SwiftMath_SwiftMath.bundle"
swiftc -O -I "$build" "$d/main.swift" "$d/Scene.swift" ChatImage.swift Chrome.swift Composer.swift DirectorySheet.swift Frost.swift MathMessage.swift Theme.swift WindowMemory.swift Workspace.swift "$build/SwiftMath.o" -o "$d/scroll-test"
"$d/scroll-test" "${1:-90}"
