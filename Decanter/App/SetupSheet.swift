import SwiftUI
import AppKit

struct SetupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingGPTK = false

    var body: some View {
        @Bindable var model = model
        let status = model.status

        SheetFrame(title: "Setup", width: 560) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if SystemCheck.isAppleSilicon {
                        row("Rosetta", done: status.rosetta,
                            note: SystemCheck.macOSMajor >= 27
                                ? "Needed to run Wine. Apple plans to limit Rosetta after macOS 27, so this app may stop working on macOS 28."
                                : "Needed to run Wine on Apple Silicon.") {
                            Button("Install") { model.installRosetta() }
                        }
                    }
                    row("CrossOver engine (recommended)", done: status.hasCrossOver,
                        note: "Wine built from CrossOver 26.3's published source code. About 220 MB, built by an independent developer on GitHub (diacunap), not by CodeWeavers. Decanter only accepts the exact file it was set up with.") {
                        Button("Download") { model.download(.crossover) }
                    }
                    row("Standard Wine", done: status.engines.contains { $0.kind == .wine },
                        note: "The engine that runs Windows programs. A few hundred MB, from the Gcenx project on GitHub.") {
                        Button("Download") { model.download(.wineStable) }
                        Button("Newest") { model.download(.wineStaging) }
                    }
                    if status.engines.filter({ $0.kind == .wine || $0.kind == .crossover }).count > 1 {
                        Picker("Use this Wine", selection: $model.preferredWine) {
                            ForEach(status.engines.filter { $0.kind == .wine || $0.kind == .crossover }) { Text($0.id).tag(Optional($0.id)) }
                        }
                    }
                    Divider()
                    Text("Optional").font(.headline)
                    row("winetricks and cabextract", done: status.winetricks && status.cabextract,
                        note: status.brew ? "Needed for most items under Components."
                                          : "Needed for most items under Components. Install Homebrew with its .pkg installer, then come back.") {
                        if status.brew {
                            Button("Install") { model.installHomebrewTools() }
                        } else {
                            Button("Get Homebrew") {
                                NSWorkspace.shared.open(URL(string: "https://github.com/Homebrew/brew/releases/latest")!)
                            }
                            Button("Check Again") { Task { await model.refreshStatus() } }
                        }
                    }
                    row("DXMT", done: status.dxmt, note: "Metal graphics for DirectX 10 and 11. Needs the CrossOver engine or the “Newest” Wine above.") {
                        Button("Download") { model.download(.dxmt) }
                    }
                    row("DXVK", done: status.dxvk, note: "Graphics layer for some DirectX 10 and 11 games.") {
                        Button("Download") { model.download(.dxvk) }
                    }
                    row("D3DMetal (Game Porting Toolkit)", done: status.hasGPTK,
                        note: "For DirectX 11 and 12 games, used together with the CrossOver engine. Apple Silicon only; Apple's license applies.") {
                        Button("Download…") { confirmingGPTK = true }
                            .disabled(!SystemCheck.isAppleSilicon)
                    }
                    Divider()
                    Toggle("Create Mac shortcuts for newly installed programs", isOn: $model.autoShortcuts)
                }
                .padding(.trailing, 8)
            }
            .frame(height: 380)
        } buttons: {
            Button(status.isReady ? "Done" : "Later") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .task { await model.refreshStatus() }
        .confirmationDialog("Download Apple's Game Porting Toolkit?", isPresented: $confirmingGPTK) {
            Button("I Accept Apple's License, Download") { model.download(.gptk) }
            Button("Read the License First") {
                NSWorkspace.shared.open(URL(string: "https://github.com/Gcenx/game-porting-toolkit")!)
            }
        } message: {
            Text("D3DMetal is Apple's software, offered under Apple's license for the toolkit. Decanter doesn't include it.")
        }
    }

    private func row<Actions: View>(_ title: String, done: Bool, note: String,
                                    @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
                .accessibilityLabel(done ? "Installed" : "Not installed")
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            actions()
        }
    }
}
