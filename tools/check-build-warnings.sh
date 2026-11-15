#!/usr/bin/env bash
# Copyright (c) 2026 Robert August Vincent II <pillarsdotnet@gmail.com>
# Co-author: Claude Code.
#
# Report every warning, deprecation and incubating notice in a build log.
#
#   ./kodev release android-arm64 2>&1 | tee build.log
#   ./tools/check-build-warnings.sh build.log
#
# This exists because a hand-rolled grep got it wrong in a way that looked
# right. The pattern was 'has been deprecated|scheduled to be removed', which
# matches Gradle's phrasing; AGP writes "is deprecated" instead:
#
#   WARNING: The option setting 'android.defaults.buildfeatures.resvalues=true'
#   is deprecated. The current default is 'false'.
#
# So the check reported zero deprecations on build after build while that line
# was printed every time. Match on the word, then subtract the known noise,
# rather than guessing at phrasings.
set -uo pipefail
LOG=${1:?usage: check-build-warnings.sh <build.log>}

# Third-party source files whose NAMES contain "deprecated" are not warnings:
# glib ships deprecated_*.c, fribidi fribidi-deprecated.c, harfbuzz
# hb-deprecated.h. punycode/trace-deprecation come from Node inside
# actions/cache and are not ours to fix.
NOISE='deprecated_g|fribidi-deprecated|hb-[a-z-]*deprecated|/deprecated|HB_DISABLE_DEPRECATED|punycode|trace-deprecation'

status=0
section() { printf '\n=== %s ===\n' "$1"; }

section "Kotlin warnings"
if grep -a '^w: ' "$LOG" | sed 's|file://[^ ]*/app/src|app/src|' | sort -u | sed 's/^/  /'; then status=1; fi

section "Deprecations"
if grep -ai 'deprecat' "$LOG" | grep -avE "$NOISE" | sort -u | sed 's/^/  /'; then status=1; fi

section "Other WARNING lines"
if grep -aE '^WARNING:|^\s*warning:' "$LOG" | grep -avE "$NOISE" | sort -u | sed 's/^/  /'; then status=1; fi

section "Incubating features"
grep -ai 'incubating' "$LOG" | sort -u | sed 's/^/  /' || true

[ "$status" = 0 ] && printf '\nclean\n'
exit "$status"
