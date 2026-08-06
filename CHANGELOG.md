# Changelog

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
