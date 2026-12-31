# Venera-P Architecture

This document describes the code as it exists in the public preview
snapshot `v0.1.0-preview.1` (modifications through 2026-12-31), a fork of
[venera-app/venera](https://github.com/venera-app/venera) under GPL-3.0
(see [LICENSE](LICENSE)). It is a reading guide for reviewers, not a
specification: where behavior is experimental or incomplete, that is
stated explicitly.

## Overview

Venera-P is a Flutter application (Dart package name `venera`, kept from
upstream to avoid breaking imports; application identifiers are
`app.venerap`). Platforms: Android, iOS, macOS, Linux, Windows, plus
Debian packaging metadata. Comic sources are JavaScript configurations
executed by an embedded JS engine (`flutter_qjs`), following the
upstream format documented in `doc/comic_source.md` and `doc/js_api.md`.

State management is predominantly `ChangeNotifier` singletons under
`lib/foundation/`; screens live in `lib/pages/`, shared widgets in
`lib/components/`, HTTP in `lib/network/`, helpers in `lib/utils/`.

## Directory map

```
lib/
  main.dart, init.dart          Entry point, startup, data-path setup
  foundation/
    appdata.dart                Settings (appdata.json), sync isolation
    tab_system.dart             Tabs, panes, desktops, session restore
    tab_group.dart              Unified tab groups (custom / auto-source)
    tab_idle.dart               Idle-tab policy engine
    tab_router.dart             Opening pages into panes/tabs
    dual_pane_layout.dart       Pane layout modes and geometry rules
    gesture_buttons.dart        Floating gesture-button state/policy
    quick_nav.dart              Active pane/desktop tracking for quick nav
    comic_source/               JS comic-source runtime and models
    js_engine.dart, js_pool.dart  JS engine instances/pooling
    favorites.dart              Local favorites (local_favorite.db)
    history.dart                Reading history/progress (history.db)
    local.dart                  Local comics + reading stats (local.db)
    local_comic_details.dart    Local detail snapshots / online binding
    network_favorite_snapshot.dart  Cached network-favorite listings
    comic_meta_cache.dart       Passive comic metadata cache
    topic/                      Topic engine, repository, follow updates
    follow_updates.dart         Follow configuration surface
    reading_timeline/           Local comments/notes/reviews/attachments
    event_manager.dart          Reading events (events.db)
    reading_stats.dart          Aggregated reading statistics
    ocr/                        OCR + translation engines (experimental)
    theme_system.dart           Theme engine
    custom_icons.dart           Icon Studio state
    cache_manager.dart          Image/chapter cache metadata (cache.db)
    tag_mapping.dart            Tag alias/parent mapping (tag_mapping.db)
    storage/                    Storage scan/classify/export/delete services
    collab/                     Collaboration protocol (experimental)
    image_processing/           Image processing recipes (experimental)
    launcher/                   Home (Core Reading) configuration/engines
    desktop_*.dart, workspace_*.dart  Desktops, bookmarks, history
  pages/
    reader/                     Reader (scaffold, images, gestures, OCR UI)
    comic_details_page/         Comic detail, chapters, comments
    settings/                   Unified settings (framework + categories)
    topic_hub_page.dart         Topic hub / album / discover / follow UI
    tablet_dual_pane.dart       Dual-pane shell
    main_page.dart              Single/dual-pane host, navigation
    launcher_home_page.dart     Home with Core Reading carousel
    favorites/, history_page.dart, local_comics_page.dart, …
  components/                   Navigation bar, tab bar/overview, cards,
                                gesture layer, badges, theme widgets
  network/                      HTTP client, cookie jar (cookie.db)
  utils/                        Backup/export helpers, file paths, misc
assets/                         translation.json, init.js, tag data, OpenCC
doc/                            Comic-source / JS API / import documentation
test/                           Unit and widget tests
.github/workflows/              CI: analyze, Android (incl. ARM32 test
                                signing), unsigned iOS IPA, all-platform
```

## Major subsystems

### Reader (`lib/pages/reader/`)

`scaffold.dart` hosts the reader UI (toolbars, settings sheet, comment
side panel); `images.dart`/`comic_image.dart` render pages;
`gesture.dart` handles tap zones and page turns; `preload.dart`
prefetches pages; `badges.dart` renders configurable page/clock/battery
badges; `reading_time_tracker.dart` counts only foreground, visible
reading time. Reading modes/directions, page filtering, spread
splitting (`spread_split.dart`), and end-of-chapter behavior (including
triple next-page at the very end to exit) are implemented. Reader
settings are expanded in place inside the unified settings system;
low-frequency entries (OCR/translation/collaboration) live in a folded
advanced section rather than the top bar.

### Tabs, groups, desktops (`tab_system.dart`, `tab_group.dart`)

Each desktop has pane controllers (`TabPaneController`); tabs carry a
stable identity and optional `groupId`. Groups are unified entities:
custom groups and auto-source groups share one model, membership is via
`TabItem.groupId` (no persisted member list), and presentation
(section vs. card group) locks for pinned/custom groups. The tab
overview (`lib/components/tab_overview.dart`) supports normal/sections/
groups views, a group overlay, drag-to-merge/sort/ungroup, and idle-tab
hiding (`tab_idle.dart`: threshold policy, exemptions, strict mutual
exclusion between idle and non-idle views; home and the active tab are
always exempt). Multiple desktops, desktop history/bookmarks
(`workspace_history.dart`, `workspace_bookmark.dart`,
`desktop_workspace_records.dart`) exist; desktop restore paths are
basic and not fully device-verified. Grouping data is local-only and
never uploaded (see Sync isolation).

### Dual-pane layout (`dual_pane_layout.dart`, `tablet_dual_pane.dart`)

Modes: `original` (single pane), `horizontal` (left/right),
`vertical` (top/bottom), `auto` (left/right in landscape, top/bottom in
wide portrait). Fresh installs default to `horizontal` on wide screens
(width ≥ 600) and fall back to single pane on narrow screens; existing
explicit choices are preserved. Each pane has its own tab bar (position
configurable per pane), filter panels and menus stay inside their
owning pane, and opening a comic detail from a list can target the
opposite pane.

### Gesture buttons (`gesture_buttons.dart`, `components/gesture_buttons.dart`)

Floating page-turn pair, panel-switch trio, and read button can be
dragged out of the navigation dock, combined/split, styled, and docked
back (including dragging back into a bottom navigation bar, which
shows a single compact entry button and hides the panel trio while
preserving its saved position). Auto-hide policies cover reader
settings, tab overview, and single-pane mode; dragging always
overrides hiding. State persists in the local-only
`gestureButtonsPrefs` settings key.

### Topics and follow updates (`lib/foundation/topic/`)

`topic_engine.dart` builds tag/author/custom/smart topics from local
favorites, history, network-favorite snapshots, and the metadata
cache; author topics come only from structured tag namespaces.
`topic_repository.dart` aggregates works, progress, ratings/comments
(read-only from the timeline store), and discover/home shelves.
Tag translation is display-only. Follow updates
(`follow_update_store.dart`, `follow_update_scheduler.dart`) track
per-work snapshots in a dedicated database and raise separate
update vs. catch-up reminders with per-topic/source/global rule
inheritance. This subsystem is implemented and test-covered but has
not completed full on-device acceptance; treat it as experimental.

### OCR and translation (`lib/foundation/ocr/`, `lib/pages/reader/ocr.dart`)

OCR engines (including iOS Apple Vision via a platform channel),
translation providers, credential storage, sampling/cover-geometry
helpers, and compile-time-gated diagnostics
(`VENERA_OCR_DIAG`, off by default) exist. The translation overlay
wiring is **not finished** in this preview; do not rely on it as a
complete feature.

### Comic sources (`lib/foundation/comic_source/`)

JavaScript source configs are parsed and executed in a JS engine pool;
sources provide explore/category/search/detail/chapter/page and
optionally favorites/comments. The source index format follows
upstream. Source data files and cookies are stored locally (see
below); credentials for sources are user-provided at runtime.

### Home / Core Reading (`launcher_home_page.dart`, `foundation/launcher/`)

Configurable hero source (last read, favorites, random, topics),
cover carousel and multi-cover motion (`lib/components/ken_burns.dart`),
topics shelf, and follow reminders. Visual tuning is ongoing;
explicitly enabling motion overrides static (e-ink/reduce-motion)
policies, and the default remains static-friendly.

### Themes and icons (`theme_system.dart`, `custom_icons.dart`)

Declarative theme packs (JSON import/export), Venera Classic default
matching the pre-theme look, festival/scheduled layers, custom fonts
and wallpapers, and an Icon Studio with named slots and schemes.
Video backgrounds can be imported/stored but are **not rendered** yet;
some page-background slots are stored only.

### Settings (`lib/pages/settings/`)

One unified categorized settings system with search; multiple scene
entries (global settings, reader) share pages/components/keys/state.
Reader settings are fully expanded. Settings that have no effect in
the current mode are hidden without modifying stored values.

## Local storage

All data lives under the app data directory (`App.dataPath`).
Settings are JSON; structured data is SQLite via the `sqlite3`
package. There is no account system and no telemetry in this code;
network traffic is to comic sources, WebDAV (if configured), and
optional user-configured endpoints (e.g. AI organizer, translation).

### Settings file

- `appdata.json` — the full settings map (`Appdata` in
  `lib/foundation/appdata.dart`), written atomically (temp file +
  flush + rename). Defaults are merged on load; explicit user choices
  win. Some keys are local-only (see Sync isolation).

### SQLite databases

| File | Owner | Contents (real tables) |
|---|---|---|
| `history.db` | `history.dart` | `history(id, title, subtitle, cover, time, type, ep, page, readEpisode, max_page, chapter_group)` — reading progress/history |
| `local_favorite.db` | `favorites.dart` | One table per favorite folder plus `folder_order`, `folder_sync`; rows carry id/type/title/cover/tags (incl. `translated_tags`) |
| `local.db` | `local.dart` | `comics`, `custom_tags`, `known_tags`, `source_category_dimensions`, `source_category_cache`, `reading_stats`, `reading_sessions`, `tag_stats`, `tag_comic_seen`, `comic_backgrounds` — local comics and reading statistics |
| `events.db` | `event_manager.dart` | `events(id, time, type, comic_id, comic_type, chapter_id, page, session_id, metadata)` with time indexes |
| `reading_timeline.db` | `reading_timeline/reading_timeline_db.dart` | `reading_entries` (moment/pageNote/review), `reading_attachments`, `reading_replies`, `reading_tags`, `reading_entry_tags`, `attachment_cleanup_tasks` — local comments/notes/reviews |
| `comic_meta_cache.db` | `comic_meta_cache.dart` | `comic_meta`, `meta_tags` — passive metadata cache with tiers/LRU |
| `network_favorite_snapshot.db` | `network_favorite_snapshot.dart` | `nf_scope`, `nf_item` — cached network-favorite listings (show snapshot first, refresh in background, keep old on failure) |
| `follow_update_snapshot.db` | `topic/follow_update_store.dart` | `fu_work`, `fu_event`, `fu_hero_reminder`, `fu_catchup_reminder` — follow baselines and reminder state |
| `cache.db` | `cache_manager.dart` | `cache`, `chapter_cache_meta` — image/chapter cache metadata |
| `tag_mapping.db` | `tag_mapping.dart` | `tag_alias_groups`, `tag_alias_members` — tag parent/alias mapping |
| `cookie.db` | `network/cookie_jar.dart` | `cookies` — per-source HTTP cookies |
| (in `history.db`) | `image_favorites.dart` | `image_favorites` table sharing the history database connection |

Local comic files themselves are copied into app-managed directories
(pages as numbered files, cover separately); importing never guesses
an online source by title, and local/online identities stay separate
(`local_comic_details.dart` stores detail snapshots and optional
online binding under the local-only `localComicDetailsPrefs` key).

### Caches

Image and chapter caches are file-based with metadata in `cache.db`;
the metadata cache (`comic_meta_cache.db`) is a passive observer —
it never blocks reading and is excluded from sync/backup. Storage
management UI (`lib/foundation/storage/`, settings storage pages)
scans, classifies, exports, and deletes these stores; database files
are treated as protected categories there.

### Backup, import/export

Manual backup (`lib/utils/data.dart`) zips `appdata.json`,
`history.db`, `local_favorite.db`, `cookie.db`, and comic-source data
— note this includes cookies/credentials, so treat backup files as
sensitive. The backup/sync whitelist is deliberately narrow: it does
**not** include `local.db`, `events.db`, `reading_timeline.db`,
`tag_mapping.db`, the metadata/snapshot caches, desktop sessions, OCR
data, or local comic files, so those are device-local and are lost on
device change unless copied manually. Topic configuration
(`topicScopeConfigPrefs`, `customTopicsPrefs`, and related keys) lives
in settings and therefore travels with backup/sync, while topic data
itself is aggregated read-only from the local stores. Note the storage
scanner's known-database list currently omits the two snapshot
databases (`network_favorite_snapshot.db`,
`follow_update_snapshot.db`). Topic definitions support JSON import/export; theme packs
and icon schemes support clipboard JSON. Workspace snapshot export
exists in development form only and is not a finished import/takeover
feature in this preview.

### Sync and isolation

Optional WebDAV sync uploads a settings JSON plus favorites/history
data. `Appdata.syncIsolatedSettingsKeys` (in `appdata.dart`) lists
keys stripped in **both** directions, including credentials-bearing
keys (`webdav`, `proxy`, `authorizationRequired`,
`customImageProcessing`, `disableSyncFields`, `deviceId`) and all
local-only tab/group/gesture/topic-preference keys; nested `groupId`
and `lastActivatedAt` are also stripped/backfilled so grouping never
leaves the device. Users can exclude additional fields via
`disableSyncFields`. Older sync packages created before this
isolation may contain credentials — rotate them if you ever synced
with an old build.

## Known incomplete areas

- Video theme backgrounds are stored but not rendered; some launcher
  widgets are placeholders; a few home entries show a preview message.
- No update channel is wired in this preview (`checkUpdate` returns
  false in the About page).
- Spread-split `verticalAnchor`/`smart` strategies are placeholders;
  an offline mock translation engine exists for testing.
- OCR overlay wiring, collaboration, and image processing are
  experimental (see above).

## Testing

`test/` contains unit and widget tests (run `flutter test`). Some
suites encode known baseline failures from the preview snapshot; see
README's testing notes. Automated tests do not substitute for
on-device acceptance, which is incomplete for the experimental
subsystems listed above.
