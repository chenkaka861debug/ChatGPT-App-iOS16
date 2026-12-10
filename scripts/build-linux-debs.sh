#!/usr/bin/env bash
set -euo pipefail

sdk=$1
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
trap 'echo "Package check failed at line $LINENO: $BASH_COMMAND" >&2' ERR
name=com.551uk.chatgptgecko_0.19.0-132
relative_shell=Applications/ChatGPT.app/Frameworks/ChatGPTShell.dylib

for scheme in rootless roothide; do
  if [[ "$scheme" == rootless ]]; then
    architecture=iphoneos-arm64
    expected_sha=0816dae8671cce50dcbe3a93fdc27bf39f7be11894caa45e9d448af931f185ae
    shell_path="var/jb/$relative_shell"
  else
    architecture=iphoneos-arm64e
    expected_sha=3d521ed2387b5d61d9f735448c35cf7c05ccf2165e30b72541ca70ef60b7750a
    shell_path="$relative_shell"
  fi

  baseline="baselines/$scheme/${name}_${architecture}.deb"
  printf '%s  %s\n' "$expected_sha" "$baseline" | sha256sum -c -
  tree="$work/$scheme"
  dpkg-deb -R "$baseline" "$tree"
  test "$(dpkg-deb -f "$baseline" Architecture)" = "$architecture"
  test "$(dpkg-deb -f "$baseline" Version)" = 0.19.0-132
  test -s "$tree/$shell_path"
  install_name=$(llvm-objdump-18 --macho --dylib-id "$tree/$shell_path" | sed -n '2p')

  if [[ "$scheme" == rootless ]]; then
    bash scripts/build-linux-shell.sh "$sdk" "$work/ChatGPTShell.dylib" "$install_name"
  fi
  llvm-objdump-18 --macho --dylib-id "$tree/$shell_path" | tail -n +2 > "$work/original-id"
  llvm-objdump-18 --macho --dylib-id "$work/ChatGPTShell.dylib" | tail -n +2 > "$work/rebuilt-id"
  cmp "$work/original-id" "$work/rebuilt-id"
  llvm-objdump-18 --macho --dylibs-used "$tree/$shell_path" | tail -n +2 | awk '{print $1}' | sort > "$work/original-deps"
  llvm-objdump-18 --macho --dylibs-used "$work/ChatGPTShell.dylib" | tail -n +2 | awk '{print $1}' | sort > "$work/rebuilt-deps"
  diff -u "$work/original-deps" "$work/rebuilt-deps"
  read -r architecture_name extra < <(llvm-lipo-18 -archs "$work/ChatGPTShell.dylib")
  test "$architecture_name" = arm64
  test -z "$extra"
  test "$("${LDID:-ldid}" -e "$tree/$shell_path")" = "$("${LDID:-ldid}" -e "$work/ChatGPTShell.dylib")"

  cp "$work/ChatGPTShell.dylib" "$tree/$shell_path"
  sed -i 's/^Version: 0[.]19[.]0-132$/Version: 0.19.0-132+fix1/' "$tree/DEBIAN/control"
  if [[ -f "$tree/DEBIAN/md5sums" ]]; then
    (cd "$tree" && find . -path ./DEBIAN -prune -o -type f -printf '%P\0' | xargs -0 -r md5sum) > "$tree/DEBIAN/md5sums"
  fi
  output_dir="out/$scheme"
  output="$output_dir/${name}+fix1_${architecture}.deb"
  mkdir -p "$output_dir"
  dpkg-deb --root-owner-group -Zxz -b "$tree" "$output"
  test "$(dpkg-deb -f "$output" Architecture)" = "$architecture"
  test "$(dpkg-deb -f "$output" Version)" = 0.19.0-132+fix1
  (cd "$output_dir" && sha256sum *.deb > SHA256SUMS)
done
