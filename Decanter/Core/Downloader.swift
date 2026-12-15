import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct GitHubRelease: Decodable, Sendable {
    public struct Asset: Decodable, Sendable {
        public let name: String
        public let browser_download_url: URL
        public let digest: String?
    }
    public let tag_name: String
    public let draft: Bool
    public let assets: [Asset]
}

/// The downloadable pieces the app needs. None of them are bundled with it.
public enum Component: String, CaseIterable, Identifiable, Sendable {
    case crossover, wineStable, wineStaging, gptk, dxvk, dxmt
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .crossover: return "CrossOver engine"
        case .wineStable: return "Wine (stable)"
        case .wineStaging: return "Wine (newest, staging)"
        case .gptk: return "Game Porting Toolkit (D3DMetal)"
        case .dxvk: return "DXVK"
        case .dxmt: return "DXMT"
        }
    }

    public var repository: String {
        switch self {
        case .crossover: return "diacunap/wine-cx-sikarugir"
        case .wineStable, .wineStaging: return "Gcenx/macOS_Wine_builds"
        case .gptk: return "Gcenx/game-porting-toolkit"
        case .dxvk: return "Gcenx/DXVK-macOS"
        case .dxmt: return "3Shain/dxmt"
        }
    }

    /// Release file names have changed before (“-osx64” became “-macos-x64”), so match loosely.
    public func matches(_ name: String) -> Bool {
        let lower = name.lowercased()
        let isArchive = lower.hasSuffix(".tar.xz") || lower.hasSuffix(".tar.gz")
        guard isArchive else { return false }
        // Gcenx also publishes a native ARM build. The graphics layers here are Intel ones, run by Rosetta.
        if (self == .wineStable || self == .wineStaging) && (lower.contains("arm64") || lower.contains("aarch64")) { return false }
        switch self {
        case .crossover: return false   // one checked build only, see `pinned`
        case .wineStable: return lower.hasPrefix("wine-stable-")
        case .wineStaging: return lower.hasPrefix("wine-staging-")
        case .gptk: return lower.contains("game-porting-toolkit")
        case .dxvk: return lower.hasPrefix("dxvk-macos") && !lower.contains("builtin") && !lower.contains("crossover")
        // v0.80 was "dxmt-v0.80-builtin.tar.gz", v0.81 dropped the "-builtin".
        case .dxmt: return lower.hasPrefix("dxmt-") && !["source", "debug", "symbol", "native"].contains { lower.contains($0) }
        }
    }

    public func folderName(tag: String) -> String {
        let safe = tag.replacingOccurrences(of: "/", with: "-")
        switch self {
        case .crossover: return "crossover-\(safe)"
        case .wineStable: return "wine-stable-\(safe)"
        case .wineStaging: return "wine-staging-\(safe)"
        case .gptk: return "gptk-\(safe)"
        case .dxvk, .dxmt: return safe
        }
    }

    public func pick(from releases: [GitHubRelease]) -> (tag: String, asset: GitHubRelease.Asset)? {
        for release in releases where !release.draft {
            if let asset = release.assets.first(where: { matches($0.name) }) {
                return (release.tag_name, asset)
            }
        }
        return nil
    }

    /// The CrossOver engine is someone else's build of CodeWeavers' published sources, so only the
    /// exact file that was looked at is accepted. A newer one has to be checked and added here.
    public var pinned: (tag: String, asset: GitHubRelease.Asset)? {
        guard self == .crossover,
              let url = URL(string: "https://github.com/diacunap/wine-cx-sikarugir/releases/download/WS12WineCX26.3_2/WS12WineCX26.3_2.tar.xz")
        else { return nil }
        return ("WS12WineCX26.3_2", .init(name: url.lastPathComponent, browser_download_url: url,
                                          digest: "sha256:be5f5e0f3189140c18c9c93ab22978a2209cb2969ed3c784ecbdc21fe82d8db8"))
    }

    /// Used only if GitHub's release list can't be read (for example, rate limiting).
    public var fallback: (tag: String, asset: GitHubRelease.Asset)? {
        guard self == .wineStable,
              let url = URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.0_1/wine-stable-11.0_1-macos-x64.tar.xz")
        else { return nil }
        return ("11.0_1", .init(name: url.lastPathComponent, browser_download_url: url,
                                digest: "sha256:b50dc50ec7f41d58b115a6b685d4d1315ba3c797bd3aa0f49213f2703cb82388"))
    }
}

