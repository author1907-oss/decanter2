import Foundation

/// Copies DXVK's DLLs into a bottle and puts Wine's originals back when it is turned off.
public enum DXVK {
    // d3d9 is for older games; D3DMetal and DXMT only draw DirectX 10 and newer.
    static let dlls = ["d3d9.dll", "d3d10core.dll", "d3d11.dll"]
    private static let backupSuffix = ".wine-original"

    /// Finds the folders holding the 64-bit and 32-bit DLLs in an unpacked release.
    public static func locate(in folder: URL) -> (x64: URL, x32: URL?)? {
        var x64: URL?
        var x32: URL?
        var queue = [folder]
        let fm = FileManager.default
        while !queue.isEmpty {
            let current = queue.removeFirst()
            if fm.fileExists(atPath: current.appendingPathComponent("d3d11.dll").path) {
                switch current.lastPathComponent {
                case "x64", "x86_64-windows": x64 = x64 ?? current
                case "x32", "i386-windows": x32 = x32 ?? current
                default: break
                }
            }
            let children = (try? fm.contentsOfDirectory(at: current, includingPropertiesForKeys: nil)) ?? []
            queue += children.filter(\.hasDirectoryPath).sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        guard let x64 else { return nil }
        return (x64, x32)
    }

    public static func installedRelease(paths: AppPaths) -> URL? {
        let folders = (try? FileManager.default.contentsOfDirectory(at: paths.dxvk, includingPropertiesForKeys: nil)) ?? []
        return folders
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
            .first { locate(in: $0) != nil }
    }

    public static func install(from release: URL, into prefix: URL) throws {
        guard let found = locate(in: release) else { throw AppError("The DXVK download is missing its DLLs.") }
        let windows = prefix.appendingPathComponent("drive_c/windows")
        try copy(from: found.x64, to: windows.appendingPathComponent("system32"))
        if let x32 = found.x32 { try copy(from: x32, to: windows.appendingPathComponent("syswow64")) }
    }

    private static func copy(from source: URL, to target: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.path) else { return }
        for dll in dlls {
            let new = source.appendingPathComponent(dll)
            guard fm.fileExists(atPath: new.path) else { continue }
            let destination = target.appendingPathComponent(dll)
            let backup = target.appendingPathComponent(dll + backupSuffix)
            if fm.fileExists(atPath: destination.path) {
                if fm.contentsEqual(atPath: new.path, andPath: destination.path) { continue }
                if !fm.fileExists(atPath: backup.path) {
                    try fm.moveItem(at: destination, to: backup)
                } else {
                    try fm.removeItem(at: destination)
                }
            }
            try fm.copyItem(at: new, to: destination)
        }
    }

    public static func remove(from prefix: URL) throws {
        let fm = FileManager.default
        for folder in ["system32", "syswow64"] {
            let target = prefix.appendingPathComponent("drive_c/windows/\(folder)")
            for dll in dlls {
                let backup = target.appendingPathComponent(dll + backupSuffix)
                guard fm.fileExists(atPath: backup.path) else { continue }
                let destination = target.appendingPathComponent(dll)
                if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                try fm.moveItem(at: backup, to: destination)
            }
        }
    }
}

/// DXMT draws DirectX 10/11 with Metal. Its DLLs replace Wine's own, so it gets a private copy of Wine
/// (on APFS a copy takes almost no extra disk space).
public enum DXMT {
    private static let dlls = ["d3d10core.dll", "d3d11.dll", "dxgi.dll", "winemetal.dll"]

    /// The folder that directly contains x86_64-windows and x86_64-unix.
    public static func locate(in folder: URL) -> URL? {
        var queue = [folder]
        let fm = FileManager.default
        while !queue.isEmpty {
            let current = queue.removeFirst()
            if fm.fileExists(atPath: current.appendingPathComponent("x86_64-unix/winemetal.so").path),
               fm.fileExists(atPath: current.appendingPathComponent("x86_64-windows/d3d11.dll").path) {
                return current
            }
            let children = (try? fm.contentsOfDirectory(at: current, includingPropertiesForKeys: nil)) ?? []
            queue += children.filter(\.hasDirectoryPath)
        }
        return nil
    }

    public static func installedRelease(paths: AppPaths) -> URL? {
        let folders = (try? FileManager.default.contentsOfDirectory(at: paths.dxmt, includingPropertiesForKeys: nil)) ?? []
        return folders
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
            .first { locate(in: $0) != nil }
    }

    /// Only Gcenx's staging and devel builds expose what DXMT needs from Wine's Mac driver.
    public static func canUse(_ engine: Engine) -> Bool {
        let name = engine.id.lowercased()
        return engine.kind == .crossover || (engine.kind == .wine && (name.contains("staging") || name.contains("devel")))
    }

