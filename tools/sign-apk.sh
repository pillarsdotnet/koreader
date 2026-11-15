#!/usr/bin/env bash
# Copyright (c) 2026 Robert August Vincent II <pillarsdotnet@gmail.com>
# Co-author: Claude Code.
#
# Sign (and zipalign) a release APK in place, using the Android SDK's own
# apksigner and zipalign.
#
# This replaces upstream's optional `uber-apk-signer` call, which was a trap:
#
#   type -P uber-apk-signer >/dev/null && uber-apk-signer --apks $(APK) \
#       || echo 'WARNING: uber-apk-signer not found, APK is unsigned!'
#
# That line exits 0 whether or not signing happened, so `kodev release` reported
# success while emitting an APK Android refuses to install. Worse, because &&
# and || chain, a uber-apk-signer that WAS installed but then FAILED produced
# the identical "not found" message and still exited 0.
#
# Here, failure to sign fails the build. The tools are the ones the build has
# already downloaded, so there is no extra dependency to install.
#
# Key material, in order of precedence:
#   ANDROID_KEYSTORE_B64   base64 of the .jks            (CI secret)
#   ANDROID_KEYSTORE       path to a .jks                (local override)
#   ~/.config/koreader-signing/koreader-release.jks      (local default)
# Password, in order of precedence:
#   ANDROID_KEYSTORE_PASS                                (CI secret)
#   ANDROID_KEYSTORE_PASS_FILE                           (local override)
#   ~/.config/koreader-signing/keystore-password         (local default)
#
# ANDROID_KEY_ALIAS defaults to "koreader".
# ANDROID_SIGN=0 skips signing deliberately, and says so loudly.
set -euo pipefail

APK=${1:?usage: sign-apk.sh <apk>}
[ -f "$APK" ] || { echo "FATAL: no such APK: $APK" >&2; exit 1; }

if [ "${ANDROID_SIGN:-1}" = 0 ]; then
    echo "WARNING: ANDROID_SIGN=0, leaving '$APK' UNSIGNED." >&2
    echo "         Android will refuse to install it." >&2
    exit 0
fi

SIGNDIR=${ANDROID_SIGNING_DIR:-$HOME/.config/koreader-signing}
ALIAS=${ANDROID_KEY_ALIAS:-koreader}

# apksigner and zipalign come from the SDK the build already fetched. Prefer an
# explicit ANDROID_HOME, else the in-tree toolchain. Glob rather than pin: the
# build-tools version tracks compileSdk and moves with it.
for root in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" base/toolchain/android-sdk-linux; do
    [ -n "$root" ] && [ -d "$root/build-tools" ] || continue
    BT=$(find "$root/build-tools" -maxdepth 1 -mindepth 1 -type d | sort -V | tail -1)
    [ -n "$BT" ] && [ -x "$BT/apksigner" ] && break
    BT=''
done
[ -n "${BT:-}" ] || { echo "FATAL: no SDK build-tools with apksigner found." >&2
                      echo "       Looked under ANDROID_HOME and base/toolchain/android-sdk-linux." >&2
                      exit 1; }
echo "build-tools: $BT"

KS=''; CLEANUP=''
if [ -n "${ANDROID_KEYSTORE_B64:-}" ]; then
    # Base64 is whitespace-insensitive, so scrub it completely: a secret pasted
    # through a web UI routinely picks up wrapping or a trailing newline.
    KS=$(mktemp -t ks.XXXXXX.jks); CLEANUP=$KS
    chmod 600 "$KS"   # it is a private key; never leave it world-readable
    printf '%s' "$ANDROID_KEYSTORE_B64" | tr -d '[:space:]' | base64 -d > "$KS"
    [ -s "$KS" ] || { echo "FATAL: ANDROID_KEYSTORE_B64 decoded to an empty file." >&2; exit 1; }
else
    KS=${ANDROID_KEYSTORE:-$SIGNDIR/koreader-release.jks}
    [ -f "$KS" ] || {
        echo "FATAL: no signing key. Looked for '$KS'." >&2
        echo "       Set ANDROID_KEYSTORE to a .jks, or ANDROID_KEYSTORE_B64 in CI," >&2
        echo "       or pass ANDROID_SIGN=0 to accept an uninstallable APK." >&2
        exit 1; }
fi
[ -n "$CLEANUP" ] && trap 'rm -f "$CLEANUP"' EXIT

if [ -n "${ANDROID_KEYSTORE_PASS:-}" ]; then
    PASS=$ANDROID_KEYSTORE_PASS
else
    PASSFILE=${ANDROID_KEYSTORE_PASS_FILE:-$SIGNDIR/keystore-password}
    [ -f "$PASSFILE" ] || { echo "FATAL: no password. Looked for '$PASSFILE'." >&2; exit 1; }
    PASS=$(cat "$PASSFILE")
fi
# Strip CR and LF only. NOT all whitespace: a password may legitimately end in a
# space, and silently truncating it would be a worse bug than the one this
# fixes. A trailing newline is the common case -- it is what you get from
# pasting a password file's contents into a secrets field, and apksigner then
# treats the newline as part of the password and reports only
# "keystore password was incorrect".
PASS=$(printf '%s' "$PASS" | tr -d '\r\n')

# Fingerprints, not values. A 16-hex SHA-256 prefix of a random password cannot
# be reversed, but it can be compared against the local files, which turns an
# opaque "password was incorrect" into a two-second diff.
echo "keystore   : $(sha256sum "$KS" | cut -c1-16)  ($(stat -c %s "$KS") bytes)"
echo "password   : $(printf '%s' "$PASS" | sha256sum | cut -c1-16)  (${#PASS} chars)"

ALIGNED=$(mktemp -t aligned.XXXXXX.apk)
trap 'rm -f "$ALIGNED" ${CLEANUP:+"$CLEANUP"}' EXIT

echo "=== zipalign ==="
"$BT/zipalign" -p -f 4 "$APK" "$ALIGNED"

echo "=== sign $APK ==="
# env:, not pass:. /proc/<pid>/cmdline is world-readable, so pass: leaks the
# password to every process on the machine for the life of the call. file: is
# not an alternative either: apksigner reads one password per LINE, so a
# single-line password file cannot serve both --ks-pass and --key-pass -- the
# second read hits EOF and signing dies with "end of file reached in <file>".
APKSIGNER_PASS="$PASS" "$BT/apksigner" sign \
    --ks "$KS" --ks-key-alias "$ALIAS" \
    --ks-pass env:APKSIGNER_PASS --key-pass env:APKSIGNER_PASS \
    --out "$APK" "$ALIGNED"

echo "=== verify ==="
"$BT/apksigner" verify --verbose --print-certs "$APK"
