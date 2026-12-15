import Foundation
import AppKit

/// The launcher's library: Windows programs, Mac apps and Steam games in one list.
extension AppModel {
    private var libraryStore: LibraryStore { LibraryStore(paths: paths) }

    private var scanner: LibraryScanner {
        LibraryScanner(paths: paths, macSteam: includeMacSteam ? Steam.macRoot : nil)
    }

    func reloadLibrary() {
        libraryGeneration += 1
        let generation = libraryGeneration
        let scanner = scanner
        let bottles = bottles
        let data = library
        Task {
            let found = await Task.detached { () -> ([LibraryEntry], [String: Data]) in
                let items = scanner.items(bottles: bottles, library: data)
                var icons: [String: Data] = [:]
                for item in items {
                    if case .windows(_, let program) = item.source,
                       let png = ICNS.bestPNG(ProgramScanner.icons(for: program)) {
                        icons[item.id] = png
                    }
                }
                return (items, icons)
            }.value
            guard generation == libraryGeneration else { return }
            // Changes made while scanning (a new favorite, a moved tile) still count.
            items = arranged(found.0)
            itemIcons = found.1
            await fetchSteamCovers()
        }
    }

    private func arranged(_ list: [LibraryEntry]) -> [LibraryEntry] {
        library.sorted(list.map { item in
            var item = item
            item.isFavorite = library.favorites.contains(item.id)
            item.isHidden = library.hidden.contains(item.id)
            item.lastPlayed = library.lastPlayed[item.id]
            return item
        })
    }

    /// Changes the arrangement, saves it and updates what's on screen at once.
    func editLibrary(_ change: (inout LibraryData) -> Void) {
        change(&library)
        attempt { try libraryStore.save(library) }
        items = arranged(items)
    }

    func played(_ id: String) {
        editLibrary { $0.lastPlayed[id] = Date() }
    }

    func toggleFavorite(_ id: String) {
        editLibrary { $0.toggleFavorite(id) }
    }

    func setHidden(_ hidden: Bool, _ id: String) {
        editLibrary { if hidden { $0.hidden.insert(id) } else { $0.hidden.remove(id) } }
    }

    func move(_ id: String, onto target: String) {
        let all = items.map(\.id)
        editLibrary { $0.move(id, to: target, all: all) }
    }

    func shift(_ id: String, by offset: Int, visible: [LibraryEntry]) {
        let all = items.map(\.id)
        editLibrary { $0.shift(id, by: offset, visible: visible.map(\.id), all: all) }
    }

    func rename(_ item: LibraryEntry, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        editLibrary { $0.names[item.id] = trimmed.isEmpty ? nil : trimmed }
        reloadLibrary()
    }

    func chooseCover(for item: LibraryEntry) {
        guard let picture = Panels.choosePicture() else { return }
        attempt {
            try libraryStore.setCover(picture, for: item.id, in: &library)
            try libraryStore.save(library)
        }
        reloadLibrary()
    }

    func resetCover(for item: LibraryEntry) {
        attempt {
            libraryStore.clearCover(for: item.id, in: &library)
            try libraryStore.save(library)
        }
        reloadLibrary()
    }

    func addMacApps(_ urls: [URL]) {
        let apps = urls.compactMap { MacApps.describe($0) }
        guard !apps.isEmpty else {
            errorMessage = "Choose a Mac app (a file ending in .app)."
            return
        }
        editLibrary { data in for app in apps { data.add(macApp: app.url) } }
        notice = apps.count == 1 ? "Added \(apps[0].name)." : "Added \(apps.count) apps."
        reloadLibrary()
    }

    func findMacGames() {
        let known = Set(library.macApps)
        Task {
            let found = await Task.detached { MacApps.games(in: MacApps.defaultFolders) }.value
            let new = found.filter { !known.contains($0.url.path) }
            if new.isEmpty {
                notice = "No new Mac games found. Some games don't say they are games; add those with Add Mac App."
            } else {
                addMacApps(new.map(\.url))
            }
        }
    }

