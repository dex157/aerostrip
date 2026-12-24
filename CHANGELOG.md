# Changelog

## 0.2.0 (2026-12-24)

### Added

- Move windows with the mouse. See [Moving windows](README.md#moving-windows).
  - Drag a window onto a card to move it to that workspace.
  - Drag a window out of its card to bring it to the current workspace, or to another card. If other windows cover it, drag
    the icon of its app.
  - Let a window go above or below the cards to send it to the workspace that your `on-window-detected` rules in AeroSpace
    give to its app, or to a new workspace.
  - An outline shows where the window will go.
- Real previews of the windows whose workspace a window came to or left: with the Accessibility permission, AeroStrip gives
  them their new sizes before you go there. It does not ask for the permission for this.

### Changed

- The cards show how the windows of a hidden workspace will share the space after one of them came or left.

## 0.1.0 (2026-12-24)

The first release.

- A strip of cards on the left or right edge of the screen: one for every non-empty AeroSpace workspace except the current
  one, most recent first. Click a card to switch to its workspace.
- Three kinds of cards: app icons, live window previews and blank windows.
- Spring animations with adjustable speed and bounce. They follow the Reduce Motion setting of macOS.
- Dock badges on the app icons, off by default.
- Settings for the size, spacing, alignment, perspective and shrinking of the cards in `~/.config/aerostrip/aerostrip.toml`.
  They apply as soon as you save the file.
- The strip hides in macOS full screen, and window positions survive a restart.
- A universal app for macOS 14 or later, installed with Homebrew.
