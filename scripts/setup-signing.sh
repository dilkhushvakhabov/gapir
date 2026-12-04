#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes Config/Local.xcconfig so development builds are signed with your own
# "Apple Development" certificate instead of ad-hoc.
#
# Why: macOS remembers Accessibility / Input Monitoring / Microphone grants per code
# signature. Ad-hoc signatures change with every build, so each rebuild would lose them.
#
# Usage: scripts/setup-signing.sh            pick the first Apple Development identity
#        scripts/setup-signing.sh --adhoc    go back to ad-hoc signing
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCAL="$ROOT/Config/Local.xcconfig"

if [[ "${1:-}" == "--adhoc" ]]; then
  rm -f "$LOCAL"
  echo "Removed Config/Local.xcconfig: builds are signed ad-hoc again."
  exit 0
fi

IDENTITY_LINE="$(security find-identity -v -p codesigning | grep '"Apple Development' | head -n 1 || true)"
if [[ -z "$IDENTITY_LINE" ]]; then
  echo "No \"Apple Development\" identity in your keychain." >&2
  echo "Add your Apple ID in Xcode > Settings > Accounts and create one, or keep ad-hoc signing." >&2
  exit 1
fi

HASH="$(awk '{print $2}' <<<"$IDENTITY_LINE")"
# The team ID is the certificate's OU field.
TEAM="$(security find-certificate -a -Z -p | awk -v hash="$HASH" '
  /^SHA-1 hash:/ { keep = ($3 == hash) }
  keep && /BEGIN CERTIFICATE/ { on = 1 }
  on { print }
  on && /END CERTIFICATE/ { exit }
' | openssl x509 -noout -subject -nameopt multiline 2>/dev/null | awk -F'= ' '/organizationalUnitName/ {print $2; exit}')"

if [[ -z "$TEAM" ]]; then
  echo "Could not read the team ID of that certificate." >&2
  exit 1
fi

cat > "$LOCAL" <<EOF
// Written by scripts/setup-signing.sh. Local to this Mac: do not commit.
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = $TEAM
EOF

echo "Wrote Config/Local.xcconfig (Apple Development, team $TEAM)."
echo "Run: xcodegen generate"
