# Volte

A minimal Cmd+Tab replacement for macOS that switches between individual windows, with previews.

Named after *volte-face*: a quick turn.

## How it works (v1)

- Hold Option and press Tab to show the switcher; Tab again moves on, Shift+Tab goes back
- Arrow keys move around the grid, Return or releasing Option switches, Esc cancels
- Every window on the current Space, across all screens, as a grid of live previews on a Liquid Glass panel, with its title and app name
- Minimised windows are included at the end, and switching to one un-minimises it
- Hover a tile to select it, click it to switch
- Menu bar item "V": permission status and "Show switcher"

Option+Tab for now, so it doesn't fight the system's Cmd+Tab while it's being tested.

## Permissions

- **Accessibility**, to list and raise windows. On macOS 27.3 this is "System & App Protection Override" (shown as Device Control and Data Access in System Settings).
- **Screen Recording**, for window previews.

## Build

Open `Volte.xcodeproj` in Xcode 27 and run, or:

```
xcodebuild -project Volte.xcodeproj -scheme Volte -derivedDataPath build build
```

Requires macOS 27.
