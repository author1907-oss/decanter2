import Foundation

public enum Shell {
    /// Starts a process and returns it without waiting.
    ///
    /// Output goes to a file rather than a pipe on purpose: Wine leaves background processes
    /// (wineserver, services) holding stdout open, which would make a pipe read hang forever.
    @discardableResult
    public static func start(_ executable: URL,
                             _ arguments: [String],
                             environment: [String: String]? = nil,
                             directory: URL? = nil,
                             log: URL? = nil,
                             onExit: (@Sendable (Int32) -> Void)? = nil) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let directory { process.currentDirectoryURL = directory }

        var handle: FileHandle?
        if let log {
            let fm = FileManager.default
            try fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: log.path) { _ = fm.createFile(atPath: log.path, contents: nil) }
            handle = try FileHandle(forWritingTo: log)
            try handle?.seekToEnd()
        }
        process.standardOutput = handle ?? FileHandle.nullDevice
        process.standardError = handle ?? FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let opened = handle
        process.terminationHandler = { finished in
            try? opened?.close()
            onExit?(finished.terminationStatus)
        }
        try process.run()
        return process
    }

    /// Runs a process to completion and returns its exit status.
    @discardableResult
    public static func run(_ executable: URL,
                           _ arguments: [String],
                           environment: [String: String]? = nil,
                           directory: URL? = nil,
                           log: URL? = nil) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            do {
                try start(executable, arguments, environment: environment, directory: directory, log: log) {
                    continuation.resume(returning: $0)
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Runs a process and returns what it printed.
    public static func output(_ executable: URL, _ arguments: [String],
                              environment: [String: String]? = nil) async throws -> (status: Int32, text: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("decanter-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        let status = try await run(executable, arguments, environment: environment, log: file)
        let data = (try? Data(contentsOf: file)) ?? Data()
        return (status, String(decoding: data, as: UTF8.self))
    }

    /// Single-quotes a string for /bin/sh, so that no character in it is interpreted.
    public static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Splits a typed command line into arguments. Double quotes group words;
    /// backslashes are kept as they are because Windows paths use them.
    public static func tokenize(_ line: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quoted = false
        var started = false
        for character in line {
            if character == "\"" {
                quoted.toggle()
                started = true
            } else if character.isWhitespace && !quoted {
                if started { tokens.append(current) }
                current = ""
                started = false
            } else {
                current.append(character)
                started = true
            }
        }
        if started { tokens.append(current) }
        return tokens
    }
}
