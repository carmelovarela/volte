# Building Volte

For people who want to build Volte themselves or work on it. To just use it, see the [README](README.md).

## Requirements

- macOS 27 or later and Xcode 27 or later
- An Apple ID signed in to Xcode (a free account is fine), so every build has the same signature and macOS keeps its permissions between builds

## Build and run

```bash
git clone https://github.com/carmelovarela/volte.git
cd volte
xcodebuild -project Volte.xcodeproj -scheme Volte -configuration Release -derivedDataPath build -allowProvisioningUpdates build
open build/Build/Products/Release/Volte.app
```

Use the Release build day to day: it's faster, and it leaves out the testing aids below. For working on Volte, build with `-configuration Debug` instead and open `build/Build/Products/Debug/Volte.app`.

Using your own Apple ID: add `DEVELOPMENT_TEAM=<your team ID>` to the build line, or pick your team in Xcode under the Volte target's Signing & Capabilities.

## Make a download

```bash
scripts/release.sh
```

This builds a Release copy and zips it as `dist/Volte.zip`, ready to attach to a GitHub release as `Volte.zip` (the README links to the latest release's `Volte.zip`).

## Testing aids

Debug builds only. Launch arguments:

- `--show-switcher` opens the switcher at launch
- `--snapshot <path>` saves a picture of the open switcher, with the desktop around it, two seconds later
- `--list-windows` prints how long listing windows takes (once cold, then three times warm) and each window the switcher would show and where it is (here, other Space, minimised, hidden), with whether each one gets a preview, then quits. With `VOLTE_LIST_AGAIN=<seconds>` it waits and lists once more in the same process, to test after moving to another Space
- `--switch-to <app>` switches to that app's first window on this Space the same way Cmd+Tab does, then prints which app owns the front window every 50 ms for a second, then quits
- `--print-menu` prints the menu bar menu as it would look now, then quits
- `--switch-other-space` switches to the first window on another Space, the same way Cmd+Tab does, and prints the Spaces before and after

Run `--list-windows`, `--switch-to`, `--print-menu` and `--switch-other-space` on the binary inside the app, `build/Build/Products/Debug/Volte.app/Contents/MacOS/Volte`. They work while another copy of Volte is running.

Volte's log (`log stream --predicate 'subsystem == "com.carmelovarela.volte"'`) times every listing step by step, and notes when macOS switches the keyboard hook off.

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
