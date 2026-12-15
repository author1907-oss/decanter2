import SwiftUI
import AppKit

/// A tile's picture: box art if there is any, otherwise the program's icon on a coloured card.
struct CoverArt: View {
    @Environment(AppModel.self) private var model
    let item: LibraryEntry

    /// Scrolling redraws tiles constantly; don't reread pictures from disk each time.
    @MainActor private static let pictures = NSCache<NSURL, NSImage>()

    private func picture(_ url: URL) -> NSImage? {
        if let cached = Self.pictures.object(forKey: url as NSURL) { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        Self.pictures.setObject(image, forKey: url as NSURL)
        return image
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [tint.opacity(0.75), tint.opacity(0.25)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let cover = item.cover, let image = picture(cover) {
                GeometryReader { space in
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: space.size.width, height: space.size.height)
                        .clipped()
                }
            } else {
                VStack(spacing: 10) {
                    icon.frame(width: 72, height: 72)
                    Text(item.name)
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
                .padding(10)
            }
        }
    }

    /// The same name always gets the same colour.
    private var tint: Color {
        let sum = item.name.unicodeScalars.reduce(0) { ($0 &+ Int($1.value) &* 31) % 360 }
        return Color(hue: Double(sum) / 360, saturation: 0.55, brightness: 0.6)
    }

    @ViewBuilder private var icon: some View {
        if let data = model.itemIcons[item.id], let image = NSImage(data: data) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
        } else if case .macApp(let url) = item.source {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
        } else {
            Image(systemName: "gamecontroller.fill").resizable().scaledToFit().foregroundStyle(Color.white)
        }
    }
}

extension LibraryEntry {
    var isMacApp: Bool {
        if case .macApp = source { return true }
        return false
    }

    var kindText: String {
        switch source {
        case .windows: return "Windows"
        case .macApp: return "Mac"
        case .steam(_, let bottle): return bottle == nil ? "Mac · Steam" : "Windows · Steam"
        }
    }
}

/// The right-click actions shared by the Home screen and Game Mode.
struct LibraryItemMenu: View {
    @Environment(AppModel.self) private var model
    let item: LibraryEntry
    /// What's on screen now, so "Move Left" means what the user sees.
    let visible: [LibraryEntry]
    var canMove = true

    var body: some View {
        Button("Play") { model.launch(item) }
        Button(item.isFavorite ? "Remove from Favorites" : "Add to Favorites") { model.toggleFavorite(item.id) }
        if canMove {
            Button("Move Left") { model.shift(item.id, by: -1, visible: visible) }
            Button("Move Right") { model.shift(item.id, by: 1, visible: visible) }
        }
        Divider()
        if model.canMakeShortcut(item) {
            if !item.isMacApp {
                Button("Create Mac Shortcut") { model.makeShortcut(for: item, onDesktop: false) }
            }
            Button("Add Shortcut to Desktop") { model.makeShortcut(for: item, onDesktop: true) }
        }
        if item.isWindows {
            Button("Fix Game…") { model.openFixGame(for: item) }
        }
        Button("Rename…") { model.sheet = .renameItem(item) }
        Button("Choose Picture…") { model.chooseCover(for: item) }
        if model.library.covers[item.id] != nil {
            Button("Use Default Picture") { model.resetCover(for: item) }
        }
        if case .macApp(let url) = item.source {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        Divider()
        Button(item.isHidden ? "Show in Home" : "Hide from Home") { model.setHidden(!item.isHidden, item.id) }
        if case .macApp = item.source {
            Button("Remove from Launcher") { model.removeFromLauncher(item) }
        }
    }
}

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var search = ""
    @State private var showHidden = false

    private var shown: [LibraryEntry] {
        model.items.filter { item in
            (showHidden || !item.isHidden) && (search.isEmpty || item.name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        ScrollView {
            if model.items.isEmpty {
                ContentUnavailableView {
                    Label("Your games and apps will appear here", systemImage: "square.grid.2x2")
                } description: {
                    Text("Add Mac apps, install Windows programs, or get Steam. You can also drag apps onto this window.")
                } actions: {
                    Button("Add Mac Apps…") { add() }
                    Button("Find My Mac Games") { model.findMacGames() }
                    Button("Install Windows Software…") { model.sheet = .catalog }
                }
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    let favorites = shown.filter(\.isFavorite)
                    if !favorites.isEmpty { section("Favorites", favorites) }
                    section("All", shown)
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Dropped .app files join the launcher; dropped Windows installers open the installer.
        .dropDestination(for: URL.self) { urls, _ in
            let apps = urls.filter { $0.pathExtension.lowercased() == "app" }
            if !apps.isEmpty {
                model.addMacApps(apps)
                return true
            }
            guard let file = urls.first(where: { ["exe", "msi", "bat"].contains($0.pathExtension.lowercased()) }) else { return false }
            model.sheet = .install(file)
            return true
        }
        .navigationTitle("Home")
        .searchable(text: $search, prompt: "Search games and apps")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { openWindow(id: "gamemode") } label: {
                    Label("Game Mode", systemImage: "gamecontroller")
                }
                .help("Open the full-screen launcher (⇧⌘G)")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Mac Apps…") { add() }
                    Button("Find My Mac Games") { model.findMacGames() }
                    Button("Install Windows Software…") { model.sheet = .catalog }
                    Divider()
                    Button(showHidden ? "Don't Show Hidden Items" : "Show Hidden Items") { showHidden.toggle() }
                    Button("Refresh") { model.reloadPrograms() }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
    }

    private func add() {
        let urls = Panels.chooseMacApps()
        if !urls.isEmpty { model.addMacApps(urls) }
    }

    private func section(_ title: String, _ items: [LibraryEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title2.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 16)], spacing: 18) {
                ForEach(items) { item in
                    HomeTile(item: item, visible: items)
                }
            }
        }
    }
}

struct HomeTile: View {
    @Environment(AppModel.self) private var model
    let item: LibraryEntry
    let visible: [LibraryEntry]
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverArt(item: item)
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(hovering ? Color.accentColor : Color.clear, lineWidth: 3)
                }
            Text(item.name).font(.callout).lineLimit(1)
            Text(item.kindText).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        // A tap gesture rather than a button, so the tile can also be dragged.
        .onTapGesture { model.launch(item) }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.launch(item) }
        .opacity(item.isHidden ? 0.45 : 1)
        .onHover { hovering = $0 }
        .contextMenu { LibraryItemMenu(item: item, visible: visible) }
        // Drag a tile onto another to move it there.
        .draggable(item.id)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            model.move(id, onto: item.id)
            return true
        }
        .accessibilityLabel("\(item.name), \(item.kindText)")
    }
}