    func removeFromLauncher(_ item: LibraryEntry) {
        guard case .macApp(let url) = item.source else { return }
        editLibrary { $0.remove(macApp: url) }
        items.removeAll { $0.id == item.id }
    }

    func launch(_ item: LibraryEntry) {
        switch item.source {
        case .windows(let id, let program):
            guard let bottle = bottles.first(where: { $0.id == id }) else { return }
            launch(program, in: bottle, as: item.id)
        case .macApp(let url):
            guard allowLaunch(item.id) else { return }
            if NSWorkspace.shared.open(url) {
                notice = "Starting \(item.name)…"
                played(item.id)
            } else {
                errorMessage = "“\(item.name)” couldn't be opened. It may have been moved or deleted."
            }
        case .steam(let appID, let bottleID):
            guard allowLaunch(item.id) else { return }
            if let bottleID {
                guard let bottle = bottles.first(where: { $0.id == bottleID }) else { return }
                attempt {
                    let runner = try runner(for: bottle, programID: "steam-app-\(appID)")
                    try runner.prepareBottle()
                    guard let program = runner.steamGame(appID: appID, name: item.name) else {
                        throw AppError("Steam isn't in “\(bottle.name)” any more.")
                    }
                    try start(program, with: runner)
                    played(item.id)
                }
            } else if let url = URL(string: "steam://rungameid/\(appID)"), NSWorkspace.shared.open(url) {
                notice = "Asking Steam to start \(item.name)…"
                played(item.id)
            } else {
                errorMessage = "Steam couldn't be opened."
            }
        }
    }

    /// Whether this kind of entry can have its own Mac shortcut.
    func canMakeShortcut(_ item: LibraryEntry) -> Bool {
        if case .steam(_, nil) = item.source { return false }
        return true
    }

    /// Windows programs get a real Mac app in ~/Applications/Decanter; both kinds can go on the Desktop.
    func makeShortcut(for item: LibraryEntry, onDesktop: Bool) {
        let builder = shortcuts
        let finished = onDesktop ? "Added \(item.name) to your Desktop."
                                 : "Added \(item.name) to Applications ▸ Decanter. Drag it from there to the Dock."
        if case .macApp(let url) = item.source {
            attempt {
                try builder.addToDesktop(url)
                notice = finished
            }
            return
        }
        guard let id = item.bottleID, let bottle = bottles.first(where: { $0.id == id }) else { return }
        attempt {
            let runner = try runner(for: bottle)
            let program: Program?
            switch item.source {
            case .windows(_, let found): program = found
            case .steam(let appID, _): program = runner.steamGame(appID: appID, name: item.name)
            case .macApp: program = nil
            }
            guard let program else { throw AppError("Couldn't find what this entry starts.") }
            Task {
                guard let app = await makeShortcuts([program], runner: runner).first else { return }
                attempt {
                    if onDesktop { try builder.addToDesktop(app) }
                    notice = finished
                }
            }
        }
    }

    /// Everything in a bottle that a Mac shortcut might point at.
    func shortcutPrograms(in runner: WineRunner) -> [Program] {
        let prefix = runner.prefix
        var programs = ProgramScanner(prefix: prefix).scan(pinned: runner.bottle.pinned)
        if let root = WindowsPath.resolve(#"C:\Program Files (x86)\Steam"#, prefix: prefix) {
            programs += Steam.games(root: root) { WindowsPath.resolve($0, prefix: prefix) }
                .compactMap { runner.steamGame(appID: $0.appID, name: $0.name) }
        }
        return programs
    }

