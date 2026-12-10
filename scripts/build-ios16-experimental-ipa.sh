#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -f "$work/Reynard.ipa"' EXIT

# The standard upstream package has no root helper. It is an experimental
# input for TrollStore on iOS 16, which upstream does not document supporting.
curl --fail --location --retry 3 \
  https://github.com/minh-ton/reynard-browser/releases/download/0.19.0/Reynard.ipa \
  --output "$work/Reynard.ipa"
(cd "$work" && echo '929719d1e0f2548ef1a18b5bf96002622d8df215d3dd3ff58205049657815407  Reynard.ipa' | shasum -a 256 -c -)
unzip -q "$work/Reynard.ipa" -d "$work"
app="$work/Payload/Reynard.app"
main="$app/Reynard"
helper="$app/PlugIns/Reynard Helper.appex/Reynard Helper"
xul="$app/Frameworks/XUL"
shell="$app/Frameworks/ChatGPTShell.dylib"
test -s "$main"
test -s "$helper"
test -s "$xul"
test -z "$(find "$app" -iname '*ptrace_jit*' -print -quit)"
xul_digest=$(shasum -a 256 "$xul" | cut -d' ' -f1)

# The ordinary upstream IPA ships these two executables unsigned.
for exe in "$main" "$helper"; do
  if otool -l "$exe" | grep -F 'cmd LC_CODE_SIGNATURE' >/dev/null; then
    echo "Unexpected signature in standard upstream package: $exe" >&2
    exit 1
  fi
done

xcrun --sdk iphoneos clang -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" \
  -arch arm64 -miphoneos-version-min=16.0 -fobjc-arc -fblocks -O2 -dynamiclib \
  -install_name '@rpath/ChatGPTShell.dylib' \
  -framework Foundation -framework UIKit -framework CoreGraphics \
  -framework QuartzCore -framework AVFoundation -framework MediaPlayer -lsqlite3 \
  "$root"/src/*.m -o "$shell"
python3 scripts/inject.py "$main"
python3 scripts/rebrand.py "$app"
python3 scripts/icon.py "$app"
cp "$app/AppIcon60x60@3x.png" "$app/StartupLoaderIcon.png"
plutil -replace MinimumOSVersion -string 16.0 "$app/Info.plist"

manifest="$app/Frameworks/GeckoView.framework/Frameworks/extensions/readerview/manifest.json"
python3 - "$manifest" web/chatgpt-app-shell.js <<'PY'
import json
import shutil
import sys
from pathlib import Path

manifest, source = map(Path, sys.argv[1:])
target = manifest.with_name(source.name)
assert not target.exists()
shutil.copyfile(source, target)
data = json.loads(manifest.read_text())
data["version"] = "1.0.132"
data["content_scripts"].append({
    "matches": ["https://chatgpt.com/*", "https://www.chatgpt.com/*", "https://chat.openai.com/*"],
    "js": [source.name],
    "run_at": "document_start",
})
manifest.write_text(json.dumps(data, indent=2) + "\n")
PY

# Ad hoc code signatures with no extra entitlements. Leave Gecko and its
# ordinary app extension untouched.
ldid -S "$shell"
ldid -S "$main"
test -z "$(ldid -e "$main")"
test -z "$(ldid -e "$shell")"
test "$(shasum -a 256 "$xul" | cut -d' ' -f1)" = "$xul_digest"
for exe in "$main" "$helper" "$xul" "$shell"; do
  test "$(lipo -archs "$exe")" = arm64
  if otool -L "$exe" | grep -E '(/var/jb/|\.jbroot/|libroot\.|libhooker\.|ellekit\.|CydiaSubstrate)' >/dev/null; then
    echo "Unexpected jailbreak dependency: $exe" >&2
    exit 1
  fi
done
cmp web/chatgpt-app-shell.js "$(dirname "$manifest")/chatgpt-app-shell.js"

dest="$root/out/experimental-ipa"
name=ChatGPT-Gecko-iOS16-unsigned-experimental.ipa
mkdir -p "$dest"
(cd "$work" && zip -qyr "$dest/$name" Payload)
unzip -t "$dest/$name" >/dev/null
(cd "$dest" && shasum -a 256 "$name" > SHA256SUMS)
