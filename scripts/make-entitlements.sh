#!/bin/bash
# Writes the entitlements the app and tunnel extension are signed with (ad hoc, for TrollStore).
# Usage: make-entitlements.sh <bundle id> <output dir>
#
# Same pattern as Tare / Aurum (team-prefixed application identifier), plus the Network Extension
# entitlement for a packet tunnel and an App Group the tunnel reports start-up errors through.
set -euo pipefail
BUNDLE_ID="$1"
OUT="$2"
TEAM="${TEAM_PREFIX:-HUZAIFA001}"
mkdir -p "$OUT"

write() {  # write <file> <identifier>
  cat > "$1" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>application-identifier</key>
  <string>${TEAM}.$2</string>
  <key>com.apple.developer.team-identifier</key>
  <string>${TEAM}</string>
  <key>com.apple.developer.networking.networkextension</key>
  <array><string>packet-tunnel-provider</string></array>
  <key>com.apple.developer.networking.vpn.api</key>
  <array><string>allow-vpn</string></array>
  <key>com.apple.security.application-groups</key>
  <array><string>group.${BUNDLE_ID}</string></array>
</dict>
</plist>
PLIST
}

write "$OUT/app.entitlements" "$BUNDLE_ID"
write "$OUT/tunnel.entitlements" "$BUNDLE_ID.tunnel"

if command -v plutil >/dev/null; then plutil -lint "$OUT/app.entitlements" "$OUT/tunnel.entitlements"; fi