    /// Fills in Steam's box art. A game without any is normal, so failures are silent.
    func fetchSteamCovers() async {
        guard downloadCovers else { return }
        let wanted: [String] = items.compactMap { item in
            if item.cover == nil, case .steam(let appID, _) = item.source, !coversTried.contains(appID) { return appID }
            return nil
        }
        guard !wanted.isEmpty else { return }
        coversTried.formUnion(wanted)
        let downloader = Downloader(paths: paths)
        let scanner = scanner
        var added = false
        for appID in Set(wanted) {
            guard let address = Steam.coverAddress(appID: appID) else { continue }
            if (try? await downloader.download(address, to: scanner.steamCoverFile(appID))) != nil { added = true }
        }
        if added { reloadLibrary() }
    }

    func clearDownloads() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: paths.downloads.path)) ?? [] {
            try? fm.removeItem(at: paths.downloads.appendingPathComponent(name))
        }
        notice = "Downloaded installers were removed."
    }
}


// MARK: - Fixing a game that doesn't run right

extension AppModel {
    /// Opens the Fix Game window for a launcher entry that runs in a bottle.
    func openFixGame(for item: LibraryEntry) {
        guard let id = item.bottleID, let bottle = bottles.first(where: { $0.id == id }) else { return }
        attempt {
            switch item.source {
            case .windows(_, let program):
                sheet = .fixGame(bottle, program, program.file.deletingLastPathComponent())
            case .steam(let appID, _):
                let runner = try runner(for: bottle)
                guard let program = runner.steamGame(appID: appID, name: item.name) else {
                    throw AppError("Steam isn't in “\(bottle.name)” any more.")
                }
                sheet = .fixGame(bottle, program, GameFixes.steamGameFolder(appID: appID, prefix: runner.prefix))
            case .macApp:
                break
            }
        }
    }

    /// Saves one graphics choice for a game, restarts the bottle so it really takes effect, and starts the game.
    /// Steam passes its own settings on to the games it starts, so Steam has to be started again too.
    func tryGraphics(_ backend: GraphicsBackend?, options: LaunchOptions, program: Program, in bottle: Bottle) {
        var next = options
        next.graphics = backend
        setLaunchOptions(next, for: program, in: bottle)
        guard let saved = bottles.first(where: { $0.id == bottle.id }) else { return }
        Task {
            do {
                let runner = try runner(for: saved, programID: program.id)
                try await runner.killAll()
                try runner.prepareBottle()
                try start(program, with: runner)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Stops everything running in a bottle so the next start uses the saved settings.
    func restartBottle(_ bottle: Bottle) {
        Task {
            do {
                try await runner(for: bottle).killAll()
                notice = "Stopped everything running in “\(bottle.name)”."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension AppModel {
    /// Writes the Unreal Engine video settings for a game, or takes them back out.
    /// The game folder may be the game's root or any folder inside it, so parents are tried too.
    func setUnrealVideoFix(_ on: Bool, for program: Program, in bottle: Bottle, folder: URL?) {
        let prefix = paths.prefix(for: bottle)
        var root = folder
        var projects: [String] = []
        var candidate = folder
        for _ in 0..<5 {
            let found = UnrealVideo.projectNames(inGameFolder: candidate)
            if !found.isEmpty { root = candidate; projects = found; break }
            candidate = candidate?.deletingLastPathComponent()
        }
        if projects.isEmpty, GameFixes.isDrunkenGoddessReflux(program.name) || GameFixes.isDrunkenGoddessReflux(program.file.lastPathComponent) {
            projects = ["PUKEY_GODDESS_SHOT_TRICK"]
        }
        guard !projects.isEmpty else {
            notice = "Couldn't find an Unreal Engine game folder for \(program.name), so nothing was changed."
            return
        }
        if on {
            do {
                let files = try UnrealVideo.apply(gameFolder: root, projects: projects, prefix: prefix)
                notice = "Wrote the video fix to \(files.count) place\(files.count == 1 ? "" : "s"). Start the game again."
            } catch {
                notice = "Couldn't write the video fix: \(error.localizedDescription)"
            }
        } else {
            let files = UnrealVideo.revert(gameFolder: root, projects: projects, prefix: prefix)
            notice = files.isEmpty ? "No video fix was found to remove." : "Removed the video fix."
        }
    }
}
