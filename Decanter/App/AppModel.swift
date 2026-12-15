import Foundation
import AppKit
import Observation

/// A long task that blocks further changes while it runs.
struct Activity {
    var title: String
    var detail = ""
    var progress: Double?
}

enum ActiveSheet: Identifiable {
    case newBottle
    case rename(Bottle)
    case duplicate(Bottle)
    case settings(Bottle)
    case install(URL)
    case runCommand(Bottle)
    case launchOptions(Bottle, Program)
    case fixGame(Bottle, Program, URL?)
    case dependencies(Bottle)
    case log(Bottle)
    case setup
    case catalog
    case details(Bottle)
    case renameItem(LibraryEntry)

    var id: String {
        switch self {
        case .newBottle: return "new"
        case .rename(let b): return "rename-\(b.id)"
        case .duplicate(let b): return "duplicate-\(b.id)"
        case .settings(let b): return "settings-\(b.id)"
        case .install(let url): return "install-\(url.path)"
        case .runCommand(let b): return "run-\(b.id)"
        case .launchOptions(let b, let p): return "options-\(b.id)-\(p.id)"
        case .fixGame(let b, let p, _): return "fix-\(b.id)-\(p.id)"
        case .dependencies(let b): return "deps-\(b.id)"
        case .log(let b): return "log-\(b.id)"
        case .setup: return "setup"
        case .catalog: return "catalog"
        case .details(let b): return "details-\(b.id)"
        case .renameItem(let item): return "rename-item-\(item.id)"
        }
    }
}

enum SidebarChoice: Hashable {
    case home
    case bottle(UUID)
}

/// What Setup shows about the Mac.
struct SetupStatus {
    var rosetta = true
    var engines: [Engine] = []
    var winetricks = false
    var cabextract = false
    var brew = false
    var dxvk = false
    var dxmt = false

    var hasWine: Bool { engines.contains { $0.kind == .wine || $0.kind == .crossover } }
    var hasCrossOver: Bool { engines.contains { $0.kind == .crossover } }
    var hasGPTK: Bool { engines.contains { $0.kind == .gptk } }
    var isReady: Bool { rosetta && hasWine }
}

@MainActor
@Observable
final class AppModel {
    let paths: AppPaths
    let store: BottleStore
    let shortcuts: ShortcutBuilder

    var bottles: [Bottle] = []
    var selectedID: UUID? { didSet { if oldValue != selectedID { reloadPrograms() } } }
    var hasSteam = false
    var showingHome = true
    var items: [LibraryEntry] = []
    var itemIcons: [String: Data] = [:]
    var library = LibraryData()
    var gameModeOpen = false
    @ObservationIgnored var started = false
    var programs: [Program] = []
    var icons: [String: Data] = [:]
    var shortcutIDs: Set<String> = []
    var installingIn: Set<UUID> = []
    var status = SetupStatus()
    var activity: Activity?
    var sheet: ActiveSheet?
    var errorMessage: String?
    var notice: String?

    @ObservationIgnored var lastLaunch: [String: Date] = [:]
    @ObservationIgnored var libraryGeneration = 0
    /// Steam pictures already asked for, so a missing one isn't requested over and over.
    @ObservationIgnored var coversTried: Set<String> = []
    @ObservationIgnored private var loadGeneration = 0
    /// Programs that existed before each running installer started.
    @ObservationIgnored private var programsBeforeInstall: [UUID: Set<String>] = [:]

    var autoShortcuts: Bool {
        didSet { UserDefaults.standard.set(autoShortcuts, forKey: "autoShortcuts") }
    }
    var preferredWine: String? {
        didSet { UserDefaults.standard.set(preferredWine, forKey: "engine.wine") }
    }

    var selected: Bottle? { bottles.first { $0.id == selectedID } }

    var includeMacSteam: Bool {
        didSet { UserDefaults.standard.set(includeMacSteam, forKey: "includeMacSteam"); reloadLibrary() }
    }
    var downloadCovers: Bool {
        didSet { UserDefaults.standard.set(downloadCovers, forKey: "downloadCovers") }
    }
    var startInGameMode: Bool {
        didSet { UserDefaults.standard.set(startInGameMode, forKey: "startInGameMode") }
    }

