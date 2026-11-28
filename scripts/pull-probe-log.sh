#!/bin/sh
# Copies the BP Probe log from a connected iPhone into the PRIVATE captures repo (ground truth).
# Raw logs hold real readings and the pairing key: never commit them to this repo.
# Redact an excerpt with protocol/tools/redact_captures.py before you add it to protocol/captures/.
# Usage: scripts/pull-probe-log.sh [device-udid]
# Captures repo: $OPENBP_CAPTURES, default ../openbp-captures next to this repo.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CAPTURES="${OPENBP_CAPTURES:-$ROOT/../openbp-captures}"
PREFIX="$(sed -n 's/^BUNDLE_ID_PREFIX *= *//p' "$ROOT/ios/Config/Local.xcconfig" 2>/dev/null | tail -1)"
PREFIX="${PREFIX:-org.example}"
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | grep 'iPhone' | grep -E 'available|connected' | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1)}"
[ -n "$DEVICE" ] || { echo "No connected iPhone found. Pass the UDID."; exit 1; }
mkdir -p "$CAPTURES/raw"
OUT="$CAPTURES/raw/probe-$(date +%Y-%m-%d).log"
TMP="$(mktemp -t probe-log)"
xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
  --domain-identifier "$PREFIX.openbp.probe" --source Documents/probe.log --destination "$TMP" >/dev/null
# The phone log only grows, so the latest pull of the day replaces the earlier one.
mv "$TMP" "$OUT"
echo "$OUT ($(wc -l < "$OUT" | tr -d ' ') lines)"
