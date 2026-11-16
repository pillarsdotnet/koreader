#!/usr/bin/env bash
# Copyright (c) 2026 Robert August Vincent II <pillarsdotnet@gmail.com>
# Co-author: Claude Code.
#
# Point koreader-base's third-party git fetches at the Forgejo pull mirrors.
#
#   ./tools/use-forgejo-mirrors.sh          # apply, then verify coverage
#   ./tools/use-forgejo-mirrors.sh --check  # verify coverage only
#   ./tools/use-forgejo-mirrors.sh --unset  # undo
#
# WHY THIS EXISTS. The native build clones 21 third-party repositories
# straight from github.com and gitlab.com on every run. None of that is
# cached: the Actions cache covers only the NDK and SDK, and ccache covers
# compilation, not source fetches. So any upstream hiccup fails the build
# outright no matter how warm the caches are. On 2026-11-15 run 411 died four
# seconds into the native build with 35 HTTP 503s from github.com across eight
# repositories, with every cache restored and nothing wrong with the commit.
#
# WHY IT REWRITES URLS INSTEAD OF EDITING SOURCE. The obvious fix -- change
# each thirdparty/*/CMakeLists.txt to point at a mirror -- would conflict with
# `git rebase upstream/master` forever, in a repository whose whole workflow is
# rebasing onto upstream. `git config url.<mirror>.insteadOf <upstream>` moves
# the redirection out of the source tree entirely, so upstream's files stay
# byte-identical and a rebase has nothing to collide with.
#
# The mapping lives in tools/forgejo-mirrors.txt. The upstream side is written
# WITHOUT a trailing .git, because git matches insteadOf by prefix: the bare
# form covers `luasec` and `luasec.git` in one entry.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(cd -- "$HERE/.." && pwd)
MAP=$HERE/forgejo-mirrors.txt
MODE=${1:-apply}

[ -r "$MAP" ] || { echo "FATAL: cannot read $MAP" >&2; exit 1; }

# --- apply or unset -------------------------------------------------------
if [ "$MODE" != "--check" ]; then
    n=0
    while read -r upstream mirror; do
        case "$upstream" in ''|'#'*) continue ;; esac
        if [ "$MODE" = "--unset" ]; then
            git config --global --unset-all "url.${mirror}.insteadOf" || :
        else
            # --replace-all, not --add: running this twice must not leave two
            # identical entries, which git warns about on every later fetch.
            git config --global --replace-all \
                "url.${mirror}.insteadOf" "$upstream"
        fi
        n=$((n + 1))
    done < "$MAP"
    [ "$MODE" = "--unset" ] && { echo "removed $n mirror redirections"; exit 0; }
    echo "applied $n mirror redirections"
fi

# --- coverage check -------------------------------------------------------
# The point of this half: upstream adds and removes third-party dependencies.
# A mapping file that silently misses one gives back exactly the fragility
# this script exists to remove, and it would do so without any visible
# symptom until github.com next goes down. So the file is checked against the
# tree on every run, and a miss is a hard error.
TP=$ROOT/base/thirdparty
if [ ! -d "$TP" ]; then
    echo "note: $TP not present (submodule not checked out); skipping coverage check"
    exit 0
fi

missing=$(
    python3 -I - "$TP" "$MAP" <<'PY'
import re, sys, pathlib
tp, mapfile = sys.argv[1], sys.argv[2]
covered = []
for line in open(mapfile):
    line = line.strip()
    if line and not line.startswith('#'):
        covered.append(line.split()[0])
found = {}
for p in sorted(pathlib.Path(tp).glob('*/CMakeLists.txt')):
    # Strip comments first; a trailing "# v1.3.2" after the revision is what
    # hid luasec and djvulibre from an earlier version of this scan.
    text = "\n".join(re.sub(r'#.*$', '', l) for l in
                     p.read_text(errors='replace').splitlines())
    for m in re.finditer(r'DOWNLOAD\s+GIT\s+\S+\s+(https?://\S+)', text):
        u = m.group(1).rstrip(')').rstrip('/')
        if u.endswith('.git'):
            u = u[:-4]
        found[u] = p.parent.name
for u, mod in sorted(found.items(), key=lambda kv: kv[1]):
    if not any(u == c for c in covered):
        print(f"{mod}\t{u}")
PY
)

if [ -n "$missing" ]; then
    echo "FATAL: third-party git sources with no Forgejo mirror:" >&2
    printf '%s\n' "$missing" | sed 's/^/  /' >&2
    echo >&2
    echo "Mirror each one, then add it to ${MAP#"$ROOT"/}:" >&2
    printf '%s\n' "$missing" | awk -F'\t' '{n=$2; sub(/.*\//,"",n);
        print "  " $2 " https://forgejo.bobbalisa.org/koreader-thirdparty/" n}' >&2
    exit 1
fi

echo "coverage OK: every third-party git source has a mirror"
