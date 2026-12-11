# U always wanted to have a big dock? BIG DOCK :

A macOS Dock replacement that uses the full width of your screen, so icons get as big as they can.
<img width="3456" height="2234" alt="image" src="https://github.com/user-attachments/assets/67a0e9ef-b1b7-458b-8a06-b68f45341880" />

The system Dock caps icons at 128 px, keeps side margins and shrinks to fit. WideDock solves for the largest icon size that spans the whole screen, and grows or shrinks every icon as apps open and close.

## Features

- Full-width bar with a configurable max icon size, spacing, side margin and bottom gap
- Imports your pinned apps and folders from the macOS Dock; Finder first, running apps after pinned ones, then folders and Trash
- Running-app dots, launch bounce, app names on hover, hover zoom
- Badges (unread counts), read from the hidden system Dock via Accessibility
- Click to open or switch, ⌘-click to reveal in Finder
- Right-click menu: Hide, Quit, Force Quit, Keep in Dock / Remove from Dock, Show in Finder, Empty Trash
- Drag to reorder, drag onto Trash to unpin, drop apps from Finder to pin, drop files onto an app to open them with it or onto Trash to delete
- Autohide on the screen the mouse hits the bottom of
- Liquid Glass background on macOS 26, blur on older versions
- Menu-bar icon with settings, re-import, and open at login

## Build

Requires Xcode (or the command line tools) on macOS 14+.

```bash
./build.sh          # builds and installs to ~/Applications/WideDock.app
./build.sh --run    # same, then launches it
```

On first launch, grant Accessibility in System Settings → Privacy & Security to get badges. Ad-hoc signed builds may need this again after a rebuild.

## How it hides the system Dock

While running, WideDock sets the system Dock to autohide with a 1000 s delay (so it never appears) and turns on `minimize-to-application` so minimized windows return to their app icon. The Dock keeps running, because it still handles Mission Control and supplies the badges. Quitting WideDock restores your original settings. If it ever crashes, restore them by hand:

```bash
defaults delete com.apple.dock autohide-delay; killall Dock
```

macOS doesn't let third-party apps reserve screen space, so with autohide off the bar covers the bottom of maximized windows.
