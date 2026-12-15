import SwiftUI
import AppKit

/// The big-screen launcher, for a sofa and a controller as much as a mouse.
struct GameModeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @State private var state = LauncherState()
    @State private var columns = 1
    @State private var controller = ControllerInput()
    @FocusState private var focused: Bool

    private var items: [LibraryEntry] { state.tab.filter(model.items) }
    private var current: LibraryEntry? { items.indices.contains(state.index) ? items[state.index] : nil }

    var body: some View {
        ZStack {
            backdrop
            VStack(spacing: 24) {
                topBar
                if items.isEmpty {
                    Spacer()
                    Text(emptyText)
                        .font(.title2)
                        .foregroundStyle(Color.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                    Spacer()
                } else if state.isGrid {
                    grid
                    details
                } else {
                    Spacer()
                    carousel
                    details
                    Spacer()
                }
                hints
            }
            .padding(32)
            if let text = model.errorMessage ?? model.notice { banner(text) }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: [.down, .repeat]) { press in key(press) }
        .onChange(of: model.items) { state.clamp(count: items.count) }
        .onChange(of: model.sheet?.id) {
            // Sheets live in the main window, so bring it forward when one is asked for.
            if model.sheet != nil { openWindow(id: "main") }
        }
        .onAppear {
            model.gameModeOpen = true
            focused = true
            controller.start { input in
                // Only act when this window is the one in front.
                if NSApplication.shared.keyWindow?.title == "Game Mode" { handle(input) }
            }
        }
        .onDisappear {
            model.gameModeOpen = false
            controller.stop()
        }
        .task {
            // The window has to exist before it can go full screen.
            try? await Task.sleep(for: .milliseconds(300))
            if let window = NSApplication.shared.windows.first(where: { $0.title == "Game Mode" }),
               !window.styleMask.contains(.fullScreen) {
                window.collectionBehavior.insert(.fullScreenPrimary)
                window.toggleFullScreen(nil)
            }
        }
    }

    private var emptyText: String {
        switch state.tab {
        case .recent: return "Things you play show up here."
        case .favorites: return "Press Y on a controller, or F, to add a favorite."
        default: return "Nothing here yet. Add games on the Home screen."
        }
    }

    private var backdrop: some View {
        ZStack {
            Color.black
            if let current {
                CoverArt(item: current)
                    .blur(radius: 60)
                    .opacity(0.45)
            }
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            ForEach(LauncherTab.allCases) { tab in
                Button {
                    state.tab = tab
                    state.index = 0
                    state.isMoving = false
                } label: {
                    Text(tab.title)
                        .font(.title3.bold())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(state.tab == tab ? Color.white.opacity(0.2) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 20))
                }
                .buttonStyle(.plain)
            }
            Spacer()
            TimelineView(.everyMinute) { context in
                Text(context.date, style: .time).font(.title3.monospacedDigit())
            }
            Button { send(.layout) } label: {
                Image(systemName: state.isGrid ? "rectangle.stack" : "square.grid.3x2")
            }
            .accessibilityLabel(state.isGrid ? "Show as row" : "Show as grid")
            Button { dismissWindow(id: "gamemode") } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Leave Game Mode")
        }
        .foregroundStyle(Color.white)
        .buttonStyle(.plain)
    }

    private var carousel: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 28) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        tile(item, index: index, width: 220)
                            .scaleEffect(index == state.index ? 1.12 : 0.92)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 200)
                .padding(.vertical, 30)
            }
            .frame(height: 400)
            .onChange(of: state.index) { scroll(proxy) }
            .onChange(of: state.tab) { scroll(proxy) }
            .onChange(of: items.map(\.id)) { scroll(proxy) }
            .onAppear { scroll(proxy) }
        }
    }

    private var grid: some View {
        GeometryReader { space in
            let count = max(1, Int((space.size.width + 24) / 204))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(180), spacing: 24), count: count), spacing: 28) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            tile(item, index: index, width: 180).id(item.id)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: state.index) { scroll(proxy) }
            }
            .onAppear { columns = count }
            .onChange(of: count) { columns = count }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let id = current?.id else { return }
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
    }

    private func tile(_ item: LibraryEntry, index: Int, width: CGFloat) -> some View {
        let selected = index == state.index
        return CoverArt(item: item)
            .frame(width: width, height: width * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(selected ? (state.isMoving ? Color.orange : Color.white) : Color.clear, lineWidth: 4)
            }
            .shadow(radius: selected ? 24 : 6)
            .contentShape(Rectangle())
            // Click to highlight, click again to play.
            .onTapGesture {
                if selected { send(.select) } else { state.index = index }
            }
            .contextMenu { LibraryItemMenu(item: item, visible: items, canMove: state.tab != .recent) }
            .draggable(item.id)
            .dropDestination(for: String.self) { ids, _ in
                guard state.tab != .recent, let id = ids.first else { return false }
                model.move(id, onto: item.id)
                return true
            }
            .accessibilityLabel(item.name)
    }

    @ViewBuilder private var details: some View {
        if let current {
            VStack(spacing: 8) {
                Text(current.name).font(.largeTitle.bold()).lineLimit(1)
                Text(subtitle(current)).font(.title3).foregroundStyle(Color.white.opacity(0.7))
                HStack(spacing: 14) {
                    Button {
                        state.isMoving = false
                        send(.select)
                    } label: {
                        Label("Play", systemImage: "play.fill").font(.title2.bold()).padding(.horizontal, 24)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    Button { send(.favorite) } label: {
                        Image(systemName: current.isFavorite ? "star.fill" : "star")
                    }
                    .controlSize(.large)
                    .accessibilityLabel("Favorite")
                    if state.tab != .recent {
                        Button(state.isMoving ? "Done Moving" : "Move") { send(.move) }
                            .controlSize(.large)
                    }
                }
            }
            .foregroundStyle(Color.white)
        }
    }

    private func subtitle(_ item: LibraryEntry) -> String {
        var parts = [item.kindText]
        if let id = item.bottleID, let bottle = model.bottles.first(where: { $0.id == id }) { parts.append(bottle.name) }
        if let date = item.lastPlayed {
            parts.append("Played " + date.formatted(date: .abbreviated, time: .omitted))
        }
        return parts.joined(separator: "  ·  ")
    }

    private var hints: some View {
        Text(state.isMoving
             ? "← → move the tile    A / Return: put it down"
             : "A / Return: play    X / M: move    Y / F: favorite    LB RB / [ ]: tabs    Menu / G: grid    B / Esc: leave")
            .font(.callout)
            .foregroundStyle(Color.white.opacity(0.55))
    }

    private func banner(_ text: String) -> some View {
        VStack {
            Spacer()
            Text(text)
                .font(.title3)
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .onTapGesture {
                    model.errorMessage = nil
                    model.notice = nil
                }
                .padding(.bottom, 80)
        }
        .task(id: text) {
            try? await Task.sleep(for: .seconds(6))
            // If another window is in front, its alert stays until it's read.
            if Task.isCancelled || NSApplication.shared.keyWindow?.title != "Game Mode" { return }
            model.errorMessage = nil
            model.notice = nil
        }
    }

    private func send(_ input: LauncherInput) { handle(input) }

    private func handle(_ input: LauncherInput) {
        let visible = items
        switch state.handle(input, ids: visible.map(\.id), columns: columns) {
        case .none: break
        case .exit: dismissWindow(id: "gamemode")
        case .launch(let id):
            if let item = visible.first(where: { $0.id == id }) {
                model.launch(item)
                // It moves to the front of Recent, so the highlight goes with it.
                if state.tab == .recent { state.index = 0 }
            }
        case .toggleFavorite(let id): model.toggleFavorite(id)
        case .shift(let id, let offset):
            // A row up or down is several places, moved one at a time.
            for _ in 0..<abs(offset) { model.shift(id, by: offset.signum(), visible: state.tab.filter(model.items)) }
        }
        state.clamp(count: items.count)
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        let input: LauncherInput
        switch press.key.character {
        case KeyEquivalent.leftArrow.character: input = .left
        case KeyEquivalent.rightArrow.character: input = .right
        case KeyEquivalent.upArrow.character: input = .up
        case KeyEquivalent.downArrow.character: input = .down
        case KeyEquivalent.return.character, KeyEquivalent.space.character: input = .select
        case KeyEquivalent.escape.character: input = .back
        default:
            switch press.characters.lowercased() {
            case "f": input = .favorite
            case "m": input = .move
            case "g": input = .layout
            case "[": input = .previousTab
            case "]": input = .nextTab
            default: return .ignored
            }
        }
        // Holding a key scrolls, but never starts a game twice.
        if press.phase == .repeat && (input == .select || input == .favorite || input == .move) { return .handled }
        handle(input)
        return .handled
    }
}
