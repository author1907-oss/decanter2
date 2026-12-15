import SwiftUI
import AppKit

/// The searchable list of things to install.
struct CatalogSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        SheetFrame(title: "Install Windows Software", width: 540) {
            TextField("Search", text: $search)
            List {
                ForEach(CatalogEntry.search(search)) { entry in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.name)
                            Text(entry.note).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(label(entry)) { model.get(entry) }
                            .accessibilityLabel("\(label(entry)) \(entry.name)")
                    }
                }
            }
            .frame(height: 320)
            Text("Being listed doesn't mean it works well on Wine.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } buttons: {
            Button("Install Something Else…") {
                if let url = Panels.chooseInstaller() { model.sheet = .install(url) }
            }
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
    }

    private func label(_ entry: CatalogEntry) -> String {
        if case .page = entry.source { return "Website" }
        return "Install"
    }
}

/// What's in a bottle: a note to yourself and the installed Windows programs.
struct BottleDetailsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle
    @State private var notes = ""
    @State private var apps: [InstalledApp] = []
    @State private var status = "Reading the list…"

    var body: some View {
        SheetFrame(title: "\(bottle.name) Details", width: 520) {
            Text("\(bottle.windowsVersion.title) · \(bottle.graphics.title)")
                .foregroundStyle(.secondary)
            TextField("Notes about this bottle", text: $notes)
            Text("Installed programs").font(.headline)
            List {
                ForEach(apps) { app in
                    HStack {
                        Text(app.name)
                        Spacer()
                        Button("Uninstall") { uninstall(app) }
                            .accessibilityLabel("Uninstall \(app.name)")
                    }
                }
            }
            .frame(height: 240)
            Text(status).font(.caption).foregroundStyle(.secondary)
        } buttons: {
            Button("Done") {
                if var changed = model.bottles.first(where: { $0.id == bottle.id }), changed.notes != notes {
                    changed.notes = notes
                    model.update(changed)
                }
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .onAppear { notes = bottle.notes }
        .task { await load() }
    }

    private func load() async {
        do {
            apps = try await model.runner(for: bottle).installedApps()
            status = apps.isEmpty ? "Windows doesn't list any installed programs here." : ""
        } catch {
            status = error.localizedDescription
        }
    }

    private func uninstall(_ app: InstalledApp) {
        status = "Uninstalling \(app.name). Follow its window if one opens."
        Task {
            do {
                try await model.runner(for: bottle).uninstall(app)
                await load()
                model.reloadPrograms()
            } catch {
                status = error.localizedDescription
            }
        }
    }
}

struct RenameItemSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: LibraryEntry
    @State private var name = ""

    var body: some View {
        SheetFrame(title: "Rename in Launcher") {
            TextField("Name", text: $name)
                .onSubmit(save)
            Text("Only the launcher's label changes. Leave it empty to use the original name.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } buttons: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Save", action: save)
                .keyboardShortcut(.defaultAction)
        }
        .onAppear { name = item.name }
    }

    private func save() {
        dismiss()
        model.rename(item, to: name)
    }
}

/// Decanter ▸ Settings.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 12) {
            Toggle("Create Mac shortcuts for newly installed programs", isOn: $model.autoShortcuts)
            Toggle("Open Game Mode when Decanter starts", isOn: $model.startInGameMode)
            Toggle("Show games from the Mac version of Steam", isOn: $model.includeMacSteam)
            Toggle("Download Steam's box art", isOn: $model.downloadCovers)
            Divider()
            Button("Remove Downloaded Installers") { model.clearDownloads() }
            Button("Show Decanter's Folder") { NSWorkspace.shared.open(model.paths.root) }
        }
        .padding(20)
        .frame(width: 420)
    }
}
