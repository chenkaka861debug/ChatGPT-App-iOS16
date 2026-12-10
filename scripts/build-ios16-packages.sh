#!/bin/bash
set -euo pipefail
root=$(pwd -P)
upstream_name=com.551uk.chatgptgecko_0.19.0-132
name="${upstream_name}+fix1"
rootless="$root/out/rootless/${name}_iphoneos-arm64.deb"
roothide="$root/out/roothide/${name}_iphoneos-arm64e.deb"
work="${RUNNER_TEMP:?}/chatgpt-package"
export PATH="$(brew --prefix coreutils)/libexec/gnubin:$(brew --prefix findutils)/libexec/gnubin:$(brew --prefix)/bin:$PATH"
mkdir -p "$work" "$(dirname "$rootless")" "$(dirname "$roothide")"

refresh_md5sums() {
    local tree=$1
    if test -f "$tree/DEBIAN/md5sums"; then
        (cd "$tree" && find . -path ./DEBIAN -prune -o -type f -printf '%P\0' | xargs -0 -r md5sum) > "$tree/DEBIAN/md5sums"
    fi
}

case "${1:?choose rootless or roothide}" in
rootless)
    src="$root/upstream-src"
    release="https://github.com/551UK/ChatGPT-App-iOS16/releases/download/chatgpt-v132"
    curl --fail --location --retry 3 "$release/${upstream_name}_iphoneos-arm64.deb" -o "$work/base.deb"
    (cd "$work" && echo 'a4f7cba1a1d9f95dd18b831c3cb86f34af2a145e9a8d6703e2c2adfd44081085  base.deb' | shasum -a 256 -c -)
    tree="$work/rootless"
    dpkg-deb -R "$work/base.deb" "$tree"
    gsed -i 's/^Version: 0[.]19[.]0-132$/Version: 0.19.0-132+fix1/' "$tree/DEBIAN/control"
    app="$tree/var/jb/Applications/ChatGPT.app"
    shell="$app/Frameworks/ChatGPTShell.dylib"
    test -s "$shell"
    old_id=$(otool -D "$shell" | tail -1)
    xcrun --sdk iphoneos clang -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" \
      -arch arm64 -miphoneos-version-min=16.0 -fobjc-arc -fblocks -O2 -dynamiclib \
      -install_name "$old_id" -framework Foundation -framework UIKit -framework CoreGraphics \
      -framework QuartzCore -framework AVFoundation -framework MediaPlayer -lsqlite3 \
      "$root"/src/*.m -o "$work/ChatGPTShell.dylib"
    ldid -S "$work/ChatGPTShell.dylib"
    install -m 755 "$work/ChatGPTShell.dylib" "$shell"
    cmp "$src/web/chatgpt-app-shell.js" "$(find "$app" -path '*/extensions/readerview/chatgpt-app-shell.js' -print -quit)"
    # Recompute package checksums when the upstream package includes them.
    refresh_md5sums "$tree"
    dpkg-deb --root-owner-group -Zxz -b "$tree" "$rootless"
    test "$(dpkg-deb -f "$rootless" Architecture)" = iphoneos-arm64
    test "$(dpkg-deb -f "$rootless" Version)" = 0.19.0-132+fix1
    (cd "$(dirname "$rootless")" && shasum -a 256 *.deb > SHA256SUMS)
    ;;
roothide)
    test -s "$rootless"
    # GNU utilities must take precedence inside the upstream macOS converter.
    toolpath="$(brew --prefix coreutils)/libexec/gnubin:$(brew --prefix findutils)/libexec/gnubin:$(brew --prefix)/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    cp "$rootless" "$work/input.deb"
    sudo env PATH="$toolpath" /bin/bash "$root/patcher/patch.sh" "$work/input.deb" "$work/output.deb"
    test "$(dpkg-deb -f "$work/output.deb" Architecture)" = iphoneos-arm64e
    dpkg-deb -R "$work/output.deb" "$work/converted"
    orig="$work/rootless/var/jb/Applications/ChatGPT.app"
    app="$work/converted/Applications/ChatGPT.app"
    test -s "$app/Frameworks/XUL"
    test -s "$app/Frameworks/ChatGPTShell.dylib"
    test -s "$work/converted/Library/PreferenceBundles/ChatGPTPrefs.bundle/ChatGPTPrefs"
    test ! -e "$work/converted/var/jb"
    for bundle in "$app" "$app"/PlugIns/*.appex; do
        exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$bundle/Info.plist")
        ldid -e "$orig${bundle#"$app"}/$exe" > "$work/before.plist"
        ldid -e "$bundle/$exe" > "$work/after.plist"
        python3 - "$work/before.plist" "$work/after.plist" <<'PY'
import plistlib, sys
from pathlib import Path
before, after = (plistlib.loads(Path(p).read_bytes()) for p in sys.argv[1:])
for key, value in before.items():
    if after.get(key) != value:
        raise SystemExit(f"Conversion changed the original entitlement: {key}")
PY
    done
    refresh_md5sums "$work/converted"
    dpkg-deb --root-owner-group -Zxz -b "$work/converted" "$roothide"
    (cd "$(dirname "$roothide")" && shasum -a 256 *.deb > SHA256SUMS)
    ;;
*) exit 2 ;;
esac
