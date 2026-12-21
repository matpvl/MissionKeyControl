# MissionKeyControl

Keyboard window selection for macOS Mission Control. Open Mission Control the
normal way (F3, Control-Up, swipe up), then:

| Key | Action |
|---|---|
| ← → ↑ ↓ | Move selection to the nearest window in that direction |
| J L I K | Same as ← → ↑ ↓ (I up, J left, K down, L right) |
| Return / Enter | Open the selected window |
| Space | Quick Look the selected window (native macOS) |
| Esc | Close Mission Control (native macOS) |

The first arrow or IJKL press selects the window closest to your cursor. Arrow keys with
modifiers (Control-← → for switching Spaces, etc.) pass through untouched, and
outside Mission Control MissionKeyControl does nothing.

## Build & install

Requires Xcode or the Command Line Tools (`xcode-select --install`).

```bash
chmod +x build.sh
./build.sh
cp -R build/MissionKeyControl.app /Applications/
open /Applications/MissionKeyControl.app
```

On first launch macOS asks for **Accessibility** permission
(System Settings → Privacy & Security → Accessibility → enable MissionKeyControl).
The menu bar icon shows a ⚠︎ until the permission is granted; it starts working
within ~2 seconds after you enable it, no restart needed.

Use **Open at Login** in the menu bar to start it automatically (macOS 13+).

## First check: Diagnose

Mission Control's accessibility layout isn't documented by Apple, so verify it on
your macOS version once:

1. Click the menu bar icon → **Diagnose**.
2. Press F3 within 4 seconds and leave Mission Control open.
3. A beep, then `~/Desktop/MissionKeyControl-diagnostics.txt` is revealed in Finder.

Good result: `Mission Control detected: true` and `Window thumbnails found: N`
matching your open windows.

If detection is `false`, look in the Dock tree section for the group that appears
only while Mission Control is open and put its `id=` into
`Config.missionControlIdentifier` in `Sources/main.swift`. If thumbnails are
missing or extra ones show up (e.g. Spaces bar items), adjust
`spacesIdentifierPrefix` / `minThumbnailSize`. Rebuild afterwards.

## Troubleshooting

- **Keys stopped working after a rebuild.** The ad-hoc signature changes on every
  build, so macOS treats it as a new app. Run
  `tccutil reset Accessibility dev.missionkeycontrol.MissionKeyControl`, relaunch, and grant
  the permission again.
- **Selection moves but Return doesn't open the window.** Make sure the cursor
  actually lands on the thumbnail (Diagnose shows frames). Multi-display setups
  with mixed scaling are the most likely place for coordinate issues.

## How it works

Mission Control is drawn by the Dock process, which exposes window thumbnails via
the Accessibility API (the same data VoiceOver uses). MissionKeyControl:

1. Installs a keyboard event tap for the arrow keys, IJKL and Return.
2. On each key press, checks whether the Dock has its Mission Control group
   (`AXIdentifier == "mc"`). If not, the key passes through normally.
3. Reads the thumbnails' positions, picks the nearest one in the pressed direction,
   and moves the cursor onto it, so Mission Control draws its own highlight.
4. On Return, clicks the highlighted thumbnail.

No SIP changes, no code injection into the Dock.

## Uninstall

Quit from the menu bar, delete `/Applications/MissionKeyControl.app`, and remove it from
the Accessibility list.

## License

[MIT](LICENSE)
