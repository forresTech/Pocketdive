#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.build/go/bin:/opt/homebrew/bin:/usr/local/go/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=14.0
export CGO_CFLAGS="-mmacosx-version-min=14.0"
export CGO_LDFLAGS="$CGO_CFLAGS"
mkdir -p .build/viewer dist
work="$PWD/.build/viewer"
out=$(mktemp -d "$PWD/dist/viewer.XXXXXX")
app="$out/Pocketdive Viewer.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$work/Pocketdive.iconset"
cp Viewer/Info.plist "$app/Contents/"
cp Web/public/sky.webp ThirdParty.txt LICENSE "$app/Contents/Resources/"
cp Mac/Icon.swift.txt "$work/icon.swift"
swift "$work/icon.swift" "$work/Pocketdive.iconset"
iconutil -c icns "$work/Pocketdive.iconset" -o "$app/Contents/Resources/Pocketdive.icns"
(cd Host && go build -buildmode=c-archive -buildvcs=false -trimpath -ldflags="-s -w" -o "$work/libPocket.a" ./mobile)
shared=(-target arm64-apple-macos14.0 -import-objc-header Transport.h Link.swift QuickTask.swift "$work/libPocket.a" -lresolv -framework Security)
bin="$app/Contents/MacOS/PocketdiveViewer"
swiftc -O "${shared[@]}" Viewer/*.swift -o "$bin"
bash Mac/verify-target.sh "$bin"
flags=(--timestamp=none)
if [[ "${POCKETDIVE_SIGNER:--}" != "-" ]]; then flags=(--timestamp --options runtime); fi
codesign --force --sign "${POCKETDIVE_SIGNER:--}" "${flags[@]}" --entitlements Viewer/Viewer.entitlements "$app"
codesign --verify --strict --deep "$app"
if [[ "${1:-}" == "--test" ]]; then
  if lsof -nP -iTCP:49721 -sTCP:LISTEN >/dev/null 2>&1; then
    echo "Port 49721 is in use. Skipping synthetic viewer test." >&2
    exit 1
  fi
  bash Mac/build-host.sh "$work/demo-host"
  swiftc -DVIEWER_TEST "${shared[@]}" Viewer/Tests/Smoke.swift -o "$work/smoke"
  "$work/smoke"
fi
echo "Built $app"