    var choice: SidebarChoice? {
        get { showingHome ? .home : selectedID.map { .bottle($0) } }
        set {
            switch newValue {
            case .home: showingHome = true
            case .bottle(let id): show(id)
            case nil: break
            }
        }
    }

    func show(_ bottleID: UUID) {
        showingHome = false
        selectedID = bottleID
    }

    init(paths: AppPaths = .standard) {
        self.paths = paths
        self.store = BottleStore(paths: paths)
        self.shortcuts = ShortcutBuilder(paths: paths)
        self.autoShortcuts = UserDefaults.standard.object(forKey: "autoShortcuts") as? Bool ?? true
        self.preferredWine = UserDefaults.standard.string(forKey: "engine.wine")
        self.includeMacSteam = UserDefaults.standard.object(forKey: "includeMacSteam") as? Bool ?? true
        self.downloadCovers = UserDefaults.standard.object(forKey: "downloadCovers") as? Bool ?? true
        self.startInGameMode = UserDefaults.standard.bool(forKey: "startInGameMode")
        do { try paths.prepare() } catch { errorMessage = error.localizedDescription }
        library = LibraryStore(paths: paths).load()
        reload()
        selectedID = bottles.first?.id
        reloadPrograms()
    }

    // MARK: - Loading

    func reload() {
        bottles = store.all()
        if selected == nil { selectedID = bottles.first?.id }
    }

    func reloadPrograms() {
        reloadLibrary()
        loadGeneration += 1
        let generation = loadGeneration
        guard let bottle = selected else {
            programs = []
            shortcutIDs = []
            hasSteam = false
            return
        }
        let prefix = paths.prefix(for: bottle)
        let builder = shortcuts
        Task {
            let found = await Task.detached { () -> ([Program], [String: Data], Set<String>, Bool) in
                let programs = ProgramScanner(prefix: prefix).scan(pinned: bottle.pinned, hidden: bottle.hidden)
                var icons: [String: Data] = [:]
                for program in programs {
                    let images = ProgramScanner.icons(for: program)
                    if let png = ICNS.bestPNG(images) { icons["\(bottle.id)/\(program.id)"] = png }
                }
                let linked = builder.existing().filter { $0.bottle == bottle.id.uuidString }.map(\.program)
                return (programs, icons, Set(linked), SteamFix.state(in: prefix) != .noSteam)
            }.value
            // A newer request (another bottle, a finished install) wins.
            guard generation == loadGeneration else { return }
            programs = found.0
            icons.merge(found.1) { _, new in new }
            shortcutIDs = found.2
            hasSteam = found.3
        }
    }

    func iconData(for program: Program) -> Data? {
        guard let id = selectedID else { return nil }
        return icons["\(id)/\(program.id)"]
    }

    func refreshStatus() async {
        var next = SetupStatus()
        next.rosetta = await SystemCheck.rosettaWorks()
        next.engines = EngineLocator.installed(paths: paths)
        next.winetricks = Winetricks.tool("winetricks", paths: paths) != nil
        next.cabextract = Winetricks.tool("cabextract", paths: paths) != nil
        next.brew = Winetricks.tool("brew", paths: paths) != nil
        next.dxvk = DXVK.installedRelease(paths: paths) != nil
        next.dxmt = DXMT.installedRelease(paths: paths) != nil
        status = next
    }

    // MARK: - Helpers

    func runner(for bottle: Bottle) throws -> WineRunner {
        try RunnerFactory.make(for: bottle, paths: paths, preferred: preferredWine)
    }

    /// Like `runner(for:)`, but with the graphics layer this one program was given, if any.
    func runner(for bottle: Bottle, programID: String) throws -> WineRunner {
        try runner(for: bottle.applyingFix(for: programID))
    }

    /// Runs one blocking task with a progress panel and reports any failure.
    func perform(_ title: String, _ work: @escaping @MainActor () async throws -> Void) {
        guard activity == nil else {
            errorMessage = "Wait for “\(activity?.title ?? "the current task")” to finish first."
            return
        }
        activity = Activity(title: title)
        Task {
            do { try await work() } catch { errorMessage = error.localizedDescription }
            activity = nil
            reload()
            reloadPrograms()
            await refreshStatus()
        }
    }

