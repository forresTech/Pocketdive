#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -eu
cd "$SRCROOT/Host"
export PATH="/opt/homebrew/bin:/usr/local/go/bin:$SRCROOT/.build/go/bin:$PATH"
export GOOS=ios GOARCH=arm64 CGO_ENABLED=1
export CC="$(xcrun --sdk "$PLATFORM_NAME" -f clang)"
target=arm64-apple-ios18.0
if [[ "$PLATFORM_NAME" == iphonesimulator ]]; then target="$target-simulator"; fi
export CGO_CFLAGS="-target $target -isysroot $SDKROOT"
export CGO_LDFLAGS="$CGO_CFLAGS"
go build -buildmode=c-archive -buildvcs=false -trimpath -ldflags="-s -w" -o "$BUILT_PRODUCTS_DIR/libPocket.a" ./mobile
