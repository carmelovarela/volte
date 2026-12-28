# Building Volte

For people who want to build Volte themselves or work on it. To just use it, see the [README](README.md).

## Requirements

- macOS 27 or later and Xcode 27 or later
- An Apple ID signed in to Xcode (a free account is fine), so every build has the same signature and macOS keeps its permissions between builds

## Build and run

```bash
git clone https://github.com/carmelovarela/volte.git
cd volte
xcodebuild -project Volte.xcodeproj -scheme Volte -configuration Debug -derivedDataPath build -allowProvisioningUpdates build
open build/Build/Products/Debug/Volte.app
```

Using your own Apple ID: add `DEVELOPMENT_TEAM=<your team ID>` to the build line, or pick your team in Xcode under the Volte target's Signing & Capabilities.

## Make a download

```bash
scripts/release.sh
```

This builds a Release copy and zips it as `dist/Volte.zip`, ready to attach to a GitHub release as `Volte.zip` (the README links to the latest release's `Volte.zip`).

## Testing aids

Launch arguments:

- `--show-switcher` opens the switcher at launch
- `--snapshot <path>` saves a picture of the open switcher, with the desktop around it, two seconds later
- `--list-windows` prints each window the switcher would show and where it is (here, other Space, minimised, hidden), with whether each one gets a preview, then quits
- `--print-menu` prints the menu bar menu as it would look now, then quits
- `--switch-other-space` switches to the first window on another Space, the same way Cmd+Tab does, and prints the Spaces before and after

Run these two on the binary inside the app, `build/Build/Products/Debug/Volte.app/Contents/MacOS/Volte`. They work while another copy of Volte is running

```bash
open build/Build/Products/Debug/Volte.app --args --show-switcher --snapshot /tmp/volte.png
```

## Troubleshooting

- **Permissions keep asking again after a rebuild.** The build was signed differently. Keep the same team for every build.
- **The keyboard acts strangely.** Run `pkill -x Volte`; Cmd+Tab goes back to the system switcher straight away.
- **Clear Volte's permissions:** `tccutil reset All com.carmelovarela.volte`

## Code map

| File | What it does |
|---|---|
| `main.swift`, `AppDelegate.swift` | Menu bar app, permission checks, menu |
| `HotkeyMonitor.swift` | Event tap that catches Cmd+Tab and the keys used while the switcher is open |
| `SwitcherController.swift` | Opens, steps, commits and closes the switcher; the floating panel |
| `SwitcherView.swift` | The grid of glass tiles |
| `WindowSource.swift` | Lists windows and captures previews; the two menu switches |
| `WindowActivator.swift` | Raises and focuses the chosen window |
| `Spaces.swift` | Private window-server calls, looked up at run time: which Space a window is on, previews of windows there, and making a window key |
| `Permissions.swift` | Accessibility and Screen Recording checks |
