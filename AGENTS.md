# AeroStrip

A macOS app that draws a strip of workspace cards on top of the AeroSpace window manager. AeroSpace manages the
windows; AeroStrip only reads its state, draws the strip and asks it to switch workspace on a click.

## Commands

```bash
swift build                     # debug build
swift test                      # all tests
swift test --filter CardTests   # one suite
swift format lint -r Sources Tests Package.swift scripts
scripts/build-app.sh            # universal dist/AeroStrip.app with an ad-hoc signature
swift scripts/make-icon.swift   # render packaging/icon.svg to AppIcon.icns and docs/icon.png
```

Run `swift test` before you call a change done. No third-party dependencies: keep it that way unless asked.

## Layout

- `Sources/StripCore`: geometry, motion and the render model. Pure logic: it imports only Foundation, CoreGraphics
  and simd. Never import AppKit here. Swift 6 language mode.
- `Sources/AeroStrip`: the app. Swift 5 language mode.
  - `main.swift`: `AeroStripController`, which connects events, state, capture and drawing.
  - `LaunchCheck.swift`: the alerts shown when AeroSpace is missing or does not answer.
  - `AeroSpace.swift`: the `aerospace` CLI client and its event subscription.
  - `Config.swift`: the TOML config, its defaults and the file watcher.
  - `StripEnvironment.swift`: screens, the window list, full-screen detection and window positions in hidden workspaces.
  - `WorkspaceLayoutCache.swift`: those positions on disk, so they survive a restart.
  - `StripVisualAdapter.swift`, `StripRendering.swift`: the panel and its Core Animation layers.
  - `WindowCapture.swift`: ScreenCaptureKit snapshots and their cache.
- `Tests`: Swift Testing (`@Test`, `#expect`), one target per module.
- `packaging`, `scripts`, `.github/workflows`: app bundle, cask template, CI and releases. See `docs/releasing.md`.

## Rules that are easy to break

- Coordinates: names ending in `AX` are Y down (Accessibility, CGWindowList); names ending in `AppKit` are Y up.
  Convert with `ScreenCoordinateSpace`.
- Never call the `aerospace` CLI or read the window list on the main thread in response to an event. `refresh()` does
  it in the background and coalesces calls.
- Every capture lights the macOS recording indicator. Capture only when snapshots are enabled and the strip is
  visible, and never in a macOS full-screen Space.
- "Full screen" means the native macOS one (`macos_native_fullscreen`). `aerospace fullscreen` is an ordinary layout.
- The app must work without any permission. Screen Recording is requested only when snapshots are enabled;
  Accessibility is used only for Dock badges.
- Use public macOS APIs only.
- The bundle identifier `io.github.dex157.aerostrip` must not change: granted permissions are tied to it.

## Changing the config

A new option needs all of these: a property with its default, the commented key in `defaultText`, a `parse` case with
a warning for bad values, handling in `reloadConfig` if it changes the panel, a test, and a row in `README.md`.

## Code style

- `.swift-format` sets the formatting: 4 spaces, lines up to 140 characters. Format only the lines you change; do not
  mix a repository-wide reformat with other work.
- Comments and docs are in plain English. Comment on why, or on a constraint the code cannot show. Do not narrate the
  code or its history.
- Prefer small value types and free functions that a test can call without a screen.
- Use `package` access for StripCore symbols that only the app or tests need.
- Remove dead code together with the feature that used it.

## Trying a change

Unit tests do not cover drawing. To look at a change, run `AEROSTRIP_DEBUG=1 swift run AeroStrip`; logs go to stderr.
The user probably has their own copy running: ask before you stop it, and do not edit their
`~/.config/aerostrip/aerostrip.toml`. Point `XDG_CONFIG_HOME` at a temporary directory to test other settings.

## Git and releases

Commit messages are a short imperative sentence. Do not push, create tags, publish releases or change the tap unless
the user asks for exactly that: a `v*` tag publishes a release.
