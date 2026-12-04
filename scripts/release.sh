#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds a Release of Gapir, signs it with a Developer ID, notarizes it and makes a DMG.
#
#   scripts/release.sh            build, sign, DMG, notarize, staple
#   scripts/release.sh --local    build and DMG only, signed as in development (no Developer
#                                 ID, no notarization): for trying the packaged app yourself
#
# For a real release, set:
#   DEVELOPER_ID     the signing identity, e.g. "Developer ID Application: Your Name (TEAMID)"
#                    (default: the first Developer ID Application identity in the keychain)
#   NOTARY_PROFILE   a notarytool keychain profile (default: "gapir-notary"). Create it once:
#                      xcrun notarytool store-credentials gapir-notary \
#                        --apple-id you@example.com --team-id TEAMID --password app-specific-password
#
# Output: dist/Gapir-<version>.dmg
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

LOCAL=0
for argument in "$@"; do
  case "$argument" in
    --local) LOCAL=1 ;;
    -h|--help) sed -n '3,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $argument" >&2; exit 2 ;;
  esac
done

step() { printf '\n==> %s\n' "$*"; }
fail() { echo "error: $*" >&2; exit 1; }

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
for tool in xcodegen cargo xcodebuild codesign hdiutil; do
  command -v "$tool" >/dev/null || fail "$tool is not installed"
done
[[ -f Vendor/tinyasr/Cargo.toml ]] || fail "Vendor/tinyasr is empty: run git submodule update --init"

VERSION="$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' project.yml)"
[[ -n "$VERSION" ]] || fail "cannot read MARKETING_VERSION from project.yml"

DERIVED="$ROOT/build/release"
APP="$DERIVED/Build/Products/Release/Gapir.app"
DIST="$ROOT/dist"
DMG="$DIST/Gapir-$VERSION.dmg"
ENTITLEMENTS="$ROOT/Gapir/Resources/Gapir.entitlements"

# (Expanded below in the form that macOS's bash 3.2 accepts for an empty array under `set -u`.)
SIGN_SETTINGS=()
if [[ $LOCAL -eq 0 ]]; then
  if [[ -z "${DEVELOPER_ID:-}" ]]; then
    IDENTITIES="$(security find-identity -v -p codesigning)"
    DEVELOPER_ID="$(awk -F'"' '/"Developer ID Application: / {print $2; exit}' <<<"$IDENTITIES")"
  fi
  [[ -n "${DEVELOPER_ID:-}" ]] || fail "no Developer ID Application identity found. Set DEVELOPER_ID, or use --local."
  NOTARY_PROFILE="${NOTARY_PROFILE:-gapir-notary}"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || fail "notarytool profile \"$NOTARY_PROFILE\" does not work. See the top of this script."
  TEAM="$(sed -n 's/.*(\([A-Z0-9]*\))$/\1/p' <<<"$DEVELOPER_ID")"
  # Xcode signs with the Developer ID directly; the timestamp is required for notarization.
  SIGN_SETTINGS=(
    "CODE_SIGN_STYLE=Manual"
    "CODE_SIGN_IDENTITY=$DEVELOPER_ID"
    "DEVELOPMENT_TEAM=$TEAM"
    "OTHER_CODE_SIGN_FLAGS=--timestamp"
    "CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO"
  )
fi

step "Generating the Xcode project"
xcodegen generate --quiet

step "Building Gapir $VERSION (Release)"
rm -rf "$DERIVED"
xcodebuild -project Gapir.xcodeproj -scheme Gapir -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DERIVED" -quiet build ${SIGN_SETTINGS[@]+"${SIGN_SETTINGS[@]}"}
[[ -d "$APP" ]] || fail "the build produced no app at $APP"

step "Checking the signature"
codesign --verify --deep --strict --verbose=2 "$APP"
# Read into variables first: under `pipefail`, `codesign … | grep -q` fails whenever grep
# finds its match and leaves before codesign has finished writing.
SIGNATURE="$(codesign -dvv "$APP" 2>&1 || true)"
SIGNED_ENTITLEMENTS="$(codesign -d --entitlements - "$APP" 2>/dev/null || true)"
grep -q "com.apple.security.device.audio-input" <<<"$SIGNED_ENTITLEMENTS" \
  || fail "the microphone entitlement is missing from the signed app"
if [[ $LOCAL -eq 0 ]]; then
  grep -q "flags=.*runtime" <<<"$SIGNATURE" || fail "the Hardened Runtime is not enabled"
  grep -q "^Timestamp=" <<<"$SIGNATURE" || fail "the signature has no secure timestamp"
  grep -q "^Authority=Developer ID Application" <<<"$SIGNATURE" \
    || fail "the app is not signed with a Developer ID"
  # A debugger entitlement would be refused by the notary service.
  ! grep -q "get-task-allow" <<<"$SIGNED_ENTITLEMENTS" || fail "the app is signed with get-task-allow"
fi

step "Making the disk image"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/gapir-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/Gapir.app"
ln -s /Applications "$STAGE/Applications"
cp LICENSE "$STAGE/LICENSE.txt"
mkdir -p "$DIST"
rm -f "$DMG"
hdiutil create -volname "Gapir $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov -quiet "$DMG"

if [[ $LOCAL -eq 1 ]]; then
  step "Done (local build: not notarized)"
  echo "$DMG"
  echo "Other Macs will refuse this image. For a release run without --local."
  exit 0
fi

step "Signing the disk image"
codesign --force --sign "$DEVELOPER_ID" --timestamp "$DMG"

step "Notarizing (this takes a few minutes)"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait

step "Stapling the ticket"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"

step "Done"
echo "$DMG"
shasum -a 256 "$DMG"
