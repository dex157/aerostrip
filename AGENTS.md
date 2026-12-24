# AeroStrip

A macOS app that draws a strip of workspace cards on top of the AeroSpace window manager. AeroSpace manages the
windows; AeroStrip reads its state, draws the strip and asks it to switch workspace on a click or to move a window that was
carried to or from a card. The one thing it does to windows itself is `WindowResize`, for real previews.

## Commands

```bash
swift build                     # debug build
swift test                      # all tests
swift test --filter ConfigTests # one suite
swift format lint -r Sources Tests Package.swift scripts
scripts/build-app.sh            # universal dist/AeroStrip.app, signed with the certificate of scripts/make-certificate.sh or ad hoc
swift scripts/make-icon.swift   # render packaging/icon.svg to AppIcon.icns and docs/icon.png
scripts/make-demo.sh            # render the pictures of README.md to docs/demo
```

Run `swift test` before you call a change done. No third-party dependencies: keep it that way unless asked.

## Layout

- `Sources/StripCore`: geometry, motion and the strip's layout. Pure logic: it imports only Foundation, CoreGraphics
  and simd. Never import AppKit here. Swift 6 language mode.
  - `Model`: what the strip shows. `StripPresentation.update(to:)` turns workspaces into the next layout and its motion.
    `WindowCarry` tells a carried window from a resized one or a selection of text.
  - `Geometry`: card sizes, perspective and the panel's place on the screen.
  - `Decorations`: where the icons, badges and stage letters go on a card, at rest and while it moves.
  - `Motion`: `StripMotion` turns an update, the previous motion, what is displayed and the sizes of the images into a
    `StripTrack` for each property that moves. The order of the steps and everything needed to continue an interrupted
    motion stay inside it. Of the parts, only the plan of the shift is visible outside, to the tests.
  - `Snapshots`: window images.
- `Sources/AeroStrip`: the app. Swift 5 language mode.
  - `App`: `StripState` holds what is known about the workspaces and whether it is being read again. It changes only
    through pure transitions; every reason to refresh is one, and returns effects. `AeroStripController` observes the
    system, feeds the state and carries out the effects. `LaunchCheck` shows the alerts when AeroSpace is missing or
    does not answer.
  - `AeroSpace`: the `aerospace` CLI client, its event subscription, and window positions in hidden workspaces with
    their cache on disk, so they survive a restart.
  - `Config`: the settings, the table of their options, the TOML parser, the file and its watcher.
  - `Desktop`: screens, the window list, full-screen detection, Dock badges and the windows carried with the mouse.
  - `Capture`: ScreenCaptureKit snapshots and their cache.
  - `Drawing`: `StripView` owns the panel. `DrawnStrip.redraw` decides whether what is asked for is drawn now, waits for the
    cards to come to rest or is there already. One `StripDrawing` pass turns the previous `DrawnStrip` into the next one:
    it loads the images, builds the layers and plays the tracks of `StripMotion`. `CardContent` is what a card shows, made by
    `.thumbnails` or `.icons`. What differs between the kinds of card belongs there; otherwise only `drawWindows` tells
    them apart, because their windows are different layers.
- `Tests`: Swift Testing (`@Test`, `#expect`), one target per module.
- `packaging`, `scripts`, `.github/workflows`: app bundle, cask template, CI and releases. See `docs/releasing.md`.

## Rules that are easy to break

- Coordinates: names ending in `AX` are Y down (Accessibility, CGWindowList); names ending in `AppKit` are Y up.
  Convert with `ScreenCoordinateSpace`.
- Never call the `aerospace` CLI or read the window list on the main thread in response to an event. Return
  `StripState.refresh()` from the transition: it coalesces requests, and the controller reads in the background.
- Every capture lights the macOS recording indicator. Capture only for snapshot cards and while the strip is
  visible, and never in a macOS full-screen Space.
- "Full screen" means the native macOS one (`macos_native_fullscreen`). `aerospace fullscreen` is an ordinary layout.
- The app must work without any permission. Screen Recording is requested only for snapshot cards;
  Accessibility only when badges are enabled. It is used to read them from the Dock and, if it is there, to resize the
  parked windows of a workspace that a window came to or left. The README and the alert promise nothing more. A new ad-hoc
  build loses both: check the permission before you look for a bug in the badges. See "Permissions" in `README.md`.
- Badges need control of the whole Mac since macOS 27.3. Access to the Dock alone has no effect, and `lsappinfo`, which
  needs no permission, does not know the badges of some apps, such as Messages.
- Use public macOS APIs only.
- The bundle identifier `io.github.dex157.aerostrip` must not change: granted permissions are tied to it.

## Changing the config

A new option needs a property with its default in `AeroStripConfig`, an entry in `ConfigOption.all`, and a row in
`README.md`. If it changes how the strip looks, render the pictures again. The parser, the warnings and the default file follow from the entry; a test checks the row.

## Code style

Read `CODESTYLE.md` before you write or review Swift here. In short: a functional core with a thin shell, no global or
shared mutable state, and no protocols or mocks.

## Trying a change

`StripAnimationTests` renders the moving cards offscreen and checks where they are; it needs Metal. Nothing checks how the
strip looks. To look at a change, run `AEROSTRIP_DEBUG=1 swift run AeroStrip`; logs go to stderr.
The user probably has their own copy running: ask before you stop it, and do not edit their
`~/.config/aerostrip/aerostrip.toml`. Point `XDG_CONFIG_HOME` at a temporary directory to test other settings.

## Git and releases

Commit messages are a short imperative sentence. Do not push, create tags, publish releases or change the tap unless
the user asks for exactly that: a `v*` tag publishes a release.
