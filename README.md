# Volte

A minimal Cmd+Tab replacement for macOS that switches between individual windows, with previews.

Named after *volte-face*: a quick turn.

## Scope for v1

- Hold Cmd and press Tab to show the switcher
- Every open window listed with a preview
- Tab cycles through them; releasing Cmd switches to the selected window

## Status

App shell only: a menu bar app (no Dock icon) that checks and requests the two permissions it needs.

## Permissions

- **Accessibility**, to list and raise windows. On macOS 27.3 this is "System & App Protection Override" (shown as Device Control and Data Access in System Settings).
- **Screen Recording**, for window previews.

## Build

Open `Volte.xcodeproj` in Xcode 27 and run, or:

```
xcodebuild -project Volte.xcodeproj -scheme Volte -derivedDataPath build build
```

Requires macOS 27.
