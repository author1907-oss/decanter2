import SwiftUI
import AppKit

struct RunCommandSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle
    @State private var command = ""
    @State private var channels = ""
    @State private var writeLog = false

    private var arguments: [String] { Shell.tokenize(command) }

    /// The program named first, if it is a file that can be kept as a launcher.
    private var programFile: URL? {
        guard let first = arguments.first else { return nil }
        let url = first.hasPrefix("/") ? URL(fileURLWithPath: first)
                                       : WindowsPath.resolve(first, prefix: model.paths.prefix(for: bottle))
        guard let url, ["exe", "bat", "lnk"].contains(url.pathExtension.lowercased()),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    var body: some View {
        SheetFrame(title: "Run Command in \(bottle.name)", width: 500) {
            HStack {
                TextField("notepad, regedit, or C:\\path\\to\\program.exe", text: $command)
                    .font(.body.monospaced())
                    .onSubmit(run)
                Button("Browse…") {
                    if let url = Panels.chooseProgram() { command = "\"\(url.path)\"" }
                }
            }
            Toggle("Write a log", isOn: $writeLog)
            if writeLog {
                TextField("Wine logging channels, such as +seh,+loaddll", text: $channels)
                    .font(.body.monospaced())
            }
        } buttons: {
            Button("Save as Launcher") {
                guard let file = programFile else { return }
                let rest = arguments.dropFirst().map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
                dismiss()
                model.saveLauncher(program: file, arguments: rest, in: bottle)
            }
            .disabled(programFile == nil)
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Run", action: run)
                .keyboardShortcut(.defaultAction)
                .disabled(arguments.isEmpty)
        }
    }

    private func run() {
        let words = arguments
        if words.isEmpty { return }
        if writeLog && !WineRunner.isValidDebugChannels(channels) {
            model.errorMessage = "Those logging channels aren't valid."
            return
        }
        dismiss()
        if writeLog { model.runWithLog(words, channels: channels, in: bottle) } else { model.tool(words, in: bottle) }
    }
}

struct DependenciesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle

    private var categories: [String] {
        var seen: [String] = []
        for item in Dependency.catalog where !seen.contains(item.category) { seen.append(item.category) }
        return seen
    }

    var body: some View {
        SheetFrame(title: "Add Components to \(bottle.name)", width: 520) {
            Text("Installing a component may close programs running in this bottle.")
                .font(.callout)
                .foregroundStyle(.secondary)
            List {
                ForEach(categories, id: \.self) { category in
                    Section(category) {
                        ForEach(Dependency.catalog.filter { $0.category == category }) { item in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(item.title)
                                    Text(item.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Install") {
                                    dismiss()
                                    model.install(item, in: bottle)
                                }
                                .accessibilityLabel("Install \(item.title)")
                            }
                        }
                    }
                }
            }
            .frame(height: 360)
        } buttons: {
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
    }
}

struct LogSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle
    @State private var text = ""

    var body: some View {
        SheetFrame(title: "\(bottle.name) Log", width: 640) {
            ScrollView {
                Text(text.isEmpty ? "Nothing has been logged yet." : text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .defaultScrollAnchor(.bottom)
            .frame(height: 340)
            .background(.quaternary.opacity(0.5))
        } buttons: {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([model.paths.log(for: bottle)])
            }
            Button("Reload") { load() }
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .onAppear(perform: load)
    }

    private func load() {
        text = LogFile.tail(model.paths.log(for: bottle), bytes: 60_000)
    }
}

struct LaunchOptionsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bottle: Bottle
    let program: Program
    @State private var arguments = ""
    @State private var environment = ""

    private var rejected: [String] { LaunchOptions.parse(environment: environment).rejected }

    var body: some View {
        SheetFrame(title: "Launch Options for \(program.name)", width: 480) {
            Text("Arguments").font(.headline)
            TextField("-windowed -dx11", text: $arguments)
                .font(.body.monospaced())
            Text("Environment variables").font(.headline)
            TextField("NAME=value OTHER=value", text: $environment)
                .font(.body.monospaced())
            if !rejected.isEmpty {
                Text("Not in NAME=value form: \(rejected.joined(separator: " "))")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } buttons: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Save") {
                dismiss()
                model.setLaunchOptions(LaunchOptions(arguments: arguments, environment: environment),
                                       for: program, in: bottle)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!rejected.isEmpty)
        }
        .onAppear {
            arguments = bottle.launchOptions[program.id]?.arguments ?? ""
            environment = bottle.launchOptions[program.id]?.environment ?? ""
        }
    }
}
