# Volte

A minimal Cmd+Tab replacement for macOS that switches between individual windows, with previews.

Named after *volte-face*: a quick turn.

## How it works (v1)

- Hold Cmd and press Tab to show the switcher; Tab again moves on, Shift+Tab goes back
- Arrow keys move around the grid, Return or releasing Cmd switches, Esc cancels
- Every window on the current Space, across all screens, as a grid of live previews on a Liquid Glass panel, with its title and app name
- Minimised windows are included at the end, and switching to one un-minimises it
- Hover a tile to select it, click it to switch
- Menu bar item "V": permission status and "Show switcher"

Volte takes over Cmd+Tab while it runs; quit it from the menu bar to get the system switcher back.

## Permissions

- **Accessibility**, to list and raise windows. On macOS 27.3 this is "System & App Protection Override" (shown as Device Control and Data Access in System Settings).
- **Screen Recording**, for window previews.

## Testing aids

- `--show-switcher` opens the switcher at launch
- `--snapshot <path>` saves a picture of the open panel two seconds later

## Build

Open `Volte.xcodeproj` in Xcode 27 and run, or:

```
xcodebuild -project Volte.xcodeproj -scheme Volte -derivedDataPath build build
```

Requires macOS 27.
