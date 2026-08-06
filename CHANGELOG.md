# Changelog

## 0.1.9 — 2026-08-06

- Rewrite the CUPS bridge in memory-safe Swift. The compiled C target is gone;
  libcups is now consumed through a header-only system-library import, and all
  bridge logic (discovery, capabilities, media geometry, submission, job state,
  queue administration) lives in Swift with scoped pointer ownership.
- Add a live capability/media smoke test that exercises the new bridge against
  the machine's configured destination.

## 0.1.8 — 2026-08-05

- Keep the background print agent out of the Dock: the bundle now declares
  `LSUIElement`, and the configuration GUI claims Dock and menu-bar presence
  only while it is running.

## 0.1.7 — 2026-07-24

- Keep packaging scratch bundles hidden so macOS indexes only the installed app.
- Prohibit simultaneous GUI instances and exit the GUI when its last window closes.
- Serialize configuration writes and flush the latest edit during app termination.

## 0.1.6 — 2026-07-24

- Mirror the selected destination printer’s media and imageable-area geometry so
  Preview no longer adds slowprint-specific margins.
