import SwiftUI
import AppKit

/// For a game that starts but draws wrongly, closes by itself or complains about missing files.
struct FixGameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle
    let program: Program
    let folder: URL?

    @State private var options = LaunchOptions()
    /// What the game used before a guided test began.
    @State private var before: GraphicsBackend?
    @State private var queue: [GraphicsBackend] = []
    @State private var current: GraphicsBackend?
    @State private var triedAll = false

    private var candidates: [GraphicsBackend] {
        GameFixes.graphicsCandidates(d3dmetal: model.status.hasGPTK,
                                     dxmt: model.status.dxmt && model.status.hasWine,
                                     dxvk: model.status.dxvk)
    }

    private var rejected: [String] {
        LaunchOptions.parse(environment: options.environment).rejected
            + LaunchOptions.cleanDLLOverrides(options.dllOverrides).rejected
    }

    private var isSteamGame: Bool { program.id.hasPrefix("steam-app-") }

    var body: some View {
        SheetFrame(title: "Fix \(program.name)", width: 580) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let note = GameFixes.note(forGameNamed: program.name) {
                        Label(note, systemImage: "info.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    presetSection
                    guidedTest
                    Divider()
                    unrealVideoSection
                    Divider()
                    graphicsPicker
                    recipes
                    Divider()
                    soundSection
                    Divider()
                    fields
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 460)
        } buttons: {
            if let folder, FileManager.default.fileExists(atPath: folder.path) {
                Button("Open Game Folder") { NSWorkspace.shared.open(folder) }
            }
            Button("View Log") {
                dismiss()
                model.sheet = .log(bottle)
            }
            Button("Reset") { reset() }
            Spacer()
            Button("Cancel", role: .cancel) { cancel() }
                .keyboardShortcut(.cancelAction)
            Button("Save") { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(!rejected.isEmpty || current != nil)
        }
        .onAppear { options = bottle.launchOptions[program.id] ?? LaunchOptions() }
    }

    // MARK: - Parts

    @ViewBuilder private var guidedTest: some View {
        Text("Find the graphics mode that works").font(.headline)
        if let current {
            Text("Trying \(current.title). A game window should open. If it looks right, keep it; if not, try the next one.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("It Looks Right") { keep(current) }
                    .buttonStyle(.borderedProminent)
                Button(queue.isEmpty ? "Still Wrong — Finish" : "Still Wrong — Try Next") { advance() }
                Button("Stop") { stop() }
            }
        } else {
            Text("Decanter starts the game once with each graphics mode that is set up, and you keep the first one that looks right. It stops everything running in this bottle each time.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if triedAll {
                Label("None of them looked right. Try the options below, or check the log.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
            }
            HStack {
                Button("Start Guided Test") { begin() }
                Text("Modes to try: " + candidates.map(\.title).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var presetSection: some View {
        if let preset = GameFixes.preset(forGameNamed: program.name) {
            VStack(alignment: .leading, spacing: 8) {
                Text(preset.title).font(.headline)
                Text(preset.why)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(preset.steps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). \(step)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if preset.recipe.graphics == .dxvk && !model.status.dxvk {
                    Label("DXVK isn't downloaded yet. Get it from Setup first.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                }
                Button("Apply This Preset") {
                    options = preset.recipe.applied(to: options)
                    if preset.unrealVideo { model.setUnrealVideoFix(true, for: program, in: bottle, folder: folder) }
                }
                .disabled(current != nil)
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            Divider()
        }
    }

    @ViewBuilder private var unrealVideoSection: some View {
        Text("Missing picture in an Unreal Engine game").font(.headline)
        Text("If a character, the menu background or the cutscenes are missing, pink or black, the game's videos may be coming through empty. This tells the game's video player to use its older output path by writing two lines into its Engine.ini (set to read-only so the game keeps them).")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Apply Video Fix") { model.setUnrealVideoFix(true, for: program, in: bottle, folder: folder) }
            Button("Remove Video Fix") { model.setUnrealVideoFix(false, for: program, in: bottle, folder: folder) }
        }
        .disabled(current != nil)
    }

    @ViewBuilder private var soundSection: some View {
        Text("Choppy or crackling sound").font(.headline)
        Text("Players report that setting the Mac's speaker format to 44,100 Hz fixes choppy audio in CrossOver games. Some prefer 48,000 Hz with 16-bit. Quit the game first, change it, and start the game again.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Button("Open Audio MIDI Setup") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Audio MIDI Setup.app"))
        }
    }

    private var graphicsPicker: some View {
        Picker("Graphics for this game", selection: $options.graphics) {
            Text("Same as the bottle (\(bottle.graphics.title))").tag(GraphicsBackend?.none)
            ForEach(GraphicsBackend.allCases.filter { $0 != .auto }) { backend in
                Text(backend.title).tag(GraphicsBackend?.some(backend))
            }
        }
        .disabled(current != nil)
    }

    @ViewBuilder private var recipes: some View {
        Text("Common fixes").font(.headline)
        ForEach(GameFixes.recipes) { recipe in
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(recipe.title)
                    Text(recipe.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Add") { options = recipe.applied(to: options) }
                    .disabled(current != nil)
            }
        }
    }

    @ViewBuilder private var fields: some View {
        Text("Arguments").font(.headline)
        TextField("-windowed -dx11", text: $options.arguments).font(.body.monospaced())
        Text("Environment variables").font(.headline)
        TextField("NAME=value OTHER=value", text: $options.environment).font(.body.monospaced())
        Text("DLL overrides").font(.headline)
        TextField("msvcp140=n,b;vcruntime140=n,b", text: $options.dllOverrides).font(.body.monospaced())
        if !rejected.isEmpty {
            Text("Can't use: \(rejected.joined(separator: " "))")
                .font(.caption)
                .foregroundStyle(.red)
        }
        if isSteamGame {
            Text("Steam hands its own settings on to the games it starts. After saving, stop everything in the bottle once so Steam starts again with them.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Stop Everything in This Bottle") { model.restartBottle(bottle) }
        }
    }

    // MARK: - Actions

    private func begin() {
        before = options.graphics
        queue = candidates
        triedAll = false
        advance()
    }

    private func advance() {
        guard !queue.isEmpty else {
            current = nil
            triedAll = true
            restoreBefore()
            return
        }
        let next = queue.removeFirst()
        current = next
        model.tryGraphics(next, options: options, program: program, in: bottle)
    }

    private func keep(_ backend: GraphicsBackend) {
        options.graphics = backend
        current = nil
        queue = []
        model.setLaunchOptions(options, for: program, in: bottle)
        model.notice = "Saved \(backend.title) for \(program.name)."
    }

    private func stop() {
        current = nil
        queue = []
        restoreBefore()
    }

    private func restoreBefore() {
        options.graphics = before
        model.setLaunchOptions(options, for: program, in: bottle)
    }

    private func reset() {
        options = LaunchOptions()
    }

    private func cancel() {
        if current != nil { restoreBefore() }
        dismiss()
    }

    private func save() {
        model.setLaunchOptions(options, for: program, in: bottle)
        dismiss()
        model.notice = isSteamGame
            ? "Saved. If Steam is already open in this bottle, stop everything in it once so the changes apply."
            : "Saved the fixes for \(program.name)."
    }
}
