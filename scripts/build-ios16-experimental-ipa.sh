#!/usr/bin/env bash
set -euo pipefail
shell_source="$(realpath "${1:?provide the compiled arm64 ChatGPTShell.dylib}")"
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -f "$work/Reynard.ipa"' EXIT

# The standard upstream package has no root helper. It is an experimental
# input for TrollStore on iOS 16, which upstream does not document supporting.
curl --fail --location --retry 3 \
  https://github.com/minh-ton/reynard-browser/releases/download/0.19.0/Reynard.ipa \
  --output "$work/Reynard.ipa"
(cd "$work" && echo '929719d1e0f2548ef1a18b5bf96002622d8df215d3dd3ff58205049657815407  Reynard.ipa' | sha256sum -c -)
unzip -q "$work/Reynard.ipa" -d "$work"
app="$work/Payload/Reynard.app"
main="$app/Reynard"
helper="$app/PlugIns/Reynard Helper.appex/Reynard Helper"
xul="$app/Frameworks/XUL"
shell="$app/Frameworks/ChatGPTShell.dylib"
test -z "$(find "$app" -iname '*ptrace_jit*' -print -quit)"
xul_digest=$(sha256sum "$xul" | cut -d' ' -f1)

# The ordinary upstream IPA ships these two executables unsigned.
python3 - "$main" "$helper" <<'PY'
import sys
import lief

for path in sys.argv[1:]:
    parsed = lief.MachO.parse(path)
    assert parsed and all(not item.has_code_signature for item in parsed), path
PY

install -m 755 "$shell_source" "$shell"
python3 scripts/inject.py "$main"
python3 scripts/rebrand.py "$app"
python3 scripts/icon.py "$app"
cp "$app/AppIcon60x60@3x.png" "$app/StartupLoaderIcon.png"

manifest="$app/Frameworks/GeckoView.framework/Frameworks/extensions/readerview/manifest.json"
python3 - "$app/Info.plist" "$manifest" web/chatgpt-app-shell.js <<'PY'
import json
import plistlib
import shutil
import sys
from pathlib import Path

info_path, manifest, source = map(Path, sys.argv[1:])
info = plistlib.loads(info_path.read_bytes())
info["MinimumOSVersion"] = "16.0"
info_path.write_bytes(plistlib.dumps(info, sort_keys=False))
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
ldid -S "$main"
test -z "$(ldid -e "$main")"
test -z "$(ldid -e "$shell")"
test "$(sha256sum "$xul" | cut -d' ' -f1)" = "$xul_digest"
python3 - "$main" "$helper" "$xul" "$shell" <<'PY'
import re
import sys
import lief

jailbreak_path = re.compile(r"/var/jb/|\.jbroot/|libroot\.|libhooker\.|ellekit\.|CydiaSubstrate")
for path in sys.argv[1:]:
    parsed = lief.MachO.parse(path)
    assert parsed and len(parsed) == 1, path
    binary = parsed.at(0)
    assert binary.header.cpu_type == lief.MachO.Header.CPU_TYPE.ARM64, path
    assert all(not jailbreak_path.search(dep.name) for dep in binary.libraries), path
PY
cmp web/chatgpt-app-shell.js "$(dirname "$manifest")/chatgpt-app-shell.js"

dest="$root/out/experimental-ipa"
name=ChatGPT-Gecko-iOS16-unsigned-experimental.ipa
mkdir -p "$dest"
(cd "$work" && zip -qyr "$dest/$name" Payload)
unzip -t "$dest/$name" >/dev/null
(cd "$dest" && sha256sum "$name" > SHA256SUMS)
