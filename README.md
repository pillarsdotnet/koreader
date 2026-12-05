# KOReader, repackaged for Android 17

This is a fork of [KOReader](https://github.com/koreader/koreader) that raises
`compileSdk` and `targetSdk` from 30 to **37** (Android 17) in the
`platform/android/luajit-launcher` submodule, plus the toolchain and code
changes that level requires.

Upstream pins `targetSdk 30` (Android 11) deliberately, so its file browser
keeps broad access to shared storage. The side effect is that Android 15 and
newer refuse a clean install, showing:

> **Unsafe app blocked** — This app was built for an older version of Android
> and doesn't include the latest privacy protections.

That warning is accurate, not a false positive, and it offers only an
"Install anyway" override. This fork raises the SDK level so the warning does
not appear.

## Installing the APK from Forgejo

Every push to `main` builds `android-arm64` and publishes a **signed** APK to
the Forgejo generic package registry.

**On the phone** (easiest):

1. In Chrome, sign in to <https://forgejo.bobbalisa.org>. The registry is not
   public, so the download needs that session.
2. Open the package list:
   <https://forgejo.bobbalisa.org/pillarsdotnet/-/packages>
3. Pick `koreader-android-arm64`, newest version, and tap the `.apk` asset.
4. Chrome will ask to allow installing unknown apps — allow it, then open the
   downloaded file.

**From a computer**, with a Forgejo token that has `read:package`:

```sh
VERSION=2026.07.2-348-g761fd62f2_2026-11-15-sdk37   # from the package page
curl -fL -H "Authorization: token $FORGEJO_TOKEN" \
    -O "https://forgejo.bobbalisa.org/api/packages/pillarsdotnet/generic/koreader-android-arm64/$VERSION/koreader-android-arm64-${VERSION%-sdk37}.apk"
adb install koreader-android-arm64-*.apk
```

The package version always ends in `-sdk<N>`, recording the `targetSdk` it was
built against, so two builds of the same upstream commit at different SDK
levels cannot collide.

### It will not install over an official KOReader build

This fork is signed with a different key than upstream's, so Android treats it
as a different app and refuses to update one with the other. **Uninstall first**:

```sh
adb uninstall org.koreader.launcher
```

That is safe: KOReader keeps its settings, history and OPDS catalogues in
`/sdcard/koreader`, which an uninstall does not touch. They are picked up again
on first launch.

## Building locally

```sh
./kodev release android-arm64
```

Two things that are easy to get wrong:

- **The `v[0-9]*` tags must be reachable, or the build is silently useless.**
  `tools/describe.sh` needs them; without them the build still *succeeds* but
  produces `v0000.00-0-g<hash>` and `versionCode 12`, which Android then rejects
  as a downgrade over any real build. Two ways to lose them:
  a shallow clone (hence `fetch-depth: 0` in CI), and — easier to miss — a
  **remote with no tags at all**, because `git push` pushes branches only.
  After creating these repositories, `git push origin --tags` is a required
  step, not housekeeping. `.forgejo/apk-upload` now refuses to publish a
  `v0000.00` build rather than let one reach the registry.
- **Pin JDK 17.** The submodule's Gradle wrapper is 9.9.1, which does not run
  on a JDK as new as 25 (the usual distribution default); AGP 9.5 in turn
  requires at least 17. `JAVA_TOOL_OPTIONS` inherited from the environment also
  makes Gradle emit a banner that confuses log parsers.
  ```sh
  export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
  unset JAVA_TOOL_OPTIONS
  ```
- **Expect a large first build.** AGP installs the SDK platform and build-tools
  matching `compileSdk` on demand, into `base/toolchain/android-sdk-linux`,
  on top of the ~2 GB NDK and SDK that `kodev` fetches.

### Signing is part of the build, not an afterthought

`./kodev release android-arm64` signs the APK itself, as the last action of
`update-apk`. There is nothing extra to run and no separate CI step: a local
build and the Forgejo job take the identical code path through
`tools/sign-apk.sh`, so they cannot drift apart.

By default it reads:

| | |
| --- | --- |
| key | `~/.config/koreader-signing/koreader-release.jks` |
| password | `~/.config/koreader-signing/keystore-password` |
| alias | `koreader` |

Override with `ANDROID_KEYSTORE`, `ANDROID_KEYSTORE_PASS_FILE`,
`ANDROID_KEYSTORE_PASS` and `ANDROID_KEY_ALIAS`; CI instead supplies
`ANDROID_KEYSTORE_B64`. `ANDROID_SIGN=0` skips signing and says so loudly.
Debug builds are left alone, because AGP already signs those with the SDK debug
keystore.

**If signing fails, the build fails.** That is the point. Upstream calls
`uber-apk-signer` — a third-party wrapper around the SDK's own `zipalign` and
`apksigner` — and treats it as optional:

```sh
type -P uber-apk-signer >/dev/null && uber-apk-signer --overwrite --apks $(APK) \
    || echo 'WARNING: uber-apk-signer not found, APK is unsigned!'
```

That exits 0 whether or not anything was signed, so `kodev release` reports
success while emitting an APK Android refuses to install. And because `&&` and
`||` chain, a `uber-apk-signer` that *was* installed but then *failed* produced
the identical "not found" message and still exited 0. This fork uses the SDK's
own tools, which the build has already downloaded, so there is no extra
dependency — and a failure is a failure.

Two traps worth knowing if you ever invoke `apksigner` by hand:

- **Use `env:`, not `pass:`.** `pass:` puts the password in `argv`, where
  `/proc/<pid>/cmdline` exposes it to every process on the machine.
- **`file:` will not work.** `apksigner` reads one password per *line*, so a
  single-line password file cannot serve both `--ks-pass` and `--key-pass`;
  the second read hits EOF and signing dies with `end of file reached in
  <file>`. A password that merely *ends* in a newline fails differently and
  just as opaquely, with `keystore password was incorrect` — which is how a CI
  run failed on 2026-11-15. `tools/sign-apk.sh` strips CR/LF for that reason.

## What this fork actually changes

Raising the SDK level is one line; everything else below is what that line
drags in. The first six rows are in the `luajit-launcher` submodule; the last
four are in this repository.

| File | Change |
| --- | --- |
| `build.gradle` | `compileSdk`/`targetSdk` 30 → 37, `minSdk` 18 → 24, AGP 8.4.2 → 9.5.1, Kotlin 1.9.24 → 2.4.21, androidx core 1.6.0 → 1.13.1, appcompat 1.3.1 → 1.7.0; reads `-PkoBuildDir` because Gradle 9 removed `Project.setBuildDir` |
| `gradle/wrapper/gradle-wrapper.properties` | Gradle 8.6 → 9.9.1, with the distribution checksum pinned |
| `app/build.gradle` | the `kotlin-android` plugin **removed** (AGP 9 has built-in Kotlin and errors if it is applied), `aaptOptions` → `androidResources`, `packagingOptions` → `packaging`, `kotlinOptions` → a `kotlin { compilerOptions { … } }` block, `kotlin-stdlib-jdk7` → `kotlin-stdlib`, the `applicationVariants` output-renaming block dropped, explicit `=` for every DSL property, and dependency versions qualified as `rootProject.ext.*` |
| `gradle.properties` | `android.enableJetifier` off — nothing here uses a pre-androidx artifact |
| `AndroidManifest.xml` | `android:enableOnBackInvokedCallback="false"`; **`ACCESS_LOCAL_NETWORK` declared** — without it `targetSdk 37` cannot reach the LAN at all |
| `MainActivity.kt` | **`registerReceiver` given an explicit export flag** — without it the app crashed on every launch; fullscreen rewritten onto `WindowInsetsControllerCompat`; display-cutout mode set to `shortEdges` |
| `.forgejo/workflows/apk.yml` | caching rebuilt — see below; `actions/cache` at v6 |
| `make/android.mk` | signs via `tools/sign-apk.sh` instead of the optional `uber-apk-signer`, and a signing failure now fails the build |
| `tools/sign-apk.sh` | **new** — zipalign + apksigner with the SDK's own tools |
| `tools/android-local-network.sh` | **new** — declares `ACCESS_LOCAL_NETWORK` in the manifest, and grants it on a device |

### Why `minSdk` moved to 24

Upstream ships 18 (Android 4.3) for the sake of very old e-readers. This fork
only ever builds `android-arm64`, where 18 was never truthful: arm64 did not
exist before API 21, and koreader-base compiles its native libraries as
`aarch64-unknown-linux-android21`.

24 rather than 21 so the APK need not carry a **v1 (JAR) signature**. v1
structurally cannot protect the `META-INF` entries AGP adds, so every build
reported `WARNING: … not protected by signature`, and v1 is needed only below
API 24, where APK Signature Scheme v2 does not exist. At `minSdk 24`
`apksigner` drops v1 by itself — it reads `minSdkVersion` from the APK — so
`tools/sign-apk.sh` needed no change:

```
Verified using v1 scheme (JAR signing): false
Verified using v2 scheme (APK Signature Scheme v2): true
Verified using v3 scheme (APK Signature Scheme v3): true
```

The cost is dropping Android 5.0–6.0, irrelevant to a fork that exists to run
on Android 17. The **native** libraries deliberately stay on API 21: building
them below `minSdk` is always safe, while lowering that target would invalidate
every object in the shared ccache for nothing.

Fourteen `SDK_INT` checks in the Kotlin sources are now always true. They are
left alone — lint reports them as warnings, not errors, and rewriting
upstream's version guards would add rebase divergence for no behavioural gain.

### Why `MainActivity.kt` had to change

Android 15 (API 35) made `View.setSystemUiVisibility()` a **no-op** for any app
targeting 35 or higher, and began enforcing edge-to-edge layout. The old
`SYSTEM_UI_FLAG_*` bit soup still compiles and still runs; it simply does
nothing, so KOReader would render beneath a visible status bar. There is no way
to decline: `android:windowOptOutEdgeToEdgeEnforcement` is itself ignored from
targetSdk 36 on, and the theme's `android:windowFullscreen` goes with it.
`WindowInsetsControllerCompat` is the supported replacement and is backed by the
old flags below API 30, so one code path covers `minSdk 21` upward.

`BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE` is the equivalent of the old
`IMMERSIVE_STICKY`: an edge swipe reveals the bars translucently and they
retreat by themselves, without resizing the surface under KOReader.

### Why the event receiver needs an export flag

This one is a crash, not a nicety. At targetSdk 34 or above KOReader died before
drawing anything, showing only its own `CrashReportActivity`:

```
java.lang.SecurityException: One of RECEIVER_EXPORTED or RECEIVER_NOT_EXPORTED
should be specified when a receiver isn't being registered exclusively for
system broadcasts
```

Android 14 requires every runtime-registered receiver to declare whether it is
exported, unless its filter holds only protected broadcasts. `EventReceiver`'s
does not. Upstream has never hit this — it pins targetSdk 30, and no commit
there has ever touched `RECEIVER_*`.

**It must be `RECEIVER_EXPORTED`, and the difference is not cosmetic.**
`ACTION_POWER_CONNECTED` and `ACTION_POWER_DISCONNECTED` are protected
broadcasts only the system can send, but `DownloadManager.ACTION_DOWNLOAD_COMPLETE`
is *not* protected and arrives from `com.android.providers.downloads` under a
separate uid. `RECEIVER_NOT_EXPORTED` would register without complaint and then
silently never deliver a finished download, breaking OPDS and Wallabag fetches
with nothing in any log to explain it. Exporting costs nothing for the two power
actions, because forging a protected broadcast raises `SecurityException`.

If a future rebase drops this line, the symptom is "the app installs and then
immediately crashes" — look here first.

### Why predictive back is switched off

targetSdk 36 turns the predictive back gesture on by default. KOReader's
`MainActivity` is a `NativeActivity` that consumes `KEYCODE_BACK` in native
code, so there is no `OnBackInvokedCallback` to migrate to without reworking
KOReader's own input path. Google documents the manifest opt-out as a migration
bridge rather than a permanent setting, so expect to revisit this.

### Why the local network permission had to be declared

Android 17 (API 37) gates connections to private addresses behind
`ACCESS_LOCAL_NETWORK`. Upstream pins `targetSdk 30` and never meets the gate;
this fork sets 37, so **raising the SDK level is what introduced the problem.**
It is not an upstream bug and there is nothing to report there.

The failure mode is the reason this section exists. Nothing tells you what is
wrong:

- no permission prompt is ever shown,
- no error reaches the app, because the request dies before a socket opens,
- a packet capture on the destination shows **zero packets**,
- the device's own shell reaches the same host fine, since the gate is
  per-app and the shell uid is not gated,
- and `dumpsys package` reports `granted=true` while denying, with
  `REVOKED_COMPAT` in the flags as the only hint that the grant is overridden.

Measured on a Pixel 9a running Android 17 on 2026-11-22: opening an OPDS
catalog at `http://10.0.0.2:8080/opds` gave "Cannot get catalog", zero packets
at the server, and a fresh `rejectTime` on the app-op at the moment of the tap.
Chrome on the same device and the same network failed identically with
`ERR_TOO_MANY_RETRIES`; its `chrome://net-export` log held 384
`ERR_LOCAL_NETWORK_PERMISSION_MISSING` events against **zero** permission
requests, which is what finally named the cause.

Two fixes look like they work and do not:

- `cmd appops set <pkg> ACCESS_LOCAL_NETWORK allow` **without `--uid`** flips a
  package-level entry while a uid-level entry stays `ignore`. The command
  succeeds and nothing changes.
- On a build whose manifest does not declare the permission, the same command
  exits 0 and silently leaves the mode at `ignore`. `pm grant` refuses outright.
  There is no device-side fix; the manifest is the fix.

`tools/android-local-network.sh` reports all of this, patches the manifest, and
grants the permission on a connected device:

```sh
./tools/android-local-network.sh            # report, change nothing
./tools/android-local-network.sh --patch    # add it to the manifest
./tools/android-local-network.sh --grant    # grant it on a device
```

A build made before the manifest change cannot be repaired on the device, so
`--grant` says so instead of appearing to succeed. Rebuild and reinstall first.

## CI build time

A full run went from **9.3 minutes to ~2.5**, entirely by fixing caches that
were configured but had never once worked.

| | |
| --- | --- |
| no caches | 9.3 min |
| toolchain cache working | 4.0 min |
| + ccache working | 3.7 min |
| + Gradle cache working | **~2.5 min** |

Four things were wrong, and each was silent:

- **Nothing was ever saved.** `actions/cache` writes in a post-step gated on
  job success, and every run was failing at signing, so each one discarded a
  freshly downloaded 2.3 GB toolchain and a full ccache. Restore and save are
  now separate steps, with the saves at the end of the job under `always()`.
- **ccache pointed at a directory that does not exist.** The workflow cached
  `~/.ccache`, the pre-4.0 location; the image ships ccache 4.9, which uses
  `~/.cache/ccache`. Every build recompiled the whole native tree while
  appearing to have a compiler cache. `CCACHE_DIR` is pinned to `/ccache` now,
  absolute, so the two cannot drift apart again.
- **`GRADLE_USER_HOME` was not cached at all**, so every run re-downloaded the
  ~130 MB Gradle distribution plus AGP, Kotlin and androidx. Pinned to
  `/gradle`, with `caches/modules-2` and `wrapper/dists` cached — not the whole
  directory, which would drag in daemon logs and lock files that change every
  run.
- **The toolchain cache key ignored the SDK level.** AGP installs the platform
  and build-tools matching `compileSdk` on demand, and `actions/cache` does not
  re-save on a key hit, so a `compileSdk` bump would re-download the new
  platform forever. `build.gradle` is in the key now.

**Gradle's configuration cache is deliberately not cached.** `make/android.mk`
passes the version as `-PversCode`/`-PversName` from `git describe`, and Gradle
discards that cache whenever a Gradle property changes. Every CI run builds a
new commit, so it misses by construction — the log says so verbatim. Reusing it
would mean changing how the version reaches Gradle, for about 49 seconds.

`actions/cache` is pinned at **v6**. v4.3.0's bundled `dist` still contains
`require("punycode")`, and the runner executes it on Node 24, so every run
printed three `DEP0040` deprecation warnings. v5 and v6 contain no reference to
punycode. Both were verified at runtime before adopting, because the cache
protocol is the one thing static comparison cannot settle.

### Third-party sources come from Forgejo, not GitHub

The native build pulls **59 third-party sources** straight from the internet,
in two different ways:

| Form | Count | Where from | Redirected by |
| --- | --- | --- | --- |
| `DOWNLOAD GIT` clone | 21 | 19 github.com, 2 gitlab.com | `git config insteadOf` |
| `DOWNLOAD URL` archive | 38 | 31 github.com, 7 elsewhere | the `WGET` wrapper |

(Two more `external_project` blocks build from in-tree sources and download
nothing, which accounts for all 61.)

None of that is cached. The Actions caches hold the NDK, the SDK and Gradle;
ccache holds compiled objects, not source fetches. So an upstream outage fails
the build no matter how warm everything is.

**The two forms are easy to conflate, and doing so hides 38 of the 59.** A scan
written for `DOWNLOAD GIT` finds nothing in an archive entry, because
`DOWNLOAD URL <md5>` puts the checksum exactly where that pattern expects the
URL. The first version of this work mirrored the 21 git repositories, reported
the build independent of GitHub, and left 31 github.com archive downloads
untouched — with a coverage check that called it complete.

That is not hypothetical. Run 411 died four seconds into the native build with
**35 HTTP 503s from github.com** across eight repositories, with all three
caches restored and nothing wrong with the commit. A re-run minutes later was
green.

Each of the 21 repositories is now a **pull mirror** under
[`koreader-thirdparty`](https://forgejo.bobbalisa.org/koreader-thirdparty),
re-syncing from upstream every 8 hours. The 38 archives (162 MB) live in that
organisation's **generic package registry**, under
`thirdparty-src/<first 16 hex of sha256(url)>/<basename>`. The URL hash is the
key because the basenames collide hopelessly — GitHub tag archives are all
named `v1.1.0.tar.gz`, `v0.24.2.tar.gz` and the like — and because deriving
the slot from the URL alone means `tools/wget-mirror` needs no lookup table to
keep in step. Every archive was checked against the MD5 the build pins before
it was uploaded.

**The redirection is `git config`, not a source edit.** Changing each
`thirdparty/*/CMakeLists.txt` to name a mirror would conflict with
`git rebase upstream/master` forever, in a submodule whose entire workflow is
rebasing onto upstream. `url.<mirror>.insteadOf <upstream>` keeps upstream's
files byte-identical, so a rebase has nothing to collide with. The upstream
side of each mapping is written without a trailing `.git`, because git matches
`insteadOf` by prefix and the bare form then covers both spellings.

Archives go through `tools/wget-mirror`, set as `WGET` in the build step.
`base/Makefile.defs` reads `$(or $(WGET),wget …)` and hands it to CMake as
`set(WGET …)`, which `koenv.sh` interpolates into `download_archive` — so one
environment variable redirects every archive fetch, again without editing a
file upstream owns. A mirror miss logs and falls back to the original URL, so
the wrapper can only ever add a source, never remove one; and the build
MD5-checks each archive after fetching, so a wrong copy is caught by the build
itself rather than compiled.

Two things the scripts do that are easy to leave out:

- **The check fails when `thirdparty` gains an unmirrored source, of either
  kind.** Upstream adds and drops dependencies; a check that quietly misses one
  restores the exact fragility this removes, and shows no symptom until
  github.com is next down. Verified by planting both an unmirrored git URL and
  an unmirrored archive and confirming a red run that lists both — including
  the `# comment` after a revision that hid `luasec` and `djvulibre` from the
  first version of the scan.
- **It leaves this repository's own submodules alone.** `koreader-fonts`,
  `koreader-translations` and `test-data` still come from GitHub, because they
  are fetched by `actions/checkout`, not by the thirdparty machinery. They
  remain an exposure to a GitHub outage; mirroring them is a separate job.

**The redirected fetches need credentials, because every repository on this
instance is private.** `url.<mirror>.insteadOf` rewrites the URL and nothing
more, so a redirected clone arrives unauthenticated and git asks for a
username it has no way to read:

```
fatal: could not read Username for 'https://forgejo.bobbalisa.org'
```

`MIRROR_READ_TOKEN` supplies it, as an `extraheader` keyed on the
`koreader-thirdparty` path rather than on the server. Scoping matters: the
job's own checkout sets an `extraheader` for this same host, and git
accumulates matching values rather than choosing one, so a server-wide key
risks sending two `Authorization` headers on one request.

The redirect landed 2026-11-15 and this gap went unnoticed until 2026-12-05,
because a build whose runner workspace already held the third-party sources
never fetched them. The three `actions/cache` entries cover the NDK, the SDK
and Gradle -- not `thirdparty/*/build/downloads` -- so nothing in the cache
explains it; a reused workspace does. Treat a green `APK` run as evidence the
redirect works only when the run actually fetched something.

**A `base` bump fires that check, and here is the fix.** Advancing the `base`
submodule re-pins third-party versions, and a new version is a new URL, so a
new slot: 2026-12-04 pointing `base` at `koreader-base`'s `main` bumped
`certifi`, `mupdf`, `tesseract` and `zstd` and the build died at the check
before compiling. The slots are keyed by URL, so the old ones stay valid and
the registry accumulates -- 45 slots for the 38 archives the build currently
pulls. Nothing needs pruning; a superseded slot costs disc and nothing else.

Mirror each one the check names by downloading it, verifying it against the
MD5 that `base/thirdparty/<pkg>/CMakeLists.txt` pins, and uploading it to the
slot derived from the URL:

```sh
url=https://github.com/facebook/zstd/releases/download/v1.6.0/zstd-1.6.0.tar.gz
curl -sSLO "$url"
md5sum "${url##*/}"          # must equal the MD5 in the CMakeLists
curl -H "Authorization: token $FORGEJO_TOKEN" -X PUT --upload-file "${url##*/}" \
  "https://forgejo.bobbalisa.org/api/packages/koreader-thirdparty/generic/thirdparty-src/$(printf '%s' "$url" | sha256sum | cut -c1-16)/${url##*/}"
```

**Verify the MD5 before uploading, not after.** The build checks it too, but a
bad mirror copy then fails every build until someone notices, where checking
here costs one command. Where a `CMakeLists` lists several URLs, mirror the
first: `download_archive` tries them in order, so that is the one `wget` is
handed first. Fetch the uploaded copy back and re-check its MD5 -- the slot is
a hash of the URL, so a typo in the URL uploads successfully to a slot nothing
will ever read.

Run `./tools/use-forgejo-mirrors.sh` locally to get the same git redirection
(and `export WGET=$PWD/tools/wget-mirror` for archives),
`--check` to verify coverage without changing anything, and `--unset` to undo.
Applying twice is safe.

### The vulnerability scan, and the 62 findings it ignores

The workflow runs `trivy fs .` after the toolchain cache and before the
build, so a finding fails in two minutes rather than forty. The binary and
the database both come from this instance — see
[`trivy-mirror`](../trivy-mirror) — for the same reason the third-party
sources do: otherwise this job reaches `github.com` for the binary and
`ghcr.io` for a 142 MB database on every cold cache, which is the exposure
the mirror work removed everywhere else. `trivy.yaml` at the repository root
carries the settings — including `exit-code: 1`, so
**any** finding at any severity fails, with no severity floor — and trivy
reads that file automatically, so a bare `trivy fs .` by hand runs the same
scan CI runs. A local scan that disagreed with the workflow would only teach
people to ignore the workflow.

It skips one directory, `base/toolchain`, and the reason is worth writing
down because the number is alarming. The auto-downloaded Android NDK carries
Google's own `fetchartifact` helper, whose `poetry.lock` pins `aiohttp`
3.8.4 and `idna` 3.4: **62 findings on 2026-11-21, 15 of them high.** None
of them is reachable.

- The lock is not tracked by this repository or by `koreader-base`;
  `koreader-base/.gitignore` ignores `/toolchain/android-ndk-r*` because the
  build downloads it. There is nothing here to raise.
- `aiohttp` is not installed anywhere in the tree. Only the lock naming it
  exists, so nothing vulnerable is present to run.
- Nothing outside the NDK directory references `fetchartifact` or
  `fetch_artifact`, so the build never invokes it.
- It is a Python library for pulling artifacts off Google's build servers,
  and the APK is native code, Lua and Java. It cannot reach the package.

Raising it would mean patching a vendor SDK tarball to fix code that never
executes. Drop the entry if the NDK is ever tracked, or if something in the
build starts using `fetchartifact`.

The gate was proved to fail before being trusted: a planted
`package-lock.json` pinning `lodash` 4.17.20 made the scan exit 1 with four
advisories, and removing it returned exit 0. A scan that has only ever
passed is not evidence of anything.

## Where the ceiling is now

Nothing is outstanding. `targetSdk 37` is reached and the native libraries are
16 KB-page aligned.

| Was blocked on | Outcome |
| --- | --- |
| `targetSdk 37` | Done. AGP 9.5.1 on Gradle 9.9.1, Kotlin 2.4.21. |
| 16 KB memory pages | Done. NDK r23c → **r28c** (clang 12 → 19) in the `koreader-base` fork. |
| `targetSdk 38` | API 38 is not released. |

### 16 KB pages, measured

From NDK r27 the linker defaults to `-z max-page-size=16384`, so the fix was
the toolchain rather than the source. Read out of the built APK:

```
libioctl.so                0x1000 -> 0x4000
libkoreader-monolibtic.so  0x1000 -> 0x4000
libluajit-launcher.so      0x1000 -> 0x4000
libluajit.so               0x1000 -> 0x4000
libsdcv.so                 0x1000 -> 0x4000
```

This README previously called that "the one real piece of work, not a version
bump", expecting a seven-major-version compiler jump to fight every third-party
library KOReader builds. It did not. clang 19 produced **one** error in the
whole tree, and not in third-party code:

```
jni/main.c:87: error: 'ALooper_pollAll' is unavailable: obsoleted in Android 1
```

mupdf, crengine, djvulibre, tesseract, leptonica, libressl, glib, harfbuzz,
freetype and LuaJIT all compiled clean. The cost was the toolchain pin and one
event loop.

That one fix is not a rename, and a future rebase should not "simplify" it
back. `ALooper_pollAll` dispatched callback-registered descriptors internally
and never surfaced them, so it returned an identifier (`>= 0`) or a negative
status. `ALooper_pollOnce` also returns `ALOOPER_POLL_CALLBACK` (-2). Under the
original `>= 0` loop condition that value ends the wait loop, and KOReader goes
on to launch its Lua assets *before the window is ready* — an intermittent
startup race. `POLL_CALLBACK` has to mean "keep waiting", explicitly.

`NDKABI` for 32-bit also moves 18 → 21: the NDK removed every API level below
21 in r26, so r28c ships no sysroot for 18 at all. Upstream's 18 was already
untrue for arm64.

### Why AGP 9 was a break, not a bump

Worth recording, because the failures are indirect and a future rebase will
meet them again:

- **The `kotlin-android` plugin is an error now.** AGP 9 has built-in Kotlin
  and refuses `org.jetbrains.kotlin.android` outright.
- **Groovy space-assignment no longer sets Android DSL properties.** The
  symptom is not a syntax error but `project ':app' does not specify
  compileSdk`, with the line plainly present.
- **`android.enableJetifier`, `nonTransitiveRClass` and `nonFinalResIds` are
  gone.** AGP 9 behaves as though the R-class flags were true.
- **The `applicationVariants` API is gone**, and its replacement cannot rename
  an APK — hence the glob in `make/android.mk`.
- **Gradle 9 removed `Project.setBuildDir`.** `-PbuildDir` would now be
  accepted and silently ignored, leaving the APK where nothing looks for it.
  Hence `-PkoBuildDir`, read explicitly.
- **Implicit parent-project property lookup is deprecated** and fails in
  Gradle 10, so dependency versions are qualified `rootProject.ext.*`.

### The 16 KB gap, measured

Every shipped library is still 4 KB-aligned:

```
$ readelf -lW lib/arm64-v8a/libluajit.so | awk '$1=="LOAD"{print $NF; exit}'
0x1000                      # 16 KB support needs 0x4000
```

This is the one piece of genuine work left: KOReader is overwhelmingly native
code and LuaJIT maps executable memory in ways sensitive to page size. It is a
Google Play submission requirement and it matters on a device booted with a
16 KB kernel; it is **not** a blocker for sideloading onto a 4 KB device.
Pixels still boot 4 KB by default — 16 KB is an opt-in "Boot with 16KB page
size" toggle in developer options, and enabling it requires a device wipe — and
nothing here is published to Play.

## Repository layout

Three repositories are forked, and two of them carry the same pair of branches:

| Fork | Carries |
| --- | --- |
| `pillarsdotnet/koreader` | this repository: `make/android.mk`, `tools/sign-apk.sh`, `.forgejo/` |
| `pillarsdotnet/android-luajit-launcher` | the SDK level, the AGP 9 toolchain and the Android code changes |
| `pillarsdotnet/koreader-base` | the NDK bump for 16 KB page support |

- `main` — this fork's work. CI runs from here, and `rebase.yml` replays it
  onto `upstream` on every push.
- `upstream` — a pure mirror of `upstream/master`, carrying no local commits.
  `rebase.yml` fast-forwards it from upstream before each replay, so it records
  what upstream said the last time `main` moved.

  **It is called `upstream` and not `master`, and the name is load-bearing.**
  This branch was deleted from Forgejo on 2026-11-15, when it was still called
  `master`: upstream's `doc_and_l10n_update.yml` runs on a push to `master`,
  and jobs reached through `build.yml` ask for `macos-15`, `macos-13` and
  `macos-latest`. No runner here offers those labels, so each push left jobs
  queued that can never start and never time out — 49 of them had piled up,
  burying the real `APK` runs in the Actions tab and making it look like the
  latest commits had not built at all. They had; the artifact was in the
  package registry the whole time.

  Forgejo reads `.github/workflows` as well as `.forgejo/workflows`, and this
  branch is upstream's tree, so it still carries upstream's workflow files.
  Renaming it does **not** by itself keep them quiet — `koreader-base`'s
  upstream `build.yml` is `on: [push, pull_request]`, with no branch filter at
  all, and the manual push that created the branch there started two `macos-15`
  jobs no runner can claim. They were cancelled and deleted the same day.

  **What keeps it quiet is that `rebase.yml` pushes with the job token, and a
  job-token push creates no workflow runs at all.** Measured twice on
  2026-12-04: a token force-push of `main` in `python-kasa` produced no runs,
  not even `lint`, which has no filter; and a token push of `braces`'
  `upstream` branch, whose upstream CI runs on a bare `push:`, restored the
  branch and produced nothing, while the manual push that had rewound it
  produced nine. So the branch is only dangerous when a **person** pushes it,
  and nobody needs to — CI maintains it.

  Push this branch by hand and you get the November pile-up back. If queued
  macOS jobs do appear, that is the cause; cancel each run before deleting it
  (see below), and do not delete the branch, because `rebase.yml` pushes it
  back on the next run.

  **A `waiting` run is invisible in the Actions task list.** The
  `/actions/tasks` endpoint only reports runs a runner has picked up, so the
  two stuck jobs above looked like "no runs at all" until
  `/user/actions/runners/jobs` showed the queue. Check that endpoint, not the
  task list, when asking whether a push started anything.

  `apk.yml` keeps `branches-ignore: [upstream]` as a second line of defence: it
  stops *our* workflow running on a mirror branch, which is a separate question
  from upstream's workflow running on it.

  **The forked submodules carry the same two branches**, because each carried
  its own copy of upstream's `.github/workflows` too. `koreader-base` was
  renamed to this layout on 2026-12-04 and has the same `rebase.yml`.
  `android-luajit-launcher` still has only `main`: it is not in
  `~/src/forgejo`, so the sweep that renamed the others did not reach it.

  To confirm the mirror branch is still a pure mirror:

  ```sh
  git rev-list --count origin/upstream ^upstream/master   # must print 0
  ```

Two things to know before clearing runs that have already piled up:

- **A run must be cancelled before it can be deleted.** Forgejo refuses to
  delete one that has not finished, and reports that as HTTP **500** rather
  than 400, so it reads like a server fault:
  `cannot delete run 308 because it has not completed yet`. A `waiting` run
  that no runner can claim never finishes on its own, so `POST .../cancel`
  then `DELETE .../runs/{id}` — both answer 204. Deleting 49 runs without
  cancelling first fails 49 times and changes nothing.
- **A default branch cannot be deleted.** `koreader-base` had `master` as its
  default on Forgejo, so the branch had to be reassigned first:
  `PATCH /api/v1/repos/{owner}/{repo}` with `{"default_branch":"main"}`.
  `koreader` already defaulted to `main`, which is why it needed no such step.

`rebase.yml` does this for `koreader` and `koreader-base` on every push to
`main`, and fails the push when the replay conflicts.

The submodule pointer used to be what conflicted, and no longer is. `base`
pointed at `koreader-base`'s `ndkabi24`, which branched off before upstream's
own `base` commit, so the two pointers had no merge base and git refused to
merge them -- "Failed to merge submodule base (commits don't follow
merge-base)" -- on every single replay. Repointing `base` at `koreader-base`'s
`main` fixed it for good on 2026-12-04: `main` there sits directly on upstream
`koreader-base`, which makes it a strict descendant of whatever `koreader`'s
upstream pins, so the pointer now merges by fast-forward. `ndkabi24` carries
the same three patches and is no longer referenced by anything.

To do the whole set by hand:

```sh
git fetch upstream --tags
git rebase upstream/master          # in this repository
git -C platform/android/luajit-launcher fetch upstream
git -C platform/android/luajit-launcher rebase upstream/master
git -C base fetch upstream
git -C base rebase upstream/master
```

`.gitmodules` points the forked submodules at **relative** URLs
(`../android-luajit-launcher.git`, `../koreader-base.git`) so they resolve over
SSH for a local checkout and over HTTPS inside CI, where only the job token
exists. The submodules upstream owns outright — `l10n`, `resources/fonts`,
`test` — still point at GitHub.

### CI secrets

The `APK` workflow needs five Actions secrets:

| Secret | What |
| --- | --- |
| `REGISTRY_TOKEN` | Forgejo token with `write:package` |
| `SUBMODULE_TOKEN` | Forgejo token with `read:repository`, limited to this repository, `koreader-base` and `android-luajit-launcher` |
| `MIRROR_READ_TOKEN` | Forgejo token with `read:repository`, limited to the 21 `koreader-thirdparty` mirrors |
| `ANDROID_KEYSTORE_B64` | `base64 -w0 ~/.config/koreader-signing/koreader-release.jks` |
| `ANDROID_KEYSTORE_PASS` | contents of `~/.config/koreader-signing/keystore-password` |

`SUBMODULE_TOKEN` is set on this repository rather than on the account, because
only this build needs it. **The job's own token cannot stand in for it.** It is
scoped to the repository it runs in, and `base` and
`platform/android/luajit-launcher` are two other private repositories, so the
recursive checkout answered `remote: Forbidden` and HTTP 403 on both and the
build failed before it compiled anything. That is what broke the `APK` job
between 2026-11-23 and 2026-12-04.

Create it with the repository list attached, so it cannot read the rest of the
account:

```sh
curl -X POST -H "Authorization: token $FORGEJO_TOKEN" \
  -H 'Content-Type: application/json' \
  https://forgejo.bobbalisa.org/api/v1/admin/users/pillarsdotnet/tokens \
  -d '{"name":"koreader-submodules","scopes":["read:repository"],
       "repositories":[{"owner":"pillarsdotnet","name":"koreader"},
                       {"owner":"pillarsdotnet","name":"koreader-base"},
                       {"owner":"pillarsdotnet","name":"android-luajit-launcher"}]}'
```

Confirm the limit holds by pointing it at a fourth repository and checking it
is refused — a token created without `repositories` reads everything this
account owns, and nothing in the response says so except that field being
null.

A password pasted from that file carries its **trailing newline**, and
`apksigner` counts the newline as part of the password — reporting only
`keystore password was incorrect`, which looks identical to a genuinely wrong
one. That cost a CI run on 2026-11-15. `tools/sign-apk.sh` strips CR/LF from
both secrets, so the paste is forgiving now, and it prints a 16-hex SHA-256
prefix of each so CI and local values can be compared without ever printing
them.

The signing key is **not** in this repository and must not be. Losing it means
future builds cannot update an installed copy; back it up alongside the
password.

---

*Upstream README follows.*

[![KOReader](https://raw.githubusercontent.com/koreader/koreader.github.io/master/koreader-logo.png)](https://koreader.rocks)

#### KOReader is a document viewer primarily aimed at e-ink readers.

[![AGPL Licence][badge-license]](COPYING)
[![Latest release][badge-release]][link-gh-releases]
[![Gitter][badge-gitter]][link-gitter]
[![Mobileread][badge-mobileread]][link-forum]
[![Build Status][badge-circleci]][link-circleci]
[![Coverage Status][badge-coverage]][link-coverage]
[![Weblate Status][badge-weblate]][link-weblate]

[Download](https://github.com/koreader/koreader/releases) •
[User guide](http://koreader.rocks/user_guide/) •
[Wiki](https://github.com/koreader/koreader/wiki) •
[Developer docs](http://koreader.rocks/doc/)

## Main features

* **portable**: runs on embedded devices (Cervantes, Kindle, Kobo, PocketBook, reMarkable), Android and Linux computers. Developers can run a KOReader emulator in Linux and MacOS.

* **multi-format documents**: supports fixed page formats (PDF, DjVu, CBT, CBZ) and reflowable e-book formats (EPUB, FB2, Mobi, DOC, RTF, HTML, CHM, TXT). Scanned PDF/DjVu documents can also be reflowed with the built-in K2pdfopt library. [ZIP files][link-wiki-zip] are also supported for some formats.

* **full-featured reading**: multi-lingual user interface with a highly customizable reader view and many typesetting options. You can set arbitrary page margins, override line spacing and choose external fonts and styles. It has multi-lingual hyphenation dictionaries bundled into the application.

* **integrated** with *calibre* (search metadata, receive ebooks wirelessly, browse library via OPDS), *Wallabag*, *Wikipedia*, *Google Translate* and other content providers.

* **optimized for e-ink devices**: custom UI without animation, with paginated menus, adjustable text contrast, and easy zoom to fit content or page in paged media.

* **extensible**: via plugins

* **fast**: on some older devices, it has been measured to have less than half the page-turn delay as the built in reading software.

* **and much more**: look up words with StarDict dictionaries / Wikipedia, add your own online OPDS catalogs and RSS feeds, over-the-air software updates, an FTP client, an SSH server, …

Please check the [user guide](http://koreader.rocks/user_guide/) and the [wiki][link-wiki] to discover more features and to help us document them.

## Screenshots

<a href="https://github.com/koreader/koreader-artwork/raw/master/koreader-menu.png"><img src="https://github.com/koreader/koreader-artwork/raw/master/koreader-menu-thumbnail.png" alt="" width="200px"></a>
<a href="https://github.com/koreader/koreader-artwork/raw/master/koreader-footnotes.png"><img src="https://github.com/koreader/koreader-artwork/raw/master/koreader-footnotes-thumbnail.png" alt="" width="200px"></a>
<a href="https://github.com/koreader/koreader-artwork/raw/master/koreader-dictionary.png"><img src="https://github.com/koreader/koreader-artwork/raw/master/koreader-dictionary-thumbnail.png" alt="" width="200px"></a>

## Installation

Please follow the model specific steps for your device:

[Android](https://github.com/koreader/koreader/wiki/Installation-on-Android-devices) •
[Cervantes](https://github.com/koreader/koreader/wiki/Installation-on-BQ-devices) •
[Kindle](https://github.com/koreader/koreader/wiki/Installation-on-Kindle-devices) •
[Kobo](https://github.com/koreader/koreader/wiki/Installation-on-Kobo-devices) •
[Linux](https://github.com/koreader/koreader/wiki/Installation-on-desktop-linux) •
[Pocketbook](https://github.com/koreader/koreader/wiki/Installation-on-PocketBook-devices) •
[reMarkable](https://github.com/koreader/koreader/wiki/Installation-on-Remarkable)


## Development

[Setting up a build environment](doc/Building.md) •
[Collaborating with Git](doc/Collaborating_with_Git.md) •
[Building targets](doc/Building_targets.md) •
[Porting](doc/Porting.md) •
[Developer docs](http://koreader.rocks/doc/)

## Support

KOReader is developed and supported by volunteers all around the world. There are many ways you can help:

- [fix bugs][link-issues-bugs] and [implement new features][link-issues-features]
- [translate the program into your language][link-weblate] or improve an existing translation
- document lesser-known features on the [wiki][link-wiki]
- help others with your knowledge on the [forum][link-forum]

Right now we only support [liberapay](https://liberapay.com/KOReader) donations.

## Contributors

[![Last commit][badge-last-commit]][link-gh-commits]
[![Commit activity][badge-commit-activity]][link-gh-insights]

[badge-bountysource]:https://img.shields.io/bountysource/team/koreader/activity?color=red
[badge-circleci]:https://circleci.com/gh/koreader/koreader.svg?style=shield
[badge-coverage]:https://codecov.io/gh/koreader/koreader/branch/master/graph/badge.svg
[badge-commit-activity]:https://img.shields.io/github/commit-activity/m/koreader/koreader
[badge-gitter]:https://img.shields.io/gitter/room/koreader/koreader?color=red
[badge-last-commit]:https://img.shields.io/github/last-commit/koreader/koreader?color=orange
[badge-license]:https://img.shields.io/github/license/koreader/koreader
[badge-release]:https://img.shields.io/github/release/koreader/koreader.svg
[badge-mobileread]:https://img.shields.io/badge/forum-on_mobileread-lightgrey
[badge-weblate]:https://hosted.weblate.org/widgets/koreader/-/koreader/svg-badge.svg

[link-bountysource]:https://www.bountysource.com/teams/koreader
[link-circleci]:https://circleci.com/gh/koreader/koreader
[link-coverage]:https://codecov.io/gh/koreader/koreader
[link-forum]:http://www.mobileread.com/forums/forumdisplay.php?f=276
[link-gh-commits]:https://github.com/koreader/koreader/commits/master
[link-gh-insights]:https://github.com/koreader/koreader/pulse
[link-gh-releases]:https://github.com/koreader/koreader/releases
[link-gitter]:https://gitter.im/koreader/koreader
[link-issues-bugs]:https://github.com/koreader/koreader/issues?q=is%3Aopen+is%3Aissue+label%3Abug
[link-issues-features]:https://github.com/koreader/koreader/issues?q=is%3Aopen+is%3Aissue+label%3Aenhancement
[link-weblate]:https://hosted.weblate.org/engage/koreader/?utm_source=widget
[link-wiki]:https://github.com/koreader/koreader/wiki
[link-wiki-zip]:https://github.com/koreader/koreader/wiki/ZIP
