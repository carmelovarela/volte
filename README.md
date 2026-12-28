# Volte

A minimal Cmd+Tab replacement for macOS that switches between individual windows, not apps, with live previews on Liquid Glass.

Named after *volte-face*: a quick turn.

## What it does

- Hold **Cmd** and press **Tab** to show every window on the current Space, across all screens, as a grid of previews
- **Tab** moves on, **Shift+Tab** goes back, the **arrow keys** move around the grid
- Let go of **Cmd** (or press **Return**) to switch; **Esc** cancels
- Hover a tile to select it, click it to switch
- Minimised windows come last, and switching to one brings it back
- Each tile is its own piece of Liquid Glass, like Control Centre; the selected one glows in your accent colour
- Lives in the menu bar as **V**: permission status, "Show switcher" and Quit. No Dock icon

While Volte runs it takes over Cmd+Tab. Quit it from the **V** menu to get the system switcher back.

## Requirements

- macOS 27 or later
- Xcode 27 or later, to build it
- An Apple ID signed in to Xcode (a free account is fine), so the app is signed and its permissions survive rebuilds

## Install

1. Clone and build a release copy:

   ```bash
   git clone https://github.com/carmelovarela/volte.git
   cd volte
   xcodebuild -project Volte.xcodeproj -scheme Volte -configuration Release -derivedDataPath build -allowProvisioningUpdates build
   ```

   If you're not me, use your own team: add `DEVELOPMENT_TEAM=<your team ID>` to the end of that line, or open `Volte.xcodeproj` in Xcode, select the Volte target, then Signing & Capabilities, and pick your team.

2. Copy it into Applications and open it:

   ```bash
   cp -R build/Build/Products/Release/Volte.app /Applications/
   open /Applications/Volte.app
   ```

3. Grant the two permissions when asked, or from the **V** menu:
   - **Accessibility**, to catch Cmd+Tab and to list and raise windows. On macOS 27.3 System Settings calls this *Device Control and Data Access* (the prompt may say *System & App Protection Override*).
   - **Screen Recording**, for the window previews. Without it Volte still works, with app icons instead of previews.

   The **V** menu shows "Cmd+Tab is on" once Accessibility is granted.

4. Start it at login: **System Settings → General → Login Items & Extensions**, click **+** under "Open at Login" and choose Volte.

## Privacy

To catch Cmd+Tab, Volte's keyboard tap sees every key press while it runs. It acts only on Cmd+Tab and the keys used while the switcher is open, and stores and sends nothing. Window previews are captured when you open the switcher, kept in memory only, and dropped when it closes. Volte makes no network connections.

## Update

```bash
cd volte
git pull
xcodebuild -project Volte.xcodeproj -scheme Volte -configuration Release -derivedDataPath build -allowProvisioningUpdates build
osascript -e 'quit app "Volte"'
rm -rf /Applications/Volte.app && cp -R build/Build/Products/Release/Volte.app /Applications/
open /Applications/Volte.app
```

## Uninstall

Quit Volte from the **V** menu, remove it from Login Items, then delete `/Applications/Volte.app`. To clear its permissions too:

```bash
tccutil reset All com.carmelovarela.volte
```

## Troubleshooting

- **Cmd+Tab shows the normal app switcher.** Volte isn't running, or Accessibility isn't granted. Check the **V** menu.
- **No previews, just icons.** Screen Recording isn't granted, or was granted after Volte started: quit and reopen it.
- **Permissions keep asking again after a rebuild.** The app was signed differently (for example "Sign to Run Locally"). Build with your team set, as in step 1, so every build has the same signature.
- **A window is missing.** Volte shows windows on the current Space only, plus minimised ones. Full-screen apps live on their own Space, and apps hidden with Cmd+H or with no open window don't appear yet.
- **The keyboard acts strangely.** Quit Volte from the **V** menu, or run `pkill -x Volte` in Terminal. Cmd+Tab goes back to the system switcher straight away.
- **Taking away Accessibility.** Quit Volte first. If you forget, Volte notices within two seconds and stops listening to the keyboard.

## For development

Open `Volte.xcodeproj` and run, or build Debug from the command line:

```bash
xcodebuild -project Volte.xcodeproj -scheme Volte -configuration Debug -derivedDataPath build -allowProvisioningUpdates build
```

Testing aids, passed as launch arguments:

- `--show-switcher` opens the switcher at launch
- `--snapshot <path>` saves a picture of the open switcher, with the desktop around it, two seconds later

```bash
open build/Build/Products/Debug/Volte.app --args --show-switcher --snapshot /tmp/volte.png
```

### Code map

| File | What it does |
|---|---|
| `main.swift`, `AppDelegate.swift` | Menu bar app, permission checks, menu |
| `HotkeyMonitor.swift` | Event tap that catches Cmd+Tab and the keys used while the switcher is open |
| `SwitcherController.swift` | Opens, steps, commits and closes the switcher; the floating panel |
| `SwitcherView.swift` | The grid of glass tiles |
| `WindowSource.swift` | Lists windows and captures previews |
| `WindowActivator.swift` | Raises and focuses the chosen window |
| `Permissions.swift` | Accessibility and Screen Recording checks |
