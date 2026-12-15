import AppKit
import UniformTypeIdentifiers

/// The standard macOS open and save panels.
@MainActor
enum Panels {
    private static func open(_ message: String, extensions: [String]) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let types = extensions.compactMap { UTType(filenameExtension: $0) }
        if !types.isEmpty { panel.allowedContentTypes = types }
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseInstaller() -> URL? {
        open("Choose a Windows installer or program", extensions: ["exe", "msi", "bat"])
    }

    static func chooseProgram() -> URL? {
        open("Choose a Windows program to add", extensions: ["exe", "bat", "lnk"])
    }

    static func chooseMacApps() -> [URL] {
        let panel = NSOpenPanel()
        panel.message = "Choose Mac apps to add to the launcher"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func choosePicture() -> URL? {
        open("Choose a picture for this tile", extensions: ["png", "jpg", "jpeg", "heic", "webp"])
    }

    static func chooseArchive() -> URL? {
        open("Choose a bottle archive (.tar.gz)", extensions: ["gz"])
    }

    static func saveArchive(named name: String) -> URL? {
        let panel = NSSavePanel()
        panel.message = "Save a copy of this bottle"
        panel.nameFieldStringValue = "\(name).tar.gz"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
