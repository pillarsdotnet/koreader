#!/usr/bin/env bash
# Copyright (c) 2026 Robert August Vincent II <pillarsdotnet@gmail.com>
# Co-author: Claude Code.
#
# Declare and grant ACCESS_LOCAL_NETWORK, without which this fork cannot
# reach anything on the LAN.
#
#   ./tools/android-local-network.sh            # report, change nothing
#   ./tools/android-local-network.sh --patch    # add it to the manifest
#   ./tools/android-local-network.sh --grant    # grant it on a device
#
# Android 17 (API 37) gates connections to private addresses behind this
# permission. This fork sets targetSdk 37, so the gate applies to it;
# upstream pins 30 and never meets it. The failure is silent in a way that
# wastes an evening if you have not seen it before:
#
#   - no permission prompt is ever shown,
#   - no error reaches the app: the request dies before a socket opens,
#   - a capture on the destination shows ZERO packets,
#   - the device's own shell reaches the same host fine, because the gate
#     is per-app and the shell uid is not gated,
#   - and `dumpsys package` reports `granted=true` while denying, with
#     REVOKED_COMPAT in the flags as the only hint.
#
# Measured on a Pixel 9a (Android 17, SDK 37) on 2026-11-22: tapping an
# OPDS catalog at http://10.0.0.2:8080/opds produced "Cannot get catalog",
# zero packets at the server, and a fresh rejectTime on the app-op at the
# moment of the tap. Chrome, on the same device and same LAN, failed the
# same way with ERR_TOO_MANY_RETRIES; its net-export log held 384
# ERR_LOCAL_NETWORK_PERMISSION_MISSING events and zero permission
# requests.
#
# Two things that look like they work and do not:
#
#   - `cmd appops set <pkg> ...` without `--uid` flips a package-level
#     entry while a uid-level entry stays `ignore`, so the fix appears
#     applied and changes nothing. Always pass `--uid`.
#   - On an app whose manifest does not declare the permission, the same
#     command exits 0 and silently leaves the mode at `ignore`. There is
#     no device-side fix for that; the manifest is the fix, which is why
#     --patch exists.

set -eo pipefail

declare -r MANIFEST='platform/android/luajit-launcher/app/src/main/AndroidManifest.xml'
declare -r PERMISSION='android.permission.ACCESS_LOCAL_NETWORK'
declare -r BASE_ID='org.koreader.launcher'

if [[ -n "${CLIFORCE_COLOR}" ]] || [[ -t 2 ]]; then
    declare -r ANSI_MAGENTA=$'\033[35;1m'
    declare -r ANSI_GREEN=$'\033[32;1m'
    declare -r ANSI_RESET=$'\033[0m'
else
    declare -r ANSI_MAGENTA=''
    declare -r ANSI_GREEN=''
    declare -r ANSI_RESET=''
fi

warn() { printf '%s\n' "${ANSI_MAGENTA}$*${ANSI_RESET}" 1>&2; }
good() { printf '%s\n' "${ANSI_GREEN}$*${ANSI_RESET}"; }
die() { warn "$*"; exit 1; }

usage() {
    cat <<'USAGE'
Declare and grant ACCESS_LOCAL_NETWORK, without which this fork cannot
reach anything on the LAN.

  ./tools/android-local-network.sh            report, change nothing
  ./tools/android-local-network.sh --patch    add it to the manifest
  ./tools/android-local-network.sh --grant    grant it on a device

The header of this script records why it is needed and which two
plausible-looking fixes silently do nothing.
USAGE
    exit "${1:-0}"
}

# Every installed package built from this repository: the release id plus
# the .debug and .fdroid suffixes that app/build.gradle appends.
installed_packages() {
    adb shell pm list packages 2>/dev/null \
        | tr -d '\r' \
        | sed 's/^package://' \
        | grep -E "^${BASE_ID}(\.debug|\.fdroid)?$" || true
}

manifest_declares() {
    [[ -f "${MANIFEST}" ]] || die "not in a koreader checkout: ${MANIFEST} is missing"
    grep -q "${PERMISSION}" "${MANIFEST}"
}

report_manifest() {
    if manifest_declares; then
        good "manifest: ${PERMISSION} is declared"
    else
        warn "manifest: ${PERMISSION} is MISSING - run with --patch"
        warn "          builds from this tree cannot reach the LAN at all,"
        warn "          and no device-side command can grant it."
    fi
}

