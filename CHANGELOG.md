# Changelog

## v0.1.0-preview.1 — 2026-12-31

First public preview snapshot of Venera-P, a fork of
[venera-app/venera](https://github.com/venera-app/venera) (GPL-3.0).
This entry summarizes the main modules changed relative to upstream;
it is not an exhaustive commit history.

### Reading and layout
- Dual-pane layout (left/right default on wide screens, top/bottom, auto;
  single-pane fallback on narrow screens) with per-pane tab bars.
- Tab system with overview, custom/source groups, multiple desktops,
  idle-tab hiding, and desktop history/bookmarks (basic).
- Floating gesture buttons (page/panel/read) with drag-out/dock,
  combining, and auto-hide in reader settings and overview.
- List modes: vertical, horizontal whole-viewport, vertical with
  horizontal-swipe page turns; manual scrolling never turns the data page.
- Reader badges unified with the original page/clock/battery indicators;
  comments open in a side panel; triple next-page at the end exits.

### Library and organization
- Local comic import (files/photos), page management, detail snapshots
  with optional online binding.
- Favorites/history/local search and per-source filters.
- Topic hub: tag/author/custom/smart topics, discover portal, tag
  mapping and display-only tag translation (experimental).
- Follow updates with separate update/catch-up reminder channels
  (experimental).
- Reading records, statistics, and timeline views.

### Personalization
- Unified categorized settings system with search and local-only
  settings isolation for sync/backup.
- Theme engine (Venera Classic default) and Icon Studio (experimental;
  video backgrounds stored, not yet rendered).
- Core Reading home cover carousel / multi-cover motion (experimental).

### Platform and project
- Independent application identifiers (`app.venerap`) and Venera-P
  display names across Android, iOS, macOS, Linux, Windows, and Debian
  packaging; Dart package name unchanged.
- CI workflows renamed for Venera-P on the `main` branch, including an
  unsigned iOS IPA build and a test-signed ARM32 Android build.
- OCR translation overlay is present only as compile-time-gated
  diagnostics; it is not a finished feature in this preview.
- Documentation: README rewritten for the preview and
  ARCHITECTURE.md added (module map and local-storage inventory).
