#!/usr/bin/env bash
set -euo pipefail

sdk=$1
output=$2
install_name=$3

"${CLANG:-clang-18}" -target arm64-apple-ios16.0 -fuse-ld=lld \
  -isysroot "$sdk" -dynamiclib -fobjc-arc -fblocks -O2 \
  -Wno-deprecated-declarations -Wl,-install_name,"$install_name" \
  -framework Foundation -framework UIKit -framework CoreGraphics \
  -framework QuartzCore -framework AVFoundation -framework MediaPlayer \
  -framework CoreFoundation -lsqlite3 src/*.m -o "$output"
"${LDID:-ldid}" -S "$output"
