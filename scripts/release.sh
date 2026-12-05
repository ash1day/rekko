#!/bin/bash
# Builds a release of the app for distribution outside the App Store: an
# Apple silicon (arm64) build signed with a Developer ID and the hardened
# runtime, notarized by Apple with the ticket stapled, zipped for GitHub
# Releases. Only arm64: the TFT client itself is arm64-only.
#
# Needs, once:
#   1. Apple Developer Program membership.
#   2. A "Developer ID Application" certificate with its private key in the
#      login keychain (developer.apple.com → Certificates, or Xcode →
#      Settings → Accounts → Manage Certificates).
#   3. Notarization credentials in the keychain, under a profile name:
#        xcrun notarytool store-credentials tft-notary \
#          --apple-id you@example.com --team-id TEAMID \
#          --password <app-specific password from account.apple.com>
#
# Usage:
#   DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" \
#   NOTARY_PROFILE=tft-notary \
#   scripts/release.sh
#
#   scripts/release.sh --skip-notarize
#       Build, sign (ad hoc unless DEVELOPER_ID is set) and zip, without
#       notarizing: checks everything but Apple's side.
#
# Writes dist/<App-Name>-<version>.zip and prints its SHA-256 (for a
# Homebrew cask).
set -euo pipefail

cd "$(dirname "$0")/.."

notarize=1
for arg in "$@"; do
    case "$arg" in
        --skip-notarize) notarize=0 ;;
        -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown option: $arg" >&2; exit 64 ;;
    esac
done

fail() { echo "error: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

plist=Resources/Info.plist
name=$(/usr/libexec/PlistBuddy -c "Print :CFBundleName" "$plist")
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist")
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist")
app="dist/$name.app"
zip="dist/${name// /-}-$version.zip"

identity=${DEVELOPER_ID:-}
if [ "$notarize" = 1 ]; then
    [ -n "$identity" ] || fail 'set DEVELOPER_ID to your "Developer ID Application: …" identity (see the top of this script)'
    [ -n "${NOTARY_PROFILE:-}" ] || fail "set NOTARY_PROFILE to the profile saved with 'xcrun notarytool store-credentials'"
    case "$identity" in
        "Developer ID Application:"*) ;;
        *) fail "only a Developer ID Application identity can be notarized, not: $identity" ;;
    esac
    [ -z "$(git status --porcelain)" ] || fail "the working tree has changes; commit them so the release matches a commit"
fi
if [ -n "$identity" ]; then
    security find-identity -v -p codesigning | grep -qF "\"$identity\"" \
        || fail "no valid signing identity \"$identity\" in the keychain (security find-identity -v -p codesigning)"
    # Notarization requires the hardened runtime and a secure timestamp.
    codesign_flags="--options runtime --timestamp"
else
    identity=-
    codesign_flags="--options runtime"
fi

step "Building $name $version ($build) for arm64, signed by: $identity"
make app ARCHS=arm64 SIGNING_IDENTITY="$identity" CODESIGN_FLAGS="$codesign_flags"

step "Checking the signature"
codesign --verify --strict --verbose=2 "$app"
codesign --display --verbose=2 "$app" 2>&1 | grep -E "^(Identifier|Authority|TeamIdentifier|Timestamp|CodeDirectory)" || true
codesign --display --verbose=2 "$app" 2>&1 | grep -qE "flags=.*[(,]runtime[,)]" || fail "the hardened runtime is not on"
lipo -archs "$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$plist")"

rm -f "$zip"
if [ "$notarize" = 1 ]; then
    step "Notarizing (this takes a few minutes)"
    ditto -c -k --keepParent "$app" "$zip"
    result=$(mktemp)
    xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist > "$result"
    status=$(plutil -extract status raw -o - "$result")
    submission=$(plutil -extract id raw -o - "$result")
    rm -f "$result"
    if [ "$status" != Accepted ]; then
        xcrun notarytool log "$submission" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        fail "notarization ended as: $status (submission $submission)"
    fi

    step "Stapling the ticket"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"

    # The zip that was sent has no ticket; ship one made after stapling.
    rm -f "$zip"
fi

ditto -c -k --keepParent "$app" "$zip"

step "Done"
echo "$zip"
shasum -a 256 "$zip"
if [ "$notarize" = 0 ]; then
    echo "Not notarized: Gatekeeper will block this build on other Macs."
fi
