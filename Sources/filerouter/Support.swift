import FileRouterCore
import FileRouterPlatform
import Foundation

struct CLIError: FileRouterError {
    let description: String
    init(_ message: String) { description = message }
}

/// Parsed arguments for one command. Unknown options are an error, never ignored, so a typo like
/// `apply --dry-run` can't apply for real.
struct Options {
    var positional: [String] = []
    var yes = false
    var help = false

    init(_ args: ArraySlice<String>, allowsYes: Bool, positional range: ClosedRange<Int>) throws {
        for a in args {
            switch a {
            case "--help", "-h": help = true
            // `where` applies to one pattern only, so each needs its own.
            case "--yes" where allowsYes, "-y" where allowsYes: yes = true
            case "--": continue
            default:
                if a.hasPrefix("-") { throw CLIError("unknown option \(a)") }
                positional.append(a)
            }
        }
        if !help && !range.contains(positional.count) {
            throw CLIError(range.lowerBound == range.upperBound
                ? "expected \(range.lowerBound) argument(s), got \(positional.count)"
                : "expected \(range.lowerBound) to \(range.upperBound) arguments, got \(positional.count)")
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

func heading(_ text: String) { print("\n== \(text)") }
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


func printDiff(_ a: [HandlerEntry], _ b: [HandlerEntry], labelA: String, labelB: String) {
    let d = EntryDiff.compare(a, b)
    for e in d.onlyInA { print("   only in \(labelA): \(e)") }
    for e in d.onlyInB { print("   only in \(labelB): \(e)") }
}
