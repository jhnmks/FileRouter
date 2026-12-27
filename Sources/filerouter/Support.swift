import FileRouterCore
import FileRouterPlatform
import Foundation

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

struct Options {
    var positional: [String] = []
    var yes = false

    init(_ args: ArraySlice<String>) {
        for a in args {
            if a == "--yes" || a == "-y" { yes = true } else { positional.append(a) }
        }
    }
}

func heading(_ text: String) { print("\n== \(text)") }
func step(_ text: String) { print("-> \(text)") }
func ok(_ text: String) { print("   ok: \(text)") }
func warn(_ text: String) { print("   WARNING: \(text)") }

/// Asks on the terminal. Refuses when there's no terminal, so nothing writes by accident.
func confirm(_ question: String, yes: Bool) throws -> Bool {
    if yes { return true }
    guard isatty(STDIN_FILENO) == 1 else {
        throw CLIError("needs confirmation but stdin is not a terminal; re-run with --yes after reviewing")
    }
    print("\(question) Type 'yes' to continue: ", terminator: "")
    return readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == "yes"
}

func describe(_ change: Change) -> String {
    func roles(_ es: [HandlerEntry]) -> String {
        es.isEmpty ? "(no entry: macOS decides)" : es.map { e in
            e.roles.keys.sorted().map { "\($0.replacingOccurrences(of: LSKeys.rolePrefix, with: ""))=\(e.roles[$0]!)" }
                .joined(separator: ",")
        }.joined(separator: " | ")
    }
    return "\(change.key): \(roles(change.before))  =>  \(roles(change.after))"
}

/// Checks the default app in a fresh child process, so nothing cached in this process
/// can hide or fake the effect of an lsd restart.
func resolveInChild(_ file: URL) -> String? {
    guard let exe = Bundle.main.executableURL else { return nil }
    let p = Process()
    p.executableURL = exe
    p.arguments = ["resolve", file.path]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    p.waitUntilExit()
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return out.isEmpty || out == "-" ? nil : out
}

/// Polls until `condition` holds, up to `timeout`. The system API can lag behind the restart.
func waitFor(_ file: URL, timeout: Double = 15, _ condition: (String?) -> Bool) -> (Bool, String?, Double) {
    let start = Date()
    var last: String?
    while true {
        last = resolveInChild(file)
        let elapsed = Date().timeIntervalSince(start)
        if condition(last) { return (true, last, elapsed) }
        if elapsed >= timeout { return (false, last, elapsed) }
        Thread.sleep(forTimeInterval: 0.5)
    }
}

func makeProbe(named name: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "filerouter-probe")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appending(path: name)
    try Data("FileRouter probe file\n".utf8).write(to: url)
    return url
}

func printDiff(_ a: [HandlerEntry], _ b: [HandlerEntry], labelA: String, labelB: String) {
    let d = EntryDiff.compare(a, b)
    for e in d.onlyInA { print("   only in \(labelA): \(e)") }
    for e in d.onlyInB { print("   only in \(labelB): \(e)") }
}
