# Volte

**Switch windows, not apps.** Volte replaces Cmd+Tab on your Mac with a grid of every open window, each with a live preview, on Liquid Glass.

Named after *volte-face*: a quick turn.

## What it does

- Hold **Cmd** and press **Tab** to see every window, across all your screens and Spaces, with a preview of each. Windows on the Space you're on come first
- Keep tapping **Tab** to move on, **Shift+Tab** to go back, or use the **arrow keys**
- Let go of **Cmd** to switch to the window you picked, jumping to its Space if it's on another one. **Esc** cancels
- Or just hover over a window and click it
- It's quick: the grid is ready in about 20 ms, and even rapid taps of Cmd+Tab land on the right window every time
- Switches in the menu add minimised windows and apps hidden with Cmd+H, at the end (both off to start with), and show or hide the app name under each title (on to start with)
- Each window sits on its own piece of Liquid Glass, clear enough to see the desktop through it, bent at its lit edges. A Size slider in the menu makes the tiles bigger, and Frost and Darkness sliders in the menu take it towards Control Centre's frosted look or darken it. The one you've picked glows in your accent colour, or a colour you pick in the menu, white included
- Volte lives quietly in the menu bar as four small tiles, like its app icon. No Dock icon, and just three switches, three sliders and a colour row

While Volte is running it takes over Cmd+Tab. Quit it from the Volte menu and the normal Mac switcher is back.

## Requirements

- A Mac running macOS 27 or later

## Install

1. [Download Volte](https://github.com/carmelovarela/volte/releases/latest/download/Volte.zip) and open the zip.
2. Drag **Volte** into your **Applications** folder, then open it.
3. The first time, macOS says it can't check Volte for malicious software, because it isn't from the App Store or a registered developer. Click **Done**, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Volte. You only need to do this once.
4. Volte asks for two permissions. Grant both in System Settings, or from the Volte menu:
   - **Accessibility**, so it can catch Cmd+Tab and bring the window you pick to the front. On macOS 27.3 this appears as *Device Control and Data Access*.
   - **Screen Recording**, for the window previews. Without it Volte still works, with app icons instead of previews.
5. To have Volte start with your Mac, go to **System Settings → General → Login Items & Extensions**, click **+** under "Open at Login" and choose Volte.

While a permission is missing, the Volte menu shows it under "Needs your OK". Once both are granted, that section goes away.

**To remove Volte,** quit it from the Volte menu, take it out of Login Items and move it from Applications to the Bin.

## Privacy

To catch Cmd+Tab, Volte watches the keyboard while it runs. It only acts on Cmd+Tab and the keys you use while the switcher is open, and it never stores or sends anything you type.

Window previews are taken when you open the switcher and kept in memory only, so they show at once next time. They're never saved to disk, and a window's preview is dropped once the window closes.

Volte makes no network connections at all.

## What's not in Volte

Volte is deliberately small. It doesn't have:

- Apps with no open window
- Quitting or closing windows from the switcher
- A choice of shortcut. It's always Cmd+Tab
- Settings beyond the three switches, three sliders and colour row in the menu

## Licence

Volte is free to use, copy and change under the [MIT licence](LICENSE). Copyright © 2026 Carmelo Varela.
