import Foundation

public enum LauncherTab: String, CaseIterable, Identifiable, Sendable {
    case recent, favorites, all, windows, mac
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .recent: return "Recent"
        case .favorites: return "Favorites"
        case .all: return "All"
        case .windows: return "Windows"
        case .mac: return "Mac"
        }
    }

    /// `items` must already be in the user's own order.
    public func filter(_ items: [LibraryEntry]) -> [LibraryEntry] {
        let visible = items.filter { !$0.isHidden }
        switch self {
        case .recent:
            return visible.filter { $0.lastPlayed != nil }
                .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
        case .favorites: return visible.filter(\.isFavorite)
        case .all: return visible
        case .windows: return visible.filter(\.isWindows)
        case .mac: return visible.filter { !$0.isWindows }
        }
    }
}

public enum LauncherInput: Sendable {
    case left, right, up, down, previousTab, nextTab, select, back, favorite, move, layout
}

public enum LauncherAction: Equatable, Sendable {
    case none, exit
    case launch(String)
    case toggleFavorite(String)
    case shift(String, by: Int)
}

/// Where the big-screen launcher's highlight is, driven by a controller or the keyboard.
public struct LauncherState: Equatable, Sendable {
    public var tab = LauncherTab.all
    public var index = 0
    public var isGrid = false
    /// While true, left and right carry the highlighted tile along.
    public var isMoving = false

    public init() {}

    public mutating func clamp(count: Int) {
        index = max(0, min(index, count - 1))
        if count == 0 { isMoving = false }
    }

    public mutating func handle(_ input: LauncherInput, ids: [String], columns: Int) -> LauncherAction {
        clamp(count: ids.count)
        let current = ids.indices.contains(index) ? ids[index] : nil
        let row = isGrid ? max(1, columns) : 0

        func go(_ offset: Int) -> LauncherAction {
            let target = max(0, min(index + offset, ids.count - 1))
            let distance = target - index
            guard distance != 0 else { return .none }
            index = target
            if isMoving, let current { return .shift(current, by: distance) }
            return .none
        }

        switch input {
        case .left: return go(-1)
        case .right: return go(1)
        case .up: return row > 0 && index >= row ? go(-row) : .none
        case .down: return row > 0 && ids.count > 0 && index / row < (ids.count - 1) / row ? go(row) : .none
        case .previousTab, .nextTab:
            let tabs = LauncherTab.allCases
            let step = input == .nextTab ? 1 : tabs.count - 1
            tab = tabs[((tabs.firstIndex(of: tab) ?? 0) + step) % tabs.count]
            index = 0
            isMoving = false
            return .none
        case .select:
            if isMoving { isMoving = false; return .none }
            return current.map { .launch($0) } ?? .none
        case .back:
            if isMoving { isMoving = false; return .none }
            return .exit
        case .favorite:
            return current.map { .toggleFavorite($0) } ?? .none
        case .move:
            // "Recent" is ordered by time, so there is nothing to rearrange there.
            if tab != .recent && current != nil { isMoving.toggle() }
            return .none
        case .layout:
            isGrid.toggle()
            return .none
        }
    }
}
