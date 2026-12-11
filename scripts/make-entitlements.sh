#!/bin/bash
# Writes the entitlements the app and tunnel extension are signed with (ad hoc, for TrollStore).
# Usage: make-entitlements.sh <bundle id> <output dir>
#
# Same pattern as Tare / Aurum (team-prefixed application identifier), plus the Network Extension
# entitlement for a packet tunnel and an App Group the tunnel reports start-up errors through.
#
# Fake packets need raw sockets, so the app also leaves the sandbox to run raw-helper as root
# (TrollStore's "Root Helpers"). The tunnel extension keeps its sandbox.
# iOS kills an unsandboxed app at launch ("outside of container") unless it's also a platform-application, and that
# in turn needs exceptions for drawing (the two IOKit classes) and for the app's own data container.
set -euo pipefail
BUNDLE_ID="$1"
OUT="$2"
TEAM="${TEAM_PREFIX:-HUZAIFA001}"
mkdir -p "$OUT"

write() {  # write <file> <identifier> [extra entitlements]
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
  <array><string>group.${BUNDLE_ID}</string></array>${3:-}
</dict>
</plist>
PLIST
}

write "$OUT/app.entitlements" "$BUNDLE_ID" "
  <key>platform-application</key>
  <true/>
  <key>com.apple.private.security.no-sandbox</key>
  <true/>
  <key>com.apple.private.persona-mgmt</key>
  <true/>
  <key>com.apple.private.security.storage.AppDataContainers</key>
  <true/>
  <key>com.apple.security.exception.iokit-user-client-class</key>
  <array><string>AGXDeviceUserClient</string><string>IOSurfaceRootUserClient</string></array>"
write "$OUT/tunnel.entitlements" "$BUNDLE_ID.tunnel"

cat > "$OUT/helper.entitlements" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>platform-application</key>
  <true/>
  <key>com.apple.private.security.no-sandbox</key>
  <true/>
</dict>
</plist>
PLIST

if command -v plutil >/dev/null; then plutil -lint "$OUT"/{app,tunnel,helper}.entitlements; fi
