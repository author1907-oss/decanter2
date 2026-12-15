import SwiftUI

/// The guided installer: choose where it goes, then install.
struct InstallSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let installer: URL

    @State private var createNew = true
    @State private var bottleID: UUID?
    @State private var name = ""
    @State private var windows = WindowsVersion.win11
    @State private var graphics = GraphicsBackend.auto
    @State private var portable = false

    var body: some View {
        SheetFrame(title: "Install a Windows Application") {
            Label(installer.lastPathComponent, systemImage: "doc.badge.gearshape")
                .lineLimit(1)
                .truncationMode(.middle)

            if !model.bottles.isEmpty {
                Picker("Install into", selection: $createNew) {
                    Text("A new bottle").tag(true)
                    Text("An existing bottle").tag(false)
                }
                .pickerStyle(.radioGroup)
            }

            if createNew {
                TextField("Bottle name", text: $name)
                BottleOptions(windows: $windows, graphics: $graphics)
            } else {
                Picker("Bottle", selection: $bottleID) {
                    ForEach(model.bottles) { Text($0.name).tag(Optional($0.id)) }
                }
                Toggle("This program needs no installing — just add it to the bottle", isOn: $portable)
                    .disabled(installer.pathExtension.lowercased() == "msi")
            }

            if installer.lastPathComponent.lowercased() == "steamsetup.exe" {
                Text("For Steam, download the CrossOver engine in Setup first. If the window is black, turn on the Steam display fix in the bottle's settings.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Only install software you trust. A bottle keeps Windows files separate, but it isn't a security sandbox.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(!createNew && portable ? "Add" : "Install", action: confirm)
                .keyboardShortcut(.defaultAction)
                .disabled(createNew ? name.trimmingCharacters(in: .whitespaces).isEmpty : bottleID == nil)
        }
        .onAppear {
            createNew = model.bottles.isEmpty
            bottleID = model.selectedID ?? model.bottles.first?.id
            var suggestion = installer.deletingPathExtension().lastPathComponent
            for word in ["setup", "installer", "install", "_x64", "-x64", "win64"] {
                suggestion = suggestion.replacingOccurrences(of: word, with: "", options: .caseInsensitive)
            }
            suggestion = suggestion.trimmingCharacters(in: CharacterSet(charactersIn: " -_."))
            name = suggestion.isEmpty ? "My Bottle" : String(suggestion.prefix(50))
        }
    }

    private func confirm() {
        if createNew {
            do { _ = try model.store.validate(name: name) } catch {
                model.errorMessage = error.localizedDescription
                return
            }
            dismiss()
            model.install(installer, into: nil, or: .init(name: name, windows: windows, graphics: graphics))
        } else if let bottle = model.bottles.first(where: { $0.id == bottleID }) {
            dismiss()
            if portable {
                model.selectedID = bottle.id
                model.pin(installer, in: bottle)
            } else {
                model.install(installer, into: bottle, or: nil)
            }
        }
    }
}
