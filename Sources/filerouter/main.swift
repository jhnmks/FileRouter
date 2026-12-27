import FileRouterPlatform
import Foundation

let usage = """
    filerouter: set which app opens which file

    Read-only:
      status                 handlers summary, disk vs cache, public.data, leftovers
      groups                 file type groups and how macOS knows each extension
      plan                   what `apply` would change, from ~/.config/filerouter/config.json
      list [text]            print LSHandlers entries (optionally filtered)
      snapshot [note]        save a snapshot of LSHandlers (FileRouter state only)
      snapshots              list saved snapshots
      why <file>             file type and the app a double-click would use

    Writes LaunchServices settings (always snapshots first and asks):
      apply [--yes]          apply config.json
      undo [--yes]           reverse the last apply; skips keys others changed
      restore <id> [--yes]   emergency: write a whole snapshot back
      selftest [--yes]       round trip with .filerouter-test
    """

let args = CommandLine.arguments.dropFirst()
let command = args.first ?? "help"
let opts = Options(args.dropFirst())

do {
    switch command {
    case "status": try ReadCommands.status()
    case "groups": ApplyCommands.groups()
    case "plan": try ApplyCommands.plan()
    case "list": try ReadCommands.list(filter: opts.positional.first)
    case "snapshot": try ReadCommands.snapshot(note: opts.positional.first)
    case "snapshots": try ReadCommands.snapshots()
    case "why":
        guard let p = opts.positional.first else { throw CLIError("usage: filerouter why <file>") }
        try ReadCommands.why(p)
    case "resolve":  // internal: one line per file, "-" for none; used to query from a fresh process
        for p in opts.positional { ReadCommands.resolve(p) }
    case "apply": try ApplyCommands.apply(yes: opts.yes)
    case "undo": try ApplyCommands.undo(yes: opts.yes)
    case "selftest": exit(try SelfTest.run(yes: opts.yes) ? 0 : 1)
    case "restore":
        guard let id = opts.positional.first else { throw CLIError("usage: filerouter restore <snapshot-id>") }
        try WriteCommands.restore(id: id, yes: opts.yes)
    case "help", "-h", "--help": print(usage)
    default:
        print(usage)
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
