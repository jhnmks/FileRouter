import Foundation

/// Small temp files used to ask LaunchServices "what opens this?", exactly like a double-click.
public enum Probes {
    static let directory = FileManager.default.temporaryDirectory.appending(path: "filerouter-probe")

    /// "" gives a file with no extension (type public.data).
    public static func url(for ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: ext.isEmpty ? "filerouter-probe" : "filerouter-probe.\(ext)")
        if !FileManager.default.fileExists(atPath: url.path) {
            try Data("FileRouter probe file\n".utf8).write(to: url)
        }
        return url
    }
}

public typealias AppResolver = @Sendable ([URL]) -> [String?]

public enum Resolvers {
    /// Asks in this process.
    public static let inProcess: AppResolver = { urls in
        urls.map(LaunchServicesControl.defaultAppBundleID(forFile:))
    }

    /// Asks in a fresh `filerouter resolve` process, so nothing cached here can hide an lsd restart.
    public static func child(executable: URL) -> AppResolver {
        { urls in
            guard !urls.isEmpty else { return [] }
            let p = Process()
            p.executableURL = executable
            p.arguments = ["resolve"] + urls.map(\.path)
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return inProcess(urls) }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
            return urls.indices.map { i in
                guard i < lines.count else { return nil }
                let s = lines[i].trimmingCharacters(in: .whitespaces)
                return s.isEmpty || s == "-" ? nil : s
            }
        }
    }
}