public enum Checksum {
    public static func sha256(of file: URL) async throws -> String {
        #if canImport(CryptoKit)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        #else
        let result = try await Shell.output(URL(fileURLWithPath: "/usr/bin/sha256sum"), [file.path])
        return String(result.text.prefix(64))
        #endif
    }
}

private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destination: URL
    let progress: @Sendable (Double) -> Void
    var continuation: CheckedContinuation<Void, Error>?
    var moveError: Error?

    init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 {
            progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw AppError("The download server answered \(http.statusCode).")
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let failure = error ?? moveError {
            continuation?.resume(throwing: failure)
        } else {
            continuation?.resume()
        }
        continuation = nil
    }
}

public struct Downloader: Sendable {
    public let paths: AppPaths
    public init(paths: AppPaths) { self.paths = paths }

    public func download(_ url: URL, to destination: URL,
                         progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let delegate = ProgressDelegate(destination: destination, progress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delegate.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    func releases(_ repository: String) async throws -> [GitHubRelease] {
        let url = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=100")!
        let file = paths.downloads.appendingPathComponent("releases-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try await download(url, to: file)
        return try JSONDecoder().decode([GitHubRelease].self, from: Data(contentsOf: file))
    }

    /// Downloads, verifies and unpacks a component. Returns the folder it was installed in.
    @discardableResult
    public func install(_ component: Component,
                        progress: @escaping @Sendable (Double) -> Void = { _ in },
                        status: @escaping @Sendable (String) -> Void = { _ in }) async throws -> URL {
        try paths.prepare()
        status("Looking up the newest \(component.title)…")
        let choice: (tag: String, asset: GitHubRelease.Asset)
        if let pinned = component.pinned {
            choice = pinned
        } else {
            do {
                guard let picked = component.pick(from: try await releases(component.repository)) else {
                    throw AppError("No downloadable \(component.title) was found in the latest releases.")
                }
                choice = picked
            } catch {
                guard let fallback = component.fallback else { throw error }
                choice = fallback
            }
        }

        let parent = component == .dxvk ? paths.dxvk : component == .dxmt ? paths.dxmt : paths.engines
        let destination = parent.appendingPathComponent(component.folderName(tag: choice.tag), isDirectory: true)
        if FileManager.default.fileExists(atPath: destination.path) { return destination }

        status("Downloading \(choice.asset.name)…")
        let archive = paths.downloads.appendingPathComponent(choice.asset.name)
        defer { try? FileManager.default.removeItem(at: archive) }
        try await download(choice.asset.browser_download_url, to: archive, progress: progress)

        if let digest = choice.asset.digest, digest.hasPrefix("sha256:") {
            status("Checking the download…")
            let actual = try await Checksum.sha256(of: archive)
            if actual != digest.dropFirst(7).lowercased() {
                throw AppError("The download was damaged or altered (checksum mismatch). Nothing was installed.")
            }
        }

        status("Unpacking…")
        try await Self.unpack(archive, to: destination)
        return destination
    }

    /// Unpacks next to the destination and renames at the end, so a failure leaves nothing half-installed.
    public static func unpack(_ archive: URL, to destination: URL) async throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".unpacking-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let code = try await Shell.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-xf", archive.path, "-C", staging.path])
        if code != 0 { throw AppError("Couldn't unpack \(archive.lastPathComponent).") }
        try fm.moveItem(at: staging, to: destination)
    }
}
