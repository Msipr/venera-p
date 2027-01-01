# Venera-P

**Public preview `v0.1.0-preview.1`** — a comic reader for local and
network comics, focused on large-screen reading, personal organization,
and reading records.

Venera-P is a fork of [venera-app/venera](https://github.com/venera-app/venera).
This preview snapshot contains modifications made through **2026-12-31**.
Project code is published under the same license as upstream: **GPL-3.0**
(see [LICENSE](LICENSE), unchanged from upstream; third-party data
files are licensed separately, see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).

> This is a preview build for evaluation and code review. Interfaces,
> settings keys, and on-disk formats may still change before a stable
> release. Several newer subsystems are implemented and covered by
> automated tests but have not yet completed full on-device acceptance;
> they are marked as such in the table below.

## Feature status

### Implemented and usable

| Area | Notes |
|---|---|
| Core reader | Multiple reading modes/directions, page filtering, badges (page/clock/battery), end-of-chapter handling |
| Comic sources | JavaScript comic-source configs (upstream format, see `doc/comic_source.md`), source index loading |
| Local comics | Import from files/photos, per-chapter page management, local detail snapshots with optional online binding |
| Library | Favorites, history, downloads, keyword search and per-source filters |
| Dual-pane layout | Left/right panes by default on wide screens, top/bottom and auto modes, narrow screens fall back to single pane |
| Tabs & desktops | Tab overview, custom/source groups, multiple desktops, idle-tab hiding |
| Gesture buttons | Draggable floating page/panel/read buttons, auto-hide in reader settings and overview |
| List modes | Vertical, horizontal whole-viewport, and vertical with horizontal-swipe page turns |
| Settings | Unified categorized settings with search; reader settings expanded in place |
| Sync & backup | WebDAV sync with local-only settings isolation, manual backup export/import |

### Basic / in development / experimental

| Area | Status |
|---|---|
| Topic hub & smart topics | Tag/author/custom/smart topics, discover portal — implemented, device acceptance incomplete |
| Follow updates | Update/catch-up reminders per topic/source — implemented, device acceptance incomplete |
| Core Reading home | Cover carousel / multi-cover motion — implemented, visual tuning ongoing |
| Theme engine & Icon Studio | Declarative themes, custom icons; video backgrounds are stored but not rendered yet |
| OCR translation overlay | Diagnostics stage only; overlay wiring is not finished |
| AI topic organizer | Optional, bring-your-own endpoint; no API key is stored in the repo or config export |
| Collaboration / image processing | Experimental modules under `lib/foundation/collab` and `lib/foundation/image_processing` |
| Desktop history/bookmarks | Basic implementation; some restore paths are incomplete |

## Repository layout

```text
lib/
  main.dart, init.dart        App entry and startup
  foundation/                 Core state and engines
    appdata.dart              Settings, persistence, sync isolation
    tab_system.dart           Tabs, desktops, overview state
    gesture_buttons.dart      Floating gesture-button state
    dual_pane_layout.dart     Pane layout modes
    comic_source/             JS comic-source runtime
    topic/                    Topic engine (tags, authors, smart topics)
    follow_updates.dart       Follow update/catch-up store
    theme_system.dart         Theme engine
    ocr/                      OCR diagnostics (experimental)
    reading_timeline/         Reading records / statistics
  pages/                      Screens (reader, details, settings, topics…)
  components/                 Shared widgets (navigation, tab bar, overview…)
  network/                    HTTP layer
  utils/                      Helpers
android/ ios/ macos/ linux/ windows/   Platform runners
debian/                       Debian packaging metadata
doc/                          Comic-source and JS API documentation
test/                         Widget/unit tests
.github/workflows/            CI (analyze, Android, unsigned iOS IPA, all-platform)
```

Application identifiers are independent from upstream
(Android/iOS/macOS/Linux: `app.venerap`). The Dart package name remains
`venera` to avoid breaking internal imports.

## Building

Requirements: Flutter **3.41.4** (pinned in `pubspec.yaml`), plus the
platform toolchains for your target (Android SDK/NDK, Xcode for iOS/macOS,
GTK for Linux, Visual Studio for Windows). Rust is required by some
dependencies (`rust-toolchain.toml`).

```sh
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter run            # debug build on a connected device
```

### Android

Release builds are signed with your own keystore. Create
`android/key.properties` (git-ignored) pointing at your keystore:

```properties
storePassword=<your store password>
keyPassword=<your key password>
keyAlias=<your key alias>
storeFile=<path to your .jks>
```

```sh
flutter build apk --release
```

The ARM32 CI workflow can fall back to an ephemeral, fixed-password
keystore so CI produces an installable **test** APK when no signing
secrets are configured. Such builds are for testing only and must not be
published as formal releases.

### iOS (unsigned IPA)

CI builds an **unsigned** IPA (`Build Venera-P IPA (unsigned)` workflow):
the app is compiled with code signing disabled and packaged as
`Venera-P-unsigned.ipa`. It must be re-signed with your own certificate /
provisioning profile (or a sideloading tool) before installation.
Locally:

```sh
flutter build ios --release --no-codesign
```

### Other platforms

```sh
flutter build macos --release
flutter build linux --release
flutter build windows --release
```

Debian packaging metadata lives in `debian/`; Arch metadata is in
`pubspec.yaml` (`flutter_to_arch`). The all-platform CI workflow
(`Build Venera-P (all platforms)`) builds these targets when a `v*`
tag is pushed or when manually dispatched (optionally with a
`release_tag` input to publish a GitHub Release).

## Testing

```sh
flutter analyze --no-fatal-infos
flutter test                      # full suite
flutter test test/<file>_test.dart  # single suite
```

The analyze CI workflow runs static analysis only. The full test suite
is large; a small number of suites carry known baseline failures in
this preview snapshot (for example launcher configuration counts and
a few tab-source/OCR batch cases) that predate the snapshot and are
tracked for cleanup — a red full-suite run should be compared against
that baseline before attributing failures to a change. Passing tests
do not imply on-device acceptance for the experimental subsystems in
the table above.

See [ARCHITECTURE.md](ARCHITECTURE.md) for module and storage details,
and [CHANGELOG.md](CHANGELOG.md) for what changed relative to upstream.

## Acknowledgements

- [venera-app/venera](https://github.com/venera-app/venera) — upstream
  project this fork is based on (GPL-3.0).
- [EhTagTranslation](https://github.com/EhTagTranslation/Database) —
  Chinese tag translation data (`assets/tags.json`, `assets/tags_tw.json`),
  licensed under CC BY-NC-SA 3.0 China Mainland.
- [OpenCC](https://github.com/BYVoid/OpenCC) — Simplified/Traditional
  Chinese conversion data (`assets/opencc.txt`), licensed under
  Apache-2.0.

The third-party data files above are **not** covered by this project's
GPL-3.0 license; they keep their original licenses. See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for sources and terms.

## License

Project code is GPL-3.0. See [LICENSE](LICENSE). Third-party data
files are licensed separately; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
