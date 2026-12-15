# Progress

## Done
- Core: bottles, engine downloads with checksum checks, icons, Windows shortcuts, Mac shortcuts, components.
- SwiftUI interface and Xcode project.
- Review round 1: bottles no longer link to the Mac's Desktop and Documents; safer installer tracking.
- Review round 2 (CrossOver comparison): DXMT, launch options, more bottle tools, Get Steam, Steam display fix,
  older bottle files still load, Intel Wine chosen over the ARM build.
- Game library: Home screen, Mac apps, Steam games, favorites, ordering, box art, Desktop shortcuts.
- Game Mode: full-screen launcher with keyboard and controller input.
- CrossOver 26 gaps: install list, Automatic graphics, control panels, shell, repair, uninstall, settings.
- CrossOver engine (26.3 sources, third-party build, pinned checksum) paired with D3DMetal.
- Fix Game: per-game graphics mode, DLL overrides, arguments and variables; guided graphics test; Deadpool (2013) preset; DXVK now covers DirectX 9.
- Fixed a compile error in "Hide" for added programs (found by a fuller type check; it was in earlier zips).

## Next
1. Build on a Mac and fix whatever the compiler or first run turns up.
2. Try real Steam with the display fix, and one DirectX 11 game per graphics setting.

## Ideas not started
- More one-click installers and per-game presets (each needs a source).
- Showing each program's own name and icon in the Dock while it runs.
