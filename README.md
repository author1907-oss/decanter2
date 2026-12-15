# Decanter

A free Mac app for running Windows programs and games, laid out like CrossOver. It drives open-source Wine
(and optionally Apple's D3DMetal, DXMT or DXVK for graphics). It isn't made by or connected to CodeWeavers.

**Read this first:** this code has never been compiled or run on a Mac. See "What has been tested".

## Build and open it

1. Install Xcode (16 or later) from the App Store and open it once.
2. Unzip, open `Decanter.xcodeproj`, press **Run** (⌘R).

`Build App.command` does the same and copies the app to your Applications folder. macOS may block a downloaded
script; allow it in System Settings ▸ Privacy & Security, or just use Xcode.

If the build fails, copy the red error lines back to whoever is maintaining this. That is the most likely
kind of problem, since no Mac compiler has seen it yet.

## First run

Open Setup and, in this order:

1. **Rosetta** (Apple Silicon).
2. **CrossOver engine**: press "Download". This is Wine built from CrossOver 26.3's published source code.
   (Standard Wine is still there as an alternative.)
3. **D3DMetal** for DirectX 11 and 12 games. With both downloaded, "Automatic" graphics uses them together.
4. Optional: winetricks (needs Homebrew), DXVK, DXMT.

Then **Install Windows Software**, or drop an `.exe` or `.msi` on the window.

## What's in it

**Home** shows everything in one place: Windows programs from every bottle, Mac apps you add, and Steam games.
Search, favorite, rename, hide, choose box art, drag tiles to reorder them, or drop a `.app` on the window.
Right-click a tile to make a Mac shortcut or add it to your Desktop.

**Game Mode** (⇧⌘G) is a full-screen launcher with Recent, Favorites, All, Windows and Mac tabs, a row or grid
view, and keyboard, mouse or controller input.

| Action | Keyboard | Controller |
|---|---|---|
| Move highlight | Arrows | D-pad or left stick |
| Play | Return or Space | A |
| Pick up or put down a tile | M | X |
| Favorite | F | Y |
| Change tab | [ and ] | Shoulder buttons |
| Row or grid | G | Menu |
| Leave | Esc | B |

**Bottles**

- Windows 10 or 11: create, rename, duplicate, delete, archive, restore, notes.
- Install list (Steam, Epic, GOG Galaxy, Ubisoft Connect, Battle.net and more), or any `.exe`, `.msi` or `.bat`.
- Run Command with Browse, a log with Wine logging channels, and Save as Launcher.
- Open C:, Wine Configuration, Control Panel, Task Manager, Registry Editor, Game Controllers, Internet
  Settings, Simulate Reboot, Open Shell, Repair Bottle, Rebuild Mac Shortcuts, uninstall from Bottle Details.
- Graphics: Automatic, Wine's own, DXVK, DXMT or D3DMetal, with MSync, high resolution and controller options.
- Components: Visual C++, .NET, DirectX and fonts.
- Per-program launch options (arguments and environment variables).
- An experimental fix for Steam's black window.

**Decanter ▸ Settings** controls automatic shortcuts, starting in Game Mode, and Steam games and box art.

Data lives in `~/Library/Application Support/Decanter`.

## About the CrossOver engine

It is built by an independent developer ([diacunap/wine-cx-sikarugir](https://github.com/diacunap/wine-cx-sikarugir))
from the sources CodeWeavers publishes, with a few patches of their own. It isn't made, checked or supported by
CodeWeavers. Decanter accepts only one exact file (checked by SHA-256). That checks the file hasn't changed,
not that it is safe: you are trusting that developer's build. It doesn't include CrossOver's closed parts, such
as its per-game fixes and install library.

## Fix Game

Right-click a game (in Home or a bottle) and choose **Fix Game…** when it starts but looks wrong, stutters,
has choppy sound or closes by itself. Settings are kept per game, so one game can use DXVK while the rest of
the bottle uses D3DMetal.

- **Guided test:** starts the game once with each graphics mode that is set up (D3DMetal, DXMT, DXVK, then
  Wine's own). You keep the first one that looks right.
- **Common fixes:** windowed mode, forcing DirectX 11, the bottle's Visual C++ files, turning off faster syncing.
- **Arguments, environment variables, DLL overrides** for that game only.
- **Open Game Folder**, **View Log** and a shortcut to Audio MIDI Setup (choppy sound).
- **Presets** for games with a known story. Deadpool (2013) needs DirectX 9, which D3DMetal and DXMT don't
  draw; DXVK now includes its DirectX 9 DLL, and the preset switches that game to it. This reasoning is from the
  game's published requirements, not from anyone's report of it working on a Mac. Treat it as the first thing to try.

A game started through Steam inherits Steam's settings, so after saving a change use **Stop Everything in This
Bottle** once. Mac shortcuts for a game are built for the graphics mode saved at that time.

## Which graphics setting

| Game uses | Try first | Then |
|---|---|---|
| DirectX 9 or older | Wine's built-in | |
| DirectX 10 or 11 | D3DMetal | DXMT, DXVK |
| DirectX 12 | D3DMetal | |

D3DMetal comes with Apple's Game Porting Toolkit. With the CrossOver engine, only Apple's graphics files are
used from it; without that engine, the toolkit's much older Wine runs the whole bottle.

## Compared with CrossOver

The layout and features follow CrossOver 26, but this is not the same product:

- **Compatibility.** CrossOver is paid and supported, with its own patched Wine and a database of tested
  programs. Expect it to run more than this does. Choose CrossOver if a particular program has to work.
- **Install list.** CrossOver's is far larger and applies per-program fixes. Decanter's downloads or opens the
  maker's installer and applies none.
- **Not here:** a DLSS switch, publishing a bottle for other users, choosing a language for an installer,
  automatic update checks, and D3DMetal 4 (part of the CrossOver 27 preview).

## Limits

- Games with kernel-level anti-cheat (many online shooters) won't run.
- **Steam:** the display fix is untested against real Steam on a Mac. It replaces one of Steam's files, weakens
  the protection around Steam's built-in web pages, and Steam's terms may not allow it. Turn it off to undo it.
- **DXMT** is experimental here. It needs the "Newest" Wine and gets its own copy of it.
- **Rosetta:** Apple plans to limit it after macOS 27, so this may stop working on macOS 28.
- A running Windows program may show Wine's name and icon in the Dock.
- A bottle is **not** a security sandbox. Windows programs can reach your files. Only run software you trust.

## What has been tested

Tested on Linux, with Linux's Wine:
- The non-interface code: bottles, icon extraction and conversion, shortcut parsing, program scanning, launch
  options, DXMT file placement, the Steam fix's file swapping, the launcher's library, ordering and navigation,
  reading Steam's game list, finding Mac games, and Desktop shortcuts.
- End to end: make a Windows 11 bottle, run a real installer, find the program, launch it, run the generated
  Mac launch script, and check that the Steam wrapper passes arguments and exit codes through.

The interface was only type-checked against hand-written stand-ins for Apple's frameworks.

**Not tested:** anything on macOS. That includes building, how Home and Game Mode look and behave, controllers,
the downloads, Rosetta, Gcenx's Wine, D3DMetal, DXMT, DXVK, Steam, the install list and every Component. The CrossOver engine was downloaded and its contents
checked on Linux, but it has never been run.

## For developers

- `Decanter/Core` has no Apple UI code; `swift test` runs its tests. Wine tests need `WINE_ENGINE` and
  `FIXTURES` (built by `Tests/fixtures/build.sh`).
- `SteamWrapper/build.sh` rebuilds the Steam wrapper from its C source and embeds it in the app.
- `.github/workflows/build.yml` compiles on a Mac if this is pushed to GitHub.

### Unreal Engine games with missing characters or videos (Drunken Goddess Reflux)

Unreal Engine 5 games play menu backgrounds, cutscenes and sometimes characters as H.264 video. On a
Mac, Wine can hand the game empty frames, which shows as pink, black or invisible parts of the picture.
Fix Game has an **Apply Video Fix** button (and the Drunken Goddess Reflux preset applies it for you) that
writes `Electra.Win.H264UseOldOutputPath=1` and `Electra.Win.H265UseOldOutputPath=1` into the game's
`Engine.ini`, in the game folder and in the bottle's user profile, and makes the file read-only. This setting
is the one reported by players; it is not confirmed on Decanter's engine. MacGameFix's own patch and
Sikarugir's `winegstreamer.dll` byte patch target a Wine module that Decanter's pinned engine does not contain
(it decodes video with `winedmo`), so they cannot be applied to it as they are.