    func attempt(_ work: () throws -> Void) {
        do { try work() } catch { errorMessage = error.localizedDescription }
    }

    // MARK: - Bottles

    private func makeBottle(name: String, windows: WindowsVersion, graphics: GraphicsBackend) async throws -> Bottle {
        // Check everything Wine needs before leaving a half-made bottle behind.
        let probe = Bottle(name: name, windowsVersion: windows, graphics: graphics)
        _ = try runner(for: probe)
        if !(await SystemCheck.rosettaWorks()) { throw AppError("Install Rosetta first (see Setup).") }
        if graphics == .dxvk && DXVK.installedRelease(paths: paths) == nil {
            throw AppError("Download DXVK in Setup before making a DXVK bottle.")
        }

        let bottle = try store.create(name: name, windows: windows, graphics: graphics)
        do {
            activity?.detail = "Creating the Windows files. The first time takes a minute or two."
            let runner = try runner(for: bottle)
            try await runner.initialize()
            try runner.prepareBottle()
        } catch {
            try? store.delete(bottle)
            throw error
        }
        return bottle
    }

    func createBottle(name: String, windows: WindowsVersion, graphics: GraphicsBackend) {
        perform("Creating “\(name)”") {
            let bottle = try await self.makeBottle(name: name, windows: windows, graphics: graphics)
            self.reload()
            self.show(bottle.id)
        }
    }

    func rename(_ bottle: Bottle, to name: String) {
        attempt { _ = try store.rename(bottle, to: name) }
        reload()
    }

    func duplicate(_ bottle: Bottle, as name: String) {
        perform("Duplicating “\(bottle.name)”") {
            let store = self.store
            let copy = try await Task.detached { try store.duplicate(bottle, as: name) }.value
            self.reload()
            self.show(copy.id)
        }
    }

    func delete(_ bottle: Bottle) {
        perform("Deleting “\(bottle.name)”") {
            self.installingIn.remove(bottle.id)
            self.programsBeforeInstall[bottle.id] = nil
            if let runner = try? self.runner(for: bottle) { try? await runner.killAll() }
            self.shortcuts.removeAll(in: bottle)
            let store = self.store
            try await Task.detached { try store.delete(bottle) }.value
        }
    }

    func export(_ bottle: Bottle, to url: URL) {
        perform("Archiving “\(bottle.name)”") {
            if let runner = try? self.runner(for: bottle) { try? await runner.killAll() }
            try await self.store.export(bottle, to: url)
            self.notice = "Saved \(url.lastPathComponent)."
        }
    }

    func restore(from url: URL) {
        perform("Restoring a bottle") {
            let bottle = try await self.store.restore(from: url)
            self.reload()
            self.show(bottle.id)
        }
    }

    func apply(settings new: Bottle) {
        guard let old = bottles.first(where: { $0.id == new.id }) else { return }
        perform("Updating “\(old.name)”") {
            let runner = try self.runner(for: new)
            if new.graphics == .dxvk && DXVK.installedRelease(paths: self.paths) == nil {
                throw AppError("Download DXVK in Setup first.")
            }
            // Closing everything would also end a running installer, so pick up what it installed first.
            await self.finishInstall(runner: runner)
            // The old and new settings can use different Wines, so close both.
            if let previous = try? self.runner(for: old) { try? await previous.killAll() }
            try? await runner.killAll()
            // Each step runs before saving, so a failure leaves the old settings recorded.
            if new.windowsVersion != old.windowsVersion { try await runner.applyWindowsVersion() }
            if new.retina != old.retina { try await runner.applyRetina() }
            if new.disableHidraw != old.disableHidraw { try await runner.applyControllerSetting() }
            try runner.prepareBottle()
            try self.store.save(new)
            self.shortcuts.refresh(runner: runner, programs: self.shortcutPrograms(in: runner))
        }
    }

    // MARK: - Programs

    func launch(_ program: Program) {
        guard let bottle = selected else { return }
        launch(program, in: bottle, as: "win:\(bottle.id.uuidString):\(program.id)")
    }

    func launch(_ program: Program, in bottle: Bottle, as itemID: String) {
        guard allowLaunch(itemID) else { return }
        attempt {
            let runner = try runner(for: bottle, programID: program.id)
            try runner.prepareBottle()
            try start(program, with: runner)
            played(itemID)
        }
    }

