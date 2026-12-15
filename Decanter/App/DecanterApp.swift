import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    /// Double-clicking an .exe or .msi in Finder lands here.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: { ["exe", "msi", "bat"].contains($0.pathExtension.lowercased()) }) {
            model.sheet = .install(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct DecanterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Decanter", id: "main") {
            ContentView()
                .environment(delegate.model)
                .frame(minWidth: 760, minHeight: 500)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Bottle…") { delegate.model.sheet = .newBottle }
                    .keyboardShortcut("n")
                Button("Install Windows Software…") { delegate.model.sheet = .catalog }
                Button("Add Mac Apps…") {
                    let urls = Panels.chooseMacApps()
                    if !urls.isEmpty { delegate.model.addMacApps(urls) }
                }
                Button("Install from a File…") {
                    if let url = Panels.chooseInstaller() { delegate.model.sheet = .install(url) }
                }
                .keyboardShortcut("i")
                Button("Restore Bottle from Archive…") {
                    if let url = Panels.chooseArchive() { delegate.model.restore(from: url) }
                }
                Divider()
                Button("Setup…") { delegate.model.sheet = .setup }
            }
            GameModeCommand()
            CommandGroup(after: .toolbar) {
                Button("Refresh Programs") { delegate.model.reloadPrograms() }
                    .keyboardShortcut("r")
            }
        }

        Window("Game Mode", id: "gamemode") {
            GameModeView()
                .environment(delegate.model)
                .frame(minWidth: 800, minHeight: 600)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)

        Settings {
            PreferencesView()
                .environment(delegate.model)
        }
    }
}

/// A menu command needs its own type to be able to open a window.
struct GameModeCommand: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Game Mode") { openWindow(id: "gamemode") }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }
    }
}
