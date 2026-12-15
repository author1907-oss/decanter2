import SwiftUI
import AppKit

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var deleting: Bottle?

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            SidebarView(deleting: $deleting)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } detail: {
            if model.showingHome {
                HomeView()
            } else if let bottle = model.selected {
                BottleView(bottle: bottle)
            } else {
                WelcomeView()
            }
        }
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .newBottle: NameBottleSheet(mode: .new)
            case .rename(let bottle): NameBottleSheet(mode: .rename(bottle))
            case .duplicate(let bottle): NameBottleSheet(mode: .duplicate(bottle))
            case .settings(let bottle): BottleSettingsSheet(bottle: bottle)
            case .install(let url): InstallSheet(installer: url)
            case .runCommand(let bottle): RunCommandSheet(bottle: bottle)
            case .launchOptions(let bottle, let program): LaunchOptionsSheet(bottle: bottle, program: program)
            case .fixGame(let bottle, let program, let folder):
                FixGameSheet(bottle: bottle, program: program, folder: folder)
            case .dependencies(let bottle): DependenciesSheet(bottle: bottle)
            case .log(let bottle): LogSheet(bottle: bottle)
            case .setup: SetupSheet()
            case .catalog: CatalogSheet()
            case .details(let bottle): BottleDetailsSheet(bottle: bottle)
            case .renameItem(let item): RenameItemSheet(item: item)
            }
        }
        .overlay {
            if let activity = model.activity { ActivityPanel(activity: activity) }
        }
        .overlay(alignment: .bottom) {
            if let notice = model.notice { NoticeBar(text: notice) }
        }
        .alert("Something went wrong",
               isPresented: Binding(get: { model.errorMessage != nil && model.sheet == nil
                    && !(model.gameModeOpen && NSApplication.shared.keyWindow?.title == "Game Mode") },
                                    set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { bottle in
            Button("Delete Bottle", role: .destructive) { model.delete(bottle) }
        } message: { _ in
            Text("Every program, saved game and file inside this bottle will be removed. This can't be undone.")
        }
        .task {
            await model.refreshStatus()
            let firstTime = !model.started
            model.started = true
            if !model.status.isReady && model.sheet == nil { model.sheet = .setup }
            else if firstTime && model.startInGameMode { openWindow(id: "gamemode") }
        }
    }
}

struct ActivityPanel: View {
    let activity: Activity

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                if let progress = activity.progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView()
                }
                Text(activity.title).font(.headline)
                if !activity.detail.isEmpty {
                    Text(activity.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(24)
            .frame(width: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .shadow(radius: 20)
        }
    }
}

struct NoticeBar: View {
    @Environment(AppModel.self) private var model
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .shadow(radius: 6)
            .padding()
            .onTapGesture { model.notice = nil }
            .task(id: text) {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { model.notice = nil }
            }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Run Windows software on your Mac", systemImage: "wineglass")
        } description: {
            Text("A bottle is a separate Windows environment. Pick an installer and Decanter sets one up for you.")
        } actions: {
            Button("Install a Windows Application…") {
                if let url = Panels.chooseInstaller() { model.sheet = .install(url) }
            }
            .buttonStyle(.borderedProminent)
            Button("New Empty Bottle…") { model.sheet = .newBottle }
        }
    }
}
