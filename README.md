# KOReader, repackaged for Android 15 and newer

This is a fork of [KOReader](https://github.com/koreader/koreader) that exists
to carry **one change**: `compileSdk` and `targetSdk` are raised from 30 to 34
in the `platform/android/luajit-launcher` submodule.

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
VERSION=2026.07.2-328-g457a96845_2026-11-14-sdk34   # from the package page
curl -fL -H "Authorization: token $FORGEJO_TOKEN" \
    -O "https://forgejo.bobbalisa.org/api/packages/pillarsdotnet/generic/koreader-android-arm64/$VERSION/koreader-android-arm64-${VERSION%-sdk34}.apk"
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

- **Use a full clone, not a shallow one.** The version string comes from
  `tools/describe.sh`, which needs the `v[0-9]*` tags. Without them the build
  still succeeds but produces `v0000.00-0-g<hash>` and `versionCode 12`, and
  that low version code makes Android reject the install as a downgrade.
- **Pin JDK 17.** The submodule's Gradle wrapper is 8.6, which refuses any JDK
  newer than 21:
  ```sh
  export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
  unset JAVA_TOOL_OPTIONS
  ```

`kodev` also treats signing as optional — with `uber-apk-signer` absent it
warns `APK is unsigned!` and still exits 0, leaving an APK Android will not
install. CI signs explicitly in `.forgejo/apk-sign`; locally, sign with the
`apksigner` from `base/toolchain/android-sdk-linux/build-tools/*/`.

## Why 34 and not 36 or 37

34 is the ceiling of the pinned toolchain. Each step beyond it pulls in the
next dependency:

| Target | Also requires |
| --- | --- |
| `compileSdk 35` | Android Gradle Plugin ≥ 8.6 (currently 8.4.2), Gradle ≥ 8.7 |
| `compileSdk 36` | AGP ≥ 8.9, Gradle ≥ 8.11 |
| Android 15+ properly | Native libraries aligned for 16 KB memory pages, needing **NDK r28+** against the pinned **r23c** |

That last row is the real work, not a version bump: KOReader is overwhelmingly
native code, and LuaJIT maps executable memory in ways sensitive to page size.
16 KB alignment is a Google Play submission requirement and matters on devices
running 16 KB kernels; it is not a blocker for sideloading on a 4 KB device.

## Repository layout

- `master` — clean mirror of upstream, no local commits.
- `main` — this fork's branch: the SDK bump plus `.forgejo/`. CI runs from here.

To rebase onto a new upstream release:

```sh
git fetch upstream --tags
git rebase upstream/master          # in this repository
git -C platform/android/luajit-launcher fetch upstream
git -C platform/android/luajit-launcher rebase upstream/master
```

`.gitmodules` points `luajit-launcher` at a **relative** URL
(`../android-luajit-launcher.git`) so it resolves over SSH for a local checkout
and over HTTPS inside CI, where only the job token exists.

### CI secrets

The `APK` workflow needs three Actions secrets:

| Secret | What |
| --- | --- |
| `REGISTRY_TOKEN` | Forgejo token with `write:package` |
| `ANDROID_KEYSTORE_B64` | `base64 -w0 ~/.config/koreader-signing/koreader-release.jks` |
| `ANDROID_KEYSTORE_PASS` | contents of `~/.config/koreader-signing/keystore-password` |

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
