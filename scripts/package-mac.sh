#!/bin/bash
# Build in a fresh staging directory; never read or modify the user's Pi installation.
set -euo pipefail
[[ $(uname -s)/$(uname -m) == Darwin/arm64 ]] || { echo 'Native Apple Silicon macOS required' >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd); cd "$root"
[[ $(git -C backend rev-parse HEAD) == 867444aa64f64a5dd69efe74a620530fa5fd37ea ]] || { echo 'Initialize the pinned backend submodule first.' >&2; exit 1; }
export COPYFILE_DISABLE=1
mkdir -p dist
work=$(mktemp -d "${TMPDIR:-/tmp}/pi-mac-pack.XXXXXX"); trap 'rm -rf "$work"' EXIT
app="$work/Pi Desktop.app"; res="$app/Contents/Resources"; rt="$res/runtime"; rel="$rt/install/releases/1.8.0"
mkdir -p "$app/Contents/MacOS" "$rel" "$rt/bin" "$res/Notices/tools" "$work/dl"
cd "$work/dl"
node=node-v24.22.1-darwin-arm64; rg=ripgrep-16.0.0-aarch64-apple-darwin; fd=fd-v10.5.2-aarch64-apple-darwin
fetch() {
    local cached=${PI_MAC_DOWNLOAD_CACHE:+"$PI_MAC_DOWNLOAD_CACHE/$2"}
    if [[ -n "$cached" && -f "$cached" ]]; then cp "$cached" "$2"
    else curl --fail --location --silent --show-error --connect-timeout 15 --retry 3 --proto '=https' "$1" -o "$2"
    fi
}
fetch "https://nodejs.org/dist/v24.22.1/$node.tar.gz" "$node.tar.gz"
fetch "https://github.com/BurntSushi/ripgrep/releases/download/16.0.0/$rg.tar.gz" "$rg.tar.gz"
fetch "https://github.com/sharkdp/fd/releases/download/v10.5.2/$fd.tar.gz" "$fd.tar.gz"
shasum -a 256 -c "$root/locks/node-sha256.txt"; shasum -a 256 -c "$root/locks/tools-sha256.txt"
for pkg in "$node" "$rg" "$fd"; do tar xzf "$pkg.tar.gz"; done
cp "$node/bin/node" "$rt/bin/node"; cp "$node/LICENSE" "$res/Notices/Node-LICENSE"; cp "$rg/rg" "$rt/bin/rg"; cp "$fd/fd" "$rt/bin/fd"
for pkg in "$rg" "$fd"; do mkdir "$res/Notices/tools/$pkg"; for file in "$pkg"/{LICENSE*,COPYING*,UNLICENSE*,NOTICE*}; do [[ ! -f $file ]] || cp "$file" "$res/Notices/tools/$pkg/"; done; done
export PATH="$work/dl/$node/bin:$PATH"
cp "$root/locks/"{metadata.json,package-lock.json,package.json} "$rel/"; printf '1.8.0\n' > "$rt/install/current-version"
(cd "$rel" && npm ci --ignore-scripts --no-fund --no-audit --registry=https://registry.npmjs.org/)
install -m 755 "$root/scripts/pi" "$rt/bin/pi"; cp -R "$root/third-party/." "$res/Notices/"
cd "$root/frontend"; swift build --disable-automatic-resolution --arch arm64 -c release
bin=$(swift build --arch arm64 -c release --show-bin-path)
install -m 755 "$bin/PiDesktop" "$app/Contents/MacOS/PiDesktop"; strip -S "$app/Contents/MacOS/PiDesktop"
cp Info.plist "$app/Contents/"; cp -R "$bin/SwiftMath_SwiftMath.bundle" "$res/"; cp -R Artwork/Frost "$res/"; cp Artwork/PiSnow.icns *.ts *.mjs "$res/"
# Only reviewed assets, extensions and skills; never copy an installed app or user config.
mkdir -p "$res/Fonts" "$res/DesktopExtensions/fast" "$res/DesktopSkills/model-output"
cp Fonts/InstrumentSerif-Regular.ttf 'Fonts/Inter_opsz,wght.ttf' Fonts/JetBrainsMono_wght.ttf Fonts/NotoSansSC_wght.ttf "$res/Fonts/"
cp "$root/desktop-extensions/"{session-writer-lock.ts,token-speed.ts,del.ts,compaction.ts} "$res/DesktopExtensions/"
cp "$root/desktop-extensions/fast/index.ts" "$res/DesktopExtensions/fast/"
cp "$root/desktop-skills/model-output/SKILL.md" "$res/DesktopSkills/model-output/"
find "$app" -name .DS_Store -delete
codesign --force --sign - "$app"; codesign --verify --deep --strict "$app"
(cd "$work" && /usr/bin/ditto -c -k --norsrc --keepParent 'Pi Desktop.app' Pi-Desktop-macOS-arm64.zip)
mv "$work/Pi-Desktop-macOS-arm64.zip" "$root/dist/"
cd "$root/dist"; shasum -a 256 Pi-Desktop-macOS-arm64.zip > SHA256SUMS; shasum -a 256 -c SHA256SUMS
