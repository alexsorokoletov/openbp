#!/bin/sh
# Copies the BP Probe log from a connected iPhone into protocol/captures/raw/ (ground truth).
# Usage: scripts/pull-probe-log.sh [device-udid]
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | grep 'iPhone' | grep -E 'available|connected' | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1)}"
[ -n "$DEVICE" ] || { echo "No connected iPhone found. Pass the UDID."; exit 1; }
OUT="$ROOT/protocol/captures/raw/probe-$(date +%Y-%m-%d).log"
TMP="$(mktemp -t probe-log)"
xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
  --domain-identifier com.dreamteammobile.openbp.probe --source Documents/probe.log --destination "$TMP" >/dev/null
# The phone log only grows, so the latest pull of the day replaces the earlier one.
mv "$TMP" "$OUT"
echo "$OUT ($(wc -l < "$OUT" | tr -d ' ') lines)"
