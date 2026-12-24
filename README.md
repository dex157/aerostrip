<p align="center"><img src="docs/icon.png" width="128" alt="AeroStrip icon"></p>

# AeroStrip

A strip of workspace cards for [AeroSpace](https://github.com/nikitabobko/AeroSpace), in the spirit of Stage Manager.

<p align="center"><img src="docs/demo/demo.gif" width="800" alt="Clicks on the cards switch workspaces, and the card of the workspace just left drops into the strip"></p>

AeroSpace hides the workspaces you are not in. AeroStrip keeps them in sight at the edge of the screen:

- One card for every non-empty workspace except the current one, most recent first. The letter on a card is the name of
  its workspace, and its windows are arranged as they are on the screen.
- Click a card to switch to its workspace.
- Cards show app icons, live window previews or blank windows.
- Dock badges on the icons, if you turn them on, show where something new has arrived.
- The strip hides in macOS full screen.

### Cards

`strip.cards` sets what the cards show. The badges are the same on all of them.

<p align="center"><img src="docs/demo/cards.png" width="700" alt="The same four workspaces as icon cards, snapshot cards and blank cards, with badges on Mail, Messages and Reminders"></p>

- `"icons"`: every window has the color of its app, with the icon in the middle.
- `"snapshots"`: live previews of the windows, with the icons of up to four apps in the corner. Needs a
  [permission](#permissions).
- `"blanks"`: gray windows instead of the previews, with the same icons in the corner. Needs no permission.

### Animations

When you switch, the card of the workspace you left drops into the strip, and the other cards make room for it. The
motion is a spring: `physics.speed` makes it faster, and `physics.damping` changes how much it bounces. If you switch again
before the cards settle, they go on from where they are. With `physics.enabled = false` the cards change places at once.

<p align="center"><img src="docs/demo/damping.gif" width="700" alt="A card drops into three strips with damping 0, 0.5 and 1: the lower the damping, the more the cards bounce"></p>

AeroStrip follows the Reduce Motion setting of macOS.

## Requirements

- macOS 14 or later. The app is built for Apple Silicon and Intel; Intel has not been tested.
- AeroSpace with the `aerospace` command installed by Homebrew. Tested with 0.22.2.

## Install

With [Homebrew](https://brew.sh):

```bash
brew tap dex157/tap
brew trust --cask dex157/tap/aerostrip
brew install --cask aerostrip
open -a AeroStrip
```

Homebrew asks you to trust a cask that is not from its own collection. An older version without `brew trust` does not need
that line.

You can also download the zip from the [Releases](https://github.com/dex157/aerostrip/releases) page and move the app to
`/Applications`. The app is not notarized by Apple, so macOS does not open it until you remove the quarantine mark. The cask
does this for you:

```bash
xattr -d com.apple.quarantine /Applications/AeroStrip.app
```

To build from source you need Xcode 16 or later:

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

### Edge

`strip.edge` puts the strip on the left or on the right. Leave room for it on the same side in `aerospace.toml`, with
`outer.left` or `outer.right`.

<p align="center"><img src="docs/demo/edge.png" width="800" alt="The strip on the left edge and on the right edge of the screen"></p>

### Alignment

`strip.align` sets where the column of cards sits. With `"center"` and `"bottom"` a new card drops in from above. With
`"top"` the column is pinned to the top of the screen, and a new card rises into it from below.

<p align="center"><img src="docs/demo/align.gif" width="700" alt="Three strips aligned to the center, the top and the bottom while workspaces change"></p>

### Perspective

`strip.perspective` turns the cards toward the center of the screen. The full turn, `1`, takes the least room. At `0` the
cards face you and are about twice as wide, so leave a larger gap for them in `aerospace.toml`.

<p align="center"><img src="docs/demo/perspective.png" width="700" alt="Snapshot cards with perspective 0, 0.5 and 1"></p>

### Shrink

`strip.shrink` makes the cards smaller toward the bottom of the screen or toward the top. With `"off"` they are all the same
size, and fewer of them fit.

<p align="center"><img src="docs/demo/shrink.png" width="700" alt="Cards that get smaller toward the bottom, toward the top, and cards of one size"></p>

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
list. To keep the permissions from now on, create a certificate once, and `scripts/build-app.sh` will sign with it:

```bash
scripts/make-certificate.sh signing/certificate.p12
```

After you install a build with another signature, clear the old permission and add AeroStrip again as described above:

```bash
tccutil reset Accessibility io.github.dex157.aerostrip
```

Window previews can stop for the same reason. For them, reset `ScreenCapture` instead of `Accessibility`.

## Development

Run the tests with `swift test`. [AGENTS.md](AGENTS.md) describes the code layout and conventions, and
[docs/releasing.md](docs/releasing.md) describes releases.

## License

[MIT](LICENSE)
