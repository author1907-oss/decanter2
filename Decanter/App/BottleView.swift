import SwiftUI
import AppKit

struct BottleView: View {
    @Environment(AppModel.self) private var model
    let bottle: Bottle
    @State private var search = ""
    @State private var dropTargeted = false
    @State private var steamTipDismissed = false

    private var visible: [Program] {
        search.isEmpty ? model.programs : model.programs.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.installingIn.contains(bottle.id) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("An installer is running. Finish it in its own window.")
                    Spacer()
                    Button("I'm Done") { model.stopWaiting(for: bottle) }
                    Button("Force Quit") { model.forceQuit(bottle) }
                }
                .padding(10)
                .background(.quaternary)
            }

            if model.hasSteam && !bottle.steamFix && !steamTipDismissed {
                HStack {
                    Image(systemName: "info.circle")
                    Text("Is Steam's window black? There's an experimental fix in Settings.")
                    Spacer()
                    Button("Settings…") { model.sheet = .settings(bottle) }
                    Button("Not Now") { steamTipDismissed = true }
                }
                .padding(10)
                .background(.quaternary)
            }

            if model.programs.isEmpty {
                ContentUnavailableView {
                    Label("No programs yet", systemImage: "app.dashed")
                } description: {
                    Text("Install something, or drop an .exe or .msi here.")
                } actions: {
                    Button("Install a Windows Application…") { chooseInstaller() }
                        .buttonStyle(.borderedProminent)
                    Button("Add an Existing Program…") {
                        if let url = Panels.chooseProgram() { model.pin(url) }
                    }
                    Button("Install Steam, Epic, GOG…") { model.sheet = .catalog }
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 128), spacing: 16)], spacing: 20) {
                        ForEach(visible) { program in
                            ProgramTile(program: program)
                        }
                    }
                    .padding(20)
                }
                .frame(maxHeight: .infinity)
            }

            Divider()
            quickActions
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3).padding(4)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { ["exe", "msi", "bat"].contains($0.pathExtension.lowercased()) }) else { return false }
            model.sheet = .install(url)
            return true
        } isTargeted: { dropTargeted = $0 }
        .navigationTitle(bottle.name)
        .navigationSubtitle("\(bottle.windowsVersion.title) · \(bottle.graphics.title)")
        .searchable(text: $search, prompt: "Search programs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { chooseInstaller() } label: {
                    Label("Install Application", systemImage: "plus.app")
                }
                .help("Install a Windows application")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add an Existing Program…") {
                        if let url = Panels.chooseProgram() { model.pin(url) }
                    }
                    Button("Install Windows Software…") { model.sheet = .catalog }
                    Button("Show Hidden Programs") { model.unhideAll() }
                        .disabled(bottle.hidden.isEmpty)
                    Button("Refresh") { model.reloadPrograms() }
                    Divider()
                    Button("Uninstall Programs…") { model.tool(["uninstaller"], in: bottle) }
                    Button("Task Manager") { model.tool(["taskmgr"], in: bottle) }
                    Button("Registry Editor") { model.tool(["regedit"], in: bottle) }
                    Button("Game Controllers") { model.tool(["control", "joy.cpl"], in: bottle) }
                    Button("Internet Settings") { model.tool(["control", "inetcpl.cpl"], in: bottle) }
                    Button("Simulate Reboot") { model.reboot(bottle) }
                    Divider()
                    Button("Bottle Details…") { model.sheet = .details(bottle) }
                    Button("Open Shell") { model.openShell(bottle) }
                    Button("Repair Bottle") { model.rebuild(bottle) }
                    Button("Rebuild Mac Shortcuts") { model.rebuildShortcuts(bottle) }
                    Button("View Log…") { model.sheet = .log(bottle) }
                    Button("Force Quit All Programs") { model.forceQuit(bottle) }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
    }

    private var quickActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                action("Run Command", "terminal") { model.sheet = .runCommand(bottle) }
                action("Open C: Drive", "externaldrive") {
                    NSWorkspace.shared.open(model.paths.driveC(for: bottle))
                }
                action("Wine Configuration", "slider.horizontal.3") { model.tool(["winecfg"], in: bottle) }
                action("Control Panel", "switch.2") { model.tool(["control"], in: bottle) }
                action("Components", "puzzlepiece.extension") { model.sheet = .dependencies(bottle) }
                action("Settings", "gearshape") { model.sheet = .settings(bottle) }
            }
            .padding(10)
        }
    }

    private func action(_ title: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
        }
    }

    private func chooseInstaller() {
        if let url = Panels.chooseInstaller() { model.sheet = .install(url) }
    }
}

struct ProgramTile: View {
    @Environment(AppModel.self) private var model
    let program: Program
    @State private var hovering = false

    var body: some View {
        Button { model.launch(program) } label: {
            VStack(spacing: 6) {
                icon.frame(width: 64, height: 64)
                Text(program.name)
                    .font(.callout)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 34, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(hovering ? Color.primary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open \(program.name)")
        .contextMenu {
            Button("Open") { model.launch(program) }
            if model.shortcutIDs.contains(program.id) {
                Button("Remove Mac Shortcut") { model.removeShortcut(program) }
                Button("Show Mac Shortcut in Finder") {
                    if let bottle = model.selected, let app = model.shortcuts.shortcut(for: program, in: bottle) {
                        NSWorkspace.shared.activateFileViewerSelecting([app])
                    }
                }
            } else {
                Button("Create Mac Shortcut") { model.addShortcut(program) }
            }
            Button("Fix Game…") {
                if let bottle = model.selected {
                    model.sheet = .fixGame(bottle, program, program.file.deletingLastPathComponent())
                }
            }
            Button("Launch Options…") {
                if let bottle = model.selected { model.sheet = .launchOptions(bottle, program) }
            }
            Button("Show Windows File in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([program.target ?? program.file])
            }
            Divider()
            Button(program.isPinned ? "Remove from Bottle" : "Hide") { model.hide(program) }
        }
    }

    @ViewBuilder private var icon: some View {
        if let data = model.iconData(for: program), let image = NSImage(data: data) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
        } else {
            Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.secondary)
        }
    }
}
