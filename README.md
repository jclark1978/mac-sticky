# mac-sticky

Peel is a small sticky notes app for the Mac menu bar. Press the note icon, drag down, and a new note comes off under your pointer and stays in front of your other windows.

## Install

Needs macOS 13 or later and Apple's command line tools. The script opens their installer if they are missing.

```
git clone https://github.com/jclark1978/mac-sticky.git
cd mac-sticky
./install.sh
```

This compiles the app and installs it to `~/Applications/Peel.app`. Run `./install.sh` again after any change to rebuild. Your notes are kept.

## Use

| To do this | Do this |
|---|---|
| Pull out a note | Press the menu bar icon and drag down |
| Pick a color | Click the icon, then drag a sheet off the pad |
| Move or resize | Drag the top strip, or the bottom-right corner |
| Change color, text size or keep-in-front | Hover over the note, then click the `...` button |
| Hide all notes, reopen a closed note, open at login | Right-click the icon |

Shortcuts in a note: Cmd+N new note, Cmd+W close, Cmd+Plus and Cmd+Minus text size.

## Files

- `Peel.swift`: the whole app
- `Info.plist`: app bundle settings
- `install.sh`: build and install

Notes are saved in `~/Library/Application Support/Peel/notes.json`, outside this repo.
