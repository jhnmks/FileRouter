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

    /// Longest a child query may take before FileRouter stops waiting.
    public static let childTimeout: Double = 10

    /// Asks in a fresh `filerouter resolve` process, so nothing cached here can hide an lsd restart.
    /// If the child can't start, hangs past the time limit or fails, the answer comes from this
    /// process instead, so a stuck child never looks like "no app".
    public static func child(executable: URL) -> AppResolver {
        { urls in
            guard !urls.isEmpty else { return [] }
            let p = Process()
            p.executableURL = executable
            p.arguments = ["resolve"] + urls.map(\.path)
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            let done = DispatchSemaphore(value: 0)
            p.terminationHandler = { _ in done.signal() }
            guard (try? p.run()) != nil else { return inProcess(urls) }
            // Read while it runs, so a large answer can't fill the pipe and block the child.
            let reader = DispatchQueue(label: "filerouter.resolve")
            nonisolated(unsafe) var data = Data()
            let readDone = DispatchSemaphore(value: 0)
            reader.async {
                data = pipe.fileHandleForReading.readDataToEndOfFile()
                readDone.signal()
            }
            if done.wait(timeout: .now() + childTimeout) == .timedOut {
                p.terminate()
                return inProcess(urls)
            }
            guard readDone.wait(timeout: .now() + 2) == .success, p.terminationStatus == 0 else {
                return inProcess(urls)
            }
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
            return urls.indices.map { i in
                guard i < lines.count else { return nil }
                let s = lines[i].trimmingCharacters(in: .whitespaces)
                return s.isEmpty || s == "-" ? nil : s
            }
        }
    }
}