    /// Returns the private Wine for this pairing of Wine and DXMT, building it the first time.
    public static func engine(base: Engine, release: URL, paths: AppPaths) throws -> Engine {
        let fm = FileManager.default
        let name = "dxmt-\(release.lastPathComponent)-\(base.id.replacingOccurrences(of: ".app", with: ""))"
        let destination = paths.engines.appendingPathComponent(name, isDirectory: true)
        if let wine = EngineLocator.findWine(in: destination) { return Engine(id: name, kind: .dxmt, wine: wine) }
        guard let source = locate(in: release) else { throw AppError("The DXMT download is missing its files.") }

        // Copy the whole engine: the folder the app downloaded, or a user's .app.
        var root = base.wine
        while root.path != "/" && root.pathExtension != "app" && root.deletingLastPathComponent().standardizedFileURL.path != paths.engines.standardizedFileURL.path {
            root.deleteLastPathComponent()
        }
        guard root.path != "/" else { throw AppError("Couldn't work out where this Wine is installed.") }

        let staging = paths.engines.appendingPathComponent(".building-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: root, to: staging.appendingPathComponent(root.lastPathComponent))

        guard let wine = EngineLocator.findWine(in: staging) else { throw AppError("Copying Wine for DXMT failed.") }
        let library = wine.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/wine")
        func put(_ file: String, _ folder: String) throws {
            let from = source.appendingPathComponent("\(folder)/\(file)")
            guard fm.fileExists(atPath: from.path) else { return }
            let to = library.appendingPathComponent("\(folder)/\(file)")
            guard fm.fileExists(atPath: to.deletingLastPathComponent().path) else {
                throw AppError("This Wine has an unexpected layout (no \(folder)).")
            }
            if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
            try fm.copyItem(at: from, to: to)
        }
        for dll in dlls {
            try put(dll, "x86_64-windows")
            try put(dll, "i386-windows")
        }
        try put("winemetal.so", "x86_64-unix")

        try fm.moveItem(at: staging, to: destination)
        guard let installed = EngineLocator.findWine(in: destination) else { throw AppError("Installing DXMT failed.") }
        return Engine(id: name, kind: .dxmt, wine: installed)
    }

    /// The bridge DLL also has to be present inside the bottle.
    public static func prepare(prefix: URL, release: URL) throws {
        guard let source = locate(in: release) else { throw AppError("The DXMT download is missing its files.") }
        let fm = FileManager.default
        for (folder, target) in [("x86_64-windows", "system32"), ("i386-windows", "syswow64")] {
            let from = source.appendingPathComponent("\(folder)/winemetal.dll")
            let to = prefix.appendingPathComponent("drive_c/windows/\(target)")
            guard fm.fileExists(atPath: from.path), fm.fileExists(atPath: to.path) else { continue }
            let file = to.appendingPathComponent("winemetal.dll")
            if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
            try fm.copyItem(at: from, to: file)
        }
    }
}

/// Lets the CrossOver engine use Apple's D3DMetal from the Game Porting Toolkit. CrossOver does this with
/// a closed component; the engine here instead reads a folder of DLLs from WINEDLLPATH_D3DMETAL.
public enum D3DMetal {
    public struct Renderer: Hashable, Sendable {
        /// Holds x86_64-windows and x86_64-unix with only the D3DMetal modules in them.
        public let folder: URL
        public let library: URL
    }

    /// Builds (or refreshes) that folder. Nil if the toolkit doesn't have the expected files.
    public static func renderer(gptk: Engine, paths: AppPaths) throws -> Renderer? {
        let fm = FileManager.default
        let lib = gptk.bin.deletingLastPathComponent().appendingPathComponent("lib")
        let library = lib.appendingPathComponent("external/libd3dshared.dylib")
        guard fm.fileExists(atPath: library.path) else { return nil }
        let unix = lib.appendingPathComponent("wine/x86_64-unix")
        // Apple's modules are the ones whose Unix half is a link to libd3dshared. Taking anything
        // else would put the toolkit's much older Wine in front of the engine's own.
        let names = ((try? fm.contentsOfDirectory(atPath: unix.path)) ?? []).filter { file in
            guard file.hasSuffix(".so"),
                  let target = try? fm.destinationOfSymbolicLink(atPath: unix.appendingPathComponent(file).path)
            else { return false }
            return target.hasSuffix("libd3dshared.dylib")
        }.map { String($0.dropLast(3)) }.sorted()
        guard names.contains("d3d11") || names.contains("d3d12") else { return nil }

        let folder = paths.root.appendingPathComponent("renderers/d3dmetal", isDirectory: true)
        let windows = folder.appendingPathComponent("x86_64-windows", isDirectory: true)
        let links = folder.appendingPathComponent("x86_64-unix", isDirectory: true)
        try fm.createDirectory(at: windows, withIntermediateDirectories: true)
        try fm.createDirectory(at: links, withIntermediateDirectories: true)
        for name in names {
            let source = lib.appendingPathComponent("wine/x86_64-windows/\(name).dll")
            guard fm.fileExists(atPath: source.path) else { continue }
            let copy = windows.appendingPathComponent("\(name).dll")
            if !fm.contentsEqual(atPath: source.path, andPath: copy.path) {
                try? fm.removeItem(at: copy)
                try fm.copyItem(at: source, to: copy)
            }
            let link = links.appendingPathComponent("\(name).so")
            if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != library.path {
                try? fm.removeItem(at: link)
                try fm.createSymbolicLink(atPath: link.path, withDestinationPath: library.path)
            }
        }
        return Renderer(folder: folder, library: library)
    }
}