# The app-op is the real gate. `dumpsys package` is reported too, because
# granted=true there with REVOKED_COMPAT in the flags is the signature of
# this fault and is easy to misread as healthy.
report_device() {
    local pkg uid op flags
    command -v adb >/dev/null 2>&1 || { warn "device: adb not on PATH, skipping"; return; }
    if ! adb get-state >/dev/null 2>&1; then
        warn "device: no device connected, skipping"
        return
    fi

    local -a pkgs
    mapfile -t pkgs < <(installed_packages)
    if [[ "${#pkgs[@]}" -eq 0 ]]; then
        warn "device: no build of ${BASE_ID} is installed"
        return
    fi

    for pkg in "${pkgs[@]}"; do
        uid="$(adb shell pm list packages -U "${pkg}" 2>/dev/null \
               | tr -d '\r' | grep -oE 'uid:[0-9]+' | cut -d: -f2 | head -1 || true)"
        op="$(adb shell cmd appops get --uid "${pkg}" "${PERMISSION##*.}" 2>/dev/null \
              | tr -d '\r' | head -1 || true)"
        flags="$(adb shell dumpsys package "${pkg}" 2>/dev/null \
                 | tr -d '\r' | grep -m1 "${PERMISSION}: granted" | sed 's/^ *//' || true)"
        printf 'device: %s (uid %s)\n' "${pkg}" "${uid:-unknown}"
        printf '  app-op:     %s\n' "${op:-not reported}"
        printf '  permission: %s\n' "${flags:-not declared by the installed build}"
        if [[ "${op}" == *ignore* && -z "${flags}" ]]; then
            warn "  -> BLOCKED, and --grant cannot help: the installed build"
            warn "     does not declare it. Rebuild from this tree and reinstall."
        elif [[ "${op}" == *ignore* ]]; then
            warn "  -> BLOCKED. Run with --grant."
        elif [[ "${op}" == *allow* ]]; then
            good "  -> allowed"
        fi
    done
}

# pm grant handles the runtime permission; the app-op is what actually
# gates the traffic, and needs --uid to take. Both are applied, because
# fixing only one leaves the app blocked.
grant_device() {
    local pkg
    command -v adb >/dev/null 2>&1 || die 'adb is not on PATH'
    adb get-state >/dev/null 2>&1 || die 'no device connected'

    local -a pkgs
    mapfile -t pkgs < <(installed_packages)
    [[ "${#pkgs[@]}" -gt 0 ]] || die "no build of ${BASE_ID} is installed"

    for pkg in "${pkgs[@]}"; do
        if ! adb shell dumpsys package "${pkg}" 2>/dev/null \
             | tr -d '\r' | grep -q "${PERMISSION}"; then
            warn "${pkg}: the installed build does not declare ${PERMISSION}."
            warn "         No device-side command can grant it. Rebuild from a"
            warn "         tree patched with --patch and reinstall."
            continue
        fi
        adb shell pm grant "${pkg}" "${PERMISSION}" 2>/dev/null || true
        adb shell cmd appops set --uid "${pkg}" "${PERMISSION##*.}" allow >/dev/null 2>&1 || true
        printf '%s: granted\n' "${pkg}"
    done
    echo
    report_device
}

patch_manifest() {
    if manifest_declares; then
        good "manifest already declares ${PERMISSION}, nothing to do"
        return
    fi
    local anchor='    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />'
    grep -qF "${anchor}" "${MANIFEST}" || die "cannot find the anchor line in ${MANIFEST}"
    python3 -I - "${MANIFEST}" "${PERMISSION}" <<'PY'
import sys
path, perm = sys.argv[1], sys.argv[2]
s = open(path).read()
anchor = '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />\n'
add = anchor + f"""
    <!-- Android 17 (API 37) gates connections to private addresses behind
         this permission. targetSdk here is 37, so without it every request
         to a LAN host is dropped before a socket opens, with no error and
         no permission prompt. Upstream pins targetSdk 30 and never needed
         it. See "Why the local network permission had to be declared". -->
    <uses-permission android:name="{perm}" />
"""
open(path, "w").write(s.replace(anchor, add, 1))
PY
    good "patched ${MANIFEST}"
    warn 'The manifest is in the luajit-launcher submodule: commit it there,'
    warn 'then bump the submodule pointer in this repository. A rebuild and'
    warn 'reinstall are required before --grant can do anything.'
}

case "${1:-}" in
    ''|--check|check) report_manifest; echo; report_device ;;
    --patch|patch)    patch_manifest ;;
    --grant|grant)    grant_device ;;
    -h|--help|help)   usage 0 ;;
    *)                warn "unknown option: $1"; usage 1 ;;
esac
