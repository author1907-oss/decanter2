import Foundation

/// Facts about the Mac that decide what the app can do.
public enum SystemCheck {
    public static var isAppleSilicon: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    public static var macOSMajor: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }

    /// Wine builds are Intel programs, so Apple Silicon Macs need Rosetta to run them.
    public static func rosettaWorks() async -> Bool {
        if !isAppleSilicon { return true }
        let status = try? await Shell.run(URL(fileURLWithPath: "/usr/bin/arch"), ["-x86_64", "/usr/bin/true"])
        return status == 0
    }

    public static func installRosetta(log: URL) async throws {
        let status = try await Shell.run(URL(fileURLWithPath: "/usr/sbin/softwareupdate"),
                                         ["--install-rosetta", "--agree-to-license"], log: log)
        if status != 0 {
            throw AppError("Rosetta didn't install. Check your internet connection and try again.")
        }
    }
}

/// Keeps a bottle's log from growing without limit.
public enum LogFile {
    public static func trim(_ url: URL, above limit: Int = 8_000_000) {
        guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > limit else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public static func tail(_ url: URL, bytes: UInt64 = 100_000) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > bytes ? size - bytes : 0)
        let data = (try? handle.readToEnd()) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
