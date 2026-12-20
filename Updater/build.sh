#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
src="$1"
out="$2"
: "${POCKETDIVE_SIGNER:?Use the same Developer ID as the installed app}"
codesign --verify --deep --strict "$src"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Update Pocketdive.app"
c="$app/Contents"
mkdir -p "$c"/{Helpers,MacOS,Resources}
ditto "$src" "$c/Helpers/Pocketdive.app"
cp "$src/Contents/Resources/Pocketdive.icns" "$c/Resources/"
cp "$src/Contents/Info.plist" "$c/Info.plist"
plutil -replace CFBundleName -string 'Update Pocketdive' "$c/Info.plist"
plutil -replace CFBundleDisplayName -string 'Update Pocketdive' "$c/Info.plist"
plutil -replace CFBundleIdentifier -string local.pocketdive.updater "$c/Info.plist"
plutil -replace CFBundleExecutable -string Update "$c/Info.plist"
plutil -remove CFBundleURLTypes "$c/Info.plist"
plutil -remove NSLocalNetworkUsageDescription "$c/Info.plist"
swiftc -O -target arm64-apple-macos14.0 "$(dirname "$0")/main.swift" -o "$c/MacOS/Update"
codesign --force --timestamp --options runtime --sign "$POCKETDIVE_SIGNER" "$app"
codesign --verify --strict --deep "$app"
ditto "$app" "$out/Update Pocketdive.app"
ditto -c -k --keepParent "$app" "$out/Pocketdive-Update.zip"
