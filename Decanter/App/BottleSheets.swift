import SwiftUI

/// Common frame for the app's sheets: title, content, buttons.
struct SheetFrame<Content: View, Buttons: View>: View {
    @Environment(AppModel.self) private var model
    let title: String
    var width: CGFloat = 440
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title3.bold())
            content
            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { model.errorMessage = nil }
            }
            HStack {
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: width)
        .onDisappear { model.errorMessage = nil }
    }
}

struct BottleOptions: View {
    @Environment(AppModel.self) private var model
    @Binding var windows: WindowsVersion
    @Binding var graphics: GraphicsBackend

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Windows version", selection: $windows) {
                ForEach(WindowsVersion.allCases) { Text($0.title).tag($0) }
            }
            Picker("Graphics", selection: $graphics) {
                ForEach(GraphicsBackend.allCases) { Text($0.title).tag($0) }
            }
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: String {
        switch graphics {
        case .auto:
            return "Uses D3DMetal when it and the CrossOver engine are downloaded, otherwise DXMT or Wine's own graphics."
        case .wined3d:
            return "Best choice for ordinary apps and older games."
        case .dxvk:
            return model.status.dxvk ? "Often faster for DirectX 10 and 11 games. Not every game works."
                                     : "Download DXVK in Setup first."
        case .dxmt:
            return model.status.dxmt ? "Draws DirectX 10 and 11 with Metal. Needs the CrossOver engine or the newest Wine. Try it if a game is slow or glitchy."
                                     : "Download DXMT and the newest Wine in Setup first."
        case .d3dmetal:
            return model.status.hasGPTK ? "Apple's translation layer, for DirectX 11 and 12 games. Works best with the CrossOver engine downloaded too."
                                        : "Download the Game Porting Toolkit in Setup first."
        }
    }
}

struct NameBottleSheet: View {
    enum Mode {
        case new
        case rename(Bottle)
        case duplicate(Bottle)
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    @State private var name = ""
    @State private var windows = WindowsVersion.win11
    @State private var graphics = GraphicsBackend.auto

    private var title: String {
        switch mode {
        case .new: return "New Bottle"
        case .rename: return "Rename Bottle"
        case .duplicate: return "Duplicate Bottle"
        }
    }

    private var isNew: Bool {
        if case .new = mode { return true }
        return false
    }

    var body: some View {
        SheetFrame(title: title) {
            TextField("Name", text: $name)
                .onSubmit(confirm)
            if isNew { BottleOptions(windows: $windows, graphics: $graphics) }
        } buttons: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(isNew ? "Create" : "OK", action: confirm)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear {
            switch mode {
            case .new: name = ""
            case .rename(let bottle): name = bottle.name
            case .duplicate(let bottle): name = "\(bottle.name) copy"
            }
        }
    }

    private func confirm() {
        let excluded: UUID?
        if case .rename(let bottle) = mode { excluded = bottle.id } else { excluded = nil }
        // Check the name while the sheet is still open so it can be corrected.
        do { _ = try model.store.validate(name: name, excluding: excluded) } catch {
            model.errorMessage = error.localizedDescription
            return
        }
        dismiss()
        switch mode {
        case .new: model.createBottle(name: name, windows: windows, graphics: graphics)
        case .rename(let bottle): model.rename(bottle, to: name)
        case .duplicate(let bottle): model.duplicate(bottle, as: name)
        }
    }
}

struct BottleSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Bottle
    private let original: Bottle

    init(bottle: Bottle) {
        original = bottle
        _draft = State(initialValue: bottle)
    }

    var body: some View {
        SheetFrame(title: "\(original.name) Settings") {
            BottleOptions(windows: $draft.windowsVersion, graphics: $draft.graphics)
            if draft.graphics != original.graphics && (draft.graphics == .d3dmetal || original.graphics == .d3dmetal) {
                Label("Switching to or from D3DMetal changes which Wine runs this bottle and can break it. Duplicate the bottle first.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Toggle("Show performance overlay", isOn: $draft.showHUD)
            Toggle("High-resolution (Retina) mode", isOn: $draft.retina)
            Toggle("Advertise AVX to games (macOS 15 or later)", isOn: $draft.advertiseAVX)
            if draft.graphics == .d3dmetal || model.status.hasCrossOver {
                Toggle("MSync (usually faster)", isOn: $draft.msync)
            }
            Toggle("Fix a controller that isn't detected (turns off HIDRAW)", isOn: $draft.disableHidraw)
            if model.hasSteam || original.steamFix {
                Divider()
                Toggle("Steam display fix (experimental)", isOn: $draft.steamFix)
                Text("Try this if Steam's window is black. It swaps one of Steam's web view files for a small wrapper that draws without the graphics card, in a single process, which also weakens the protection around web pages inside Steam. Steam's terms may not allow changing its files. Turning this off puts the original back.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Applying closes anything running in this bottle.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } buttons: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Apply") {
                dismiss()
                model.apply(settings: draft)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(draft == original)
        }
    }
}