    /// A second click while something is still starting shouldn't open it twice.
    func allowLaunch(_ id: String) -> Bool {
        if let last = lastLaunch[id], Date().timeIntervalSince(last) < 3 { return false }
        lastLaunch[id] = Date()
        return true
    }

    func start(_ program: Program, with runner: WineRunner) throws {
        let started = Date()
        let name = program.name
        try runner.launch(program) { [weak self] code in
            guard code != 0, Date().timeIntervalSince(started) < 10 else { return }
            Task { @MainActor in
                self?.errorMessage = "“\(name)” stopped right away (code \(code)). The bottle's log may say why."
            }
        }
        notice = "Starting \(program.name)…"
    }

    func setLaunchOptions(_ options: LaunchOptions, for program: Program, in bottle: Bottle) {
        guard var changed = bottles.first(where: { $0.id == bottle.id }) else { return }
        changed.launchOptions[program.id] = options.isEmpty ? nil : options
        update(changed)
        // An existing Mac shortcut carries the options too.
        if shortcuts.shortcut(for: program, in: changed) != nil {
            attempt {
                let runner = try runner(for: changed)
                Task { await makeShortcuts([program], runner: runner) }
            }
        }
    }

    func addShortcut(_ program: Program) {
        guard let bottle = selected else { return }
        attempt {
            let runner = try runner(for: bottle)
            Task {
                let made = await makeShortcuts([program], runner: runner)
                if let app = made.first {
                    notice = "Added \(app.deletingPathExtension().lastPathComponent) to Applications ▸ Decanter. Find it in Spotlight or drag it to the Dock."
                }
            }
        }
    }

    @discardableResult
    func makeShortcuts(_ programs: [Program], runner: WineRunner) async -> [URL] {
        let builder = shortcuts
        // A game with its own graphics layer needs a shortcut set up for that layer.
        let jobs: [(Program, WineRunner)] = programs.map { program in
            let own = runner.bottle.launchOptions[program.id]?.graphics != nil
                ? try? self.runner(for: runner.bottle, programID: program.id) : nil
            return (program, own ?? runner)
        }
        let result = await Task.detached { () -> ([URL], String?) in
            var made: [URL] = []
            var failure: String?
            for (program, runner) in jobs {
                do { made.append(try builder.create(for: program, runner: runner)) } catch {
                    failure = error.localizedDescription
                }
            }
            return (made, failure)
        }.value
        if let failure = result.1 { errorMessage = "Couldn't create a Mac shortcut. \(failure)" }
        reloadPrograms()
        return result.0
    }

    func removeShortcut(_ program: Program) {
        guard let bottle = selected else { return }
        attempt { try shortcuts.remove(for: program, in: bottle) }
        shortcutIDs.remove(program.id)
    }

    func update(_ bottle: Bottle) {
        attempt { try store.save(bottle) }
        reload()
        reloadPrograms()
    }

    func hide(_ program: Program) {
        guard var bottle = selected else { return }
        if program.isPinned {
            let scanner = ProgramScanner(prefix: paths.prefix(for: bottle))
            bottle.pinned.removeAll { scanner.url(forKey: $0).standardizedFileURL == program.file.standardizedFileURL }
        } else {
            bottle.hidden.append(program.id)
        }
        update(bottle)
    }

    func unhideAll() {
        guard var bottle = selected else { return }
        bottle.hidden = []
        update(bottle)
    }

    func pin(_ file: URL, in target: Bottle? = nil) {
        guard var bottle = target ?? selected else { return }
        let scanner = ProgramScanner(prefix: paths.prefix(for: bottle))
        let key = scanner.describe(file, pinned: true).id
        if !bottle.pinned.contains(key) { bottle.pinned.append(key) }
        bottle.hidden.removeAll { $0 == key }
        update(bottle)
    }

    // MARK: - Installing

    struct NewBottleRequest {
        var name: String
        var windows: WindowsVersion
        var graphics: GraphicsBackend
    }

