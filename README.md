<p align="center"><img src="docs/icon.png" width="128" alt="AeroStrip icon"></p>

# AeroStrip

A strip of workspace cards for [AeroSpace](https://github.com/nikitabobko/AeroSpace), in the spirit of Stage Manager.

<!-- Demo: add docs/demo.gif, then replace this comment with ![AeroStrip demo](docs/demo.gif) -->

- One card for every non-empty workspace except the current one, most recent first.
- Click a card to switch to its workspace.
- Cards show app icons and, if you turn them on, Dock badges and live window previews.
- The strip hides in macOS full screen.

## Requirements

- macOS 14 or later. The app is built for Apple Silicon and Intel; Intel has not been tested.
- AeroSpace with the `aerospace` command installed by Homebrew. Tested with 0.22.2.

## Install

There is no packaged release yet. To build from source you need Xcode 16 or later:

```bash
git clone https://github.com/dex157/aerostrip.git
cd aerostrip
scripts/build-app.sh
cp -R dist/AeroStrip.app /Applications/
open -a AeroStrip
```

## Set up AeroSpace

Start AeroStrip together with AeroSpace and leave room for the strip in `aerospace.toml`:

```toml
after-startup-command = [
  'exec-and-forget open -a AeroStrip'
]

[gaps]
outer.right = 140
```

Use `open -a`, not the path to the binary: this way macOS asks for permissions on behalf of AeroStrip, not AeroSpace.
If `after-startup-command` or `[gaps]` is already in your config, add to it instead of repeating it.

AeroStrip has no Dock or menu bar icon. To quit it, run `osascript -e 'quit app "AeroStrip"'`.

## Configure

The first launch creates `~/.config/aerostrip/aerostrip.toml` with every option and its description. Changes apply as
soon as you save the file.

| Option | Default | Meaning |
|---|---|---|
| `strip.edge` | `"right"` | Screen edge: `"left"` or `"right"` |
| `strip.align` | `"center"` | Position of the column: `"center"`, `"top"` or `"bottom"` |
| `strip.margin-x`, `strip.margin-y` | `0`, `16` | Gaps between the strip and the screen edges |
| `strip.size` | `126` | Height of the largest card, 32 to 177 |
| `strip.spacing` | `16` | Gap between cards, 0 to 48 |
| `strip.perspective` | `1` | Card rotation: 0 is flat, 1 is the full turn |
| `strip.shrink` | `"down"` | Direction in which cards get smaller: `"down"`, `"up"` or `"off"` |
| `strip.cards` | `"icons"` | What the cards show: `"icons"`, `"snapshots"` or `"blanks"` |
| `physics.enabled` | `true` | Animations |
| `physics.speed`, `physics.damping` | `0.5`, `0.5` | Animation speed and bounce, 0 to 1 |
| `badges.enabled` | `false` | Dock badges on app icons |
| `snapshots.interval` | `3` | Seconds between preview updates; 0 updates a card only when it enters the strip |

## Permissions

AeroStrip works without any permission. Two features need one:

- **Screen Recording**, for window previews. macOS asks for it when you set `strip.cards = "snapshots"`.
  Restart AeroStrip after you allow it. macOS shows its recording indicator while previews update. Previews stay in memory
  and never leave your Mac.
- **Accessibility**, for Dock badges on app icons. AeroStrip asks for it when you set `badges.enabled = true`, and again
  at every launch until you give it in System Settings → Privacy & Security. The name of the section depends on the
  version of macOS:

  | macOS | Section |
  |---|---|
  | 14 to 26 | Accessibility |
  | 27.0 to 27.2 | Device Control and Data Access |
  | 27.3 or later | System & App Protection Override |

  Up to macOS 27.2, turn AeroStrip on in the list. If it is not there, click **+** and choose
  `/Applications/AeroStrip.app`.

  On macOS 27.3 or later, click **+**, choose AeroStrip and then **Override System Protections**. macOS warns that
  AeroStrip will control your entire Mac. AeroStrip uses this access only to read the badges in the Dock, but macOS has no
  narrower one that works: with **Choose Apps** you can choose the Dock, and macOS still refuses to show its badges.

### No badges on the icons

Check that `badges.enabled` is `true`. Without the permission there are no badges at all. A copy you build yourself has
no permanent signature, so a permission given to one build does not apply to the next, even if AeroStrip is still in the
list. After you install a new build, clear the old permission and add AeroStrip again as described above:

```bash
tccutil reset Accessibility io.github.dex157.aerostrip
```

Window previews can stop for the same reason. For them, reset `ScreenCapture` instead of `Accessibility`.

## Development

Run the tests with `swift test`. [AGENTS.md](AGENTS.md) describes the code layout and conventions, and
[docs/releasing.md](docs/releasing.md) describes releases.

## License

[MIT](LICENSE)
