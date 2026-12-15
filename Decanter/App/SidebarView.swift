import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Binding var deleting: Bottle?

    var body: some View {
        @Bindable var model = model

        List(selection: $model.choice) {
            Label("Home", systemImage: "house")
                .tag(SidebarChoice.home)
            Section("Bottles") {
                ForEach(model.bottles) { bottle in
                    Label {
                        VStack(alignment: .leading) {
                            Text(bottle.name).lineLimit(1)
                            Text(bottle.windowsVersion.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: model.installingIn.contains(bottle.id) ? "arrow.down.circle" : "shippingbox")
                    }
                    .tag(SidebarChoice.bottle(bottle.id))
                    .contextMenu {
                        Button("Rename…") { model.sheet = .rename(bottle) }
                        Button("Duplicate…") { model.sheet = .duplicate(bottle) }
                        Button("Archive…") {
                            if let url = Panels.saveArchive(named: bottle.name) { model.export(bottle, to: url) }
                        }
                        Button("Settings…") { model.sheet = .settings(bottle) }
                        Divider()
                        Button("Delete…", role: .destructive) { deleting = bottle }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
            Button { openWindow(id: "gamemode") } label: { Label("Game Mode", systemImage: "gamecontroller.fill") }
                .buttonStyle(.borderedProminent)
            HStack {
                Button { model.sheet = .newBottle } label: { Label("New Bottle", systemImage: "plus") }
                Spacer()
                Button { model.sheet = .setup } label: {
                    Image(systemName: model.status.isReady ? "gearshape" : "exclamationmark.triangle.fill")
                }
                .help("Setup")
                .accessibilityLabel("Setup")
            }
            .buttonStyle(.borderless)
            }
            .padding(10)
        }
    }
}