    /// Installs into an existing bottle, or makes one first.
    func install(_ installer: URL, into existing: Bottle?, or new: NewBottleRequest?) {
        perform("Preparing to install") {
            let bottle: Bottle
            if let existing {
                if self.installingIn.contains(existing.id) {
                    throw AppError("An installer is already running in “\(existing.name)”. Let it finish first.")
                }
                bottle = existing
            } else if let new {
                bottle = try await self.makeBottle(name: new.name, windows: new.windows, graphics: new.graphics)
            } else {
                return
            }
            self.reload()
            self.show(bottle.id)
            let runner = try self.runner(for: bottle)
            try runner.prepareBottle()
            self.watchInstaller(installer, runner: runner)
        }
    }

    /// The installer runs in the background so the rest of the app stays usable.
    private func watchInstaller(_ installer: URL, runner: WineRunner) {
        let id = runner.bottle.id
        programsBeforeInstall[id] = Set(ProgramScanner(prefix: runner.prefix).scan().map(\.id))
        installingIn.insert(id)

        Task {
            do {
                let code = try await runner.run(WineRunner.arguments(toOpen: installer),
                                                directory: installer.deletingLastPathComponent())
                try await runner.waitForAll()
                // 3010 means "installed, restart needed", which arrives here truncated to 194.
                if code != 0 && code != 194 && installingIn.contains(id) {
                    errorMessage = "The installer ended with code \(code). If the program is missing, check the bottle's log."
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            await finishInstall(runner: runner)
        }
    }

    /// Picks up whatever an installer added. Safe to call twice; only the first call acts.
    private func finishInstall(runner: WineRunner) async {
        let id = runner.bottle.id
        guard installingIn.remove(id) != nil, let before = programsBeforeInstall.removeValue(forKey: id) else { return }
        let added = ProgramScanner(prefix: runner.prefix).scan().filter { !before.contains($0.id) }
        if !added.isEmpty {
            notice = "Installed: " + added.map(\.name).joined(separator: ", ")
        }
        if autoShortcuts { await makeShortcuts(added, runner: runner) }
        reloadPrograms()
    }

    /// For installers that leave a program running: stop waiting and pick up what was installed.
    func stopWaiting(for bottle: Bottle) {
        attempt {
            let runner = try runner(for: bottle)
            Task { await finishInstall(runner: runner) }
        }
    }

    // MARK: - Bottle tools

    func tool(_ arguments: [String], in bottle: Bottle) {
        attempt {
            let runner = try runner(for: bottle)
            LogFile.trim(paths.log(for: bottle))
            try runner.start(arguments)
        }
    }

    func forceQuit(_ bottle: Bottle) {
        Task {
            do {
                try await runner(for: bottle).killAll()
                notice = "Closed everything running in \(bottle.name)."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func install(_ dependency: Dependency, in bottle: Bottle) {
        perform("Installing \(dependency.title)") {
            let runner = try self.runner(for: bottle)
            switch dependency.method {
            case .installers(let urls, let arguments):
                for url in urls {
                    self.activity?.detail = "Downloading \(url.lastPathComponent) from Microsoft…"
                    let file = self.paths.downloads.appendingPathComponent(url.lastPathComponent)
                    try await Downloader(paths: self.paths).download(url, to: file)
                    self.activity?.detail = "Running \(url.lastPathComponent)…"
                    let code = try await runner.run([file.path] + arguments)
                    try? FileManager.default.removeItem(at: file)
                    // 1638: a newer version is already there (102 after truncation). 3010 → 194.
                    if ![0, 102, 194].contains(code) {
                        throw AppError("\(url.lastPathComponent) failed with code \(code).")
                    }
                }
                try await runner.waitForAll()
            case .winetricks(let verb):
                if Winetricks.tool("cabextract", paths: self.paths) == nil {
                    throw AppError("This component needs “cabextract”. Open Setup to install it.")
                }
                self.activity?.detail = "Downloading and installing. This can take several minutes."
                let script = try await Winetricks.fetch(paths: self.paths)
                try await runner.killAll()
                try await Winetricks.run(verb: verb, script: script, runner: runner)
            }
            self.notice = "\(dependency.title) is installed in \(bottle.name)."
        }
    }

    // MARK: - Setup

    /// Gets an installer from the list: straight from its maker, or through their download page.
    func get(_ entry: CatalogEntry) {
        switch entry.source {
        case .page(let url):
            NSWorkspace.shared.open(url)
        case .download(let url, let fileName):
            sheet = nil
            perform("Downloading \(entry.name)") {
                let file = self.paths.downloads.appendingPathComponent(fileName)
                try await Downloader(paths: self.paths).download(url, to: file, progress: { fraction in
                    Task { @MainActor in self.activity?.progress = fraction }
                })
                // Programs start with "MZ"; .msi packages with the old Office document header.
                let handle = try FileHandle(forReadingFrom: file)
                let head = (try handle.read(upToCount: 2)) ?? Data()
                try handle.close()
                guard head == Data("MZ".utf8) || head == Data([0xD0, 0xCF]) else {
                    throw AppError("The download wasn't a Windows installer. Try the maker's website instead.")
                }
                self.sheet = .install(file)
            }
        }
    }

    // MARK: - Bottle extras

    func rebuild(_ bottle: Bottle) {
        perform("Repairing “\(bottle.name)”") {
            let runner = try self.runner(for: bottle)
            try await runner.repair()
            try runner.prepareBottle()
            self.notice = "Repaired \(bottle.name)."
        }
    }

    func reboot(_ bottle: Bottle) {
        perform("Restarting “\(bottle.name)”") {
            try await self.runner(for: bottle).reboot()
            self.notice = "\(bottle.name) has restarted."
        }
    }

    func rebuildShortcuts(_ bottle: Bottle) {
        perform("Rebuilding Mac shortcuts") {
            let runner = try self.runner(for: bottle)
            self.shortcuts.refresh(runner: runner, programs: self.shortcutPrograms(in: runner))
        }
    }

    func openShell(_ bottle: Bottle) {
        attempt {
            let script = try runner(for: bottle).shellScript()
            let file = paths.tools.appendingPathComponent("shell-\(bottle.id.uuidString).command")
            try Data(script.utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        }
    }

    func runWithLog(_ command: [String], channels: String, in bottle: Bottle) {
        attempt {
            let runner = try runner(for: bottle)
            try runner.prepareBottle()
            let file = paths.log(for: bottle)
            try runner.start(command, debugChannels: channels, logFile: file)
            notice = "Running. Open View Log to see what it says."
        }
    }

    func saveLauncher(program file: URL, arguments: String, in bottle: Bottle) {
        guard var changed = bottles.first(where: { $0.id == bottle.id }) else { return }
        let key = ProgramScanner(prefix: paths.prefix(for: bottle)).describe(file, pinned: true).id
        if !changed.pinned.contains(key) { changed.pinned.append(key) }
        changed.hidden.removeAll { $0 == key }
        if !arguments.isEmpty { changed.launchOptions[key] = LaunchOptions(arguments: arguments) }
        update(changed)
        notice = "Saved \(file.deletingPathExtension().lastPathComponent) as a launcher."
    }

    func download(_ component: Component) {
        perform("Downloading \(component.title)") {
            let downloader = Downloader(paths: self.paths)
            let folder = try await downloader.install(component, progress: { fraction in
                Task { @MainActor in self.activity?.progress = fraction }
            }, status: { text in
                Task { @MainActor in
                    self.activity?.detail = text
                    self.activity?.progress = nil
                }
            })
            if component == .crossover || component == .wineStable || component == .wineStaging {
                self.preferredWine = folder.lastPathComponent
            }
        }
    }

    func installRosetta() {
        perform("Installing Rosetta") {
            try await SystemCheck.installRosetta(log: self.paths.logs.appendingPathComponent("setup.log"))
        }
    }

    func installHomebrewTools() {
        perform("Installing winetricks and cabextract") {
            guard let brew = Winetricks.tool("brew", paths: self.paths) else {
                throw AppError("Homebrew isn't installed.")
            }
            let log = self.paths.logs.appendingPathComponent("setup.log")
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "\(brew.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin"
            self.activity?.detail = "Homebrew is working. This can take a few minutes."
            let code = try await Shell.run(brew, ["install", "winetricks", "cabextract"],
                                           environment: environment, log: log)
            if code != 0 { throw AppError("Homebrew couldn't install them. See \(log.path).") }
        }
    }
}
