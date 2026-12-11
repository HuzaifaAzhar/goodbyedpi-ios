#!/bin/bash
# Fetches and builds the two engines into Vendor/ (macOS with Xcode only). Run before `xcodegen generate`.
#   Vendor/byedpi             byedpi source, compiled into the tunnel extension by Xcode
#   Vendor/hev/include        hev-main.h
#   Vendor/hev/lib            libhev-socks5-tunnel.a (iphoneos arm64, third-party libs merged in)
set -euo pipefail

BYEDPI_REF="${BYEDPI_REF:-v0.17.3}"
HEV_REF="${HEV_REF:-2.21.0}"
MIN_IOS="17.0"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor"
WORK="$(mktemp -d)"
rm -rf "$VENDOR"
mkdir -p "$VENDOR/hev/include" "$VENDOR/hev/lib"

git clone --depth 1 --branch "$BYEDPI_REF" https://github.com/hufrea/byedpi "$VENDOR/byedpi"
rm -rf "$VENDOR/byedpi/.git"
patch -p1 -d "$VENDOR/byedpi" < "$ROOT/scripts/byedpi-fake-packets.patch"

git clone --depth 1 --branch "$HEV_REF" --recursive --shallow-submodules \
  https://github.com/heiher/hev-socks5-tunnel "$WORK/hev"
cd "$WORK/hev"
make PP="xcrun --sdk iphoneos clang" \
     CC="xcrun --sdk iphoneos clang" \
     CFLAGS="-arch arm64 -mios-version-min=$MIN_IOS" \
     LFLAGS="-arch arm64 -mios-version-min=$MIN_IOS -Wl,-Bsymbolic-functions" \
     static -j"$(sysctl -n hw.ncpu)"
libtool -static -o "$VENDOR/hev/lib/libhev-socks5-tunnel.a" \
  bin/libhev-socks5-tunnel.a \
  third-part/lwip/bin/liblwip.a \
  third-part/yaml/bin/libyaml.a \
  third-part/hev-task-system/bin/libhev-task-system.a
cp src/hev-main.h "$VENDOR/hev/include/"

echo "byedpi $BYEDPI_REF, hev-socks5-tunnel $HEV_REF"
ls -la "$VENDOR/hev/lib" "$VENDOR/byedpi"
