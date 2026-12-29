import FileRouterPlatform
import Foundation

let usage = """
    filerouter: set which app opens which file

    Read-only:
      status                 handlers summary, disk vs cache, files without an extension, FileRouter state
      groups                 file type groups and how macOS knows each extension
      plan                   what `apply` would change, from ~/.config/filerouter/config.json
      list [text]            print LSHandlers entries (optionally filtered)
      snapshots              list saved snapshots
      why <file>             file type and the app a double-click would use

    Writes (asks first, saves a snapshot and an undo record):
      apply [--yes]          apply config.json
      undo [--yes]           reverse the last apply; skips types others changed since
      finish [--yes]         finish an apply or undo that was interrupted
      restore <id> [--yes]   emergency: write a whole snapshot back
      restore initial        every managed type back to how it was before FileRouter (conflict-safe)
      snapshot [note]        save a snapshot of LSHandlers now (FileRouter's own files only)
      prepare-uninstall [--yes]
                             before deleting the app: put every managed type back (Homebrew runs this)

    Every command accepts --help. Exit status: 0 success, 1 failure, 2 wrong usage.
    prepare-uninstall: 0 = safe to delete FileRouter, 1 = don't (a type still opens with FileRouter Helper).
    """

/// One line of help per command.
let commandHelp: [String: String] = [
    "status": "filerouter status\n  Shows the LaunchServices settings and FileRouter's own state. Changes nothing.",
    "groups": "filerouter groups\n  Lists the categories and how macOS knows each extension. Changes nothing.",
    "plan": "filerouter plan\n  Shows what `filerouter apply` would change. Changes nothing.",
    "list": "filerouter list [text]\n  Prints the LaunchServices entries, optionally only those containing <text>.",
    "snapshots": "filerouter snapshots\n  Lists saved snapshots.",
    "why": "filerouter why <file>\n  Shows the file's type and the app a double-click uses.",
    "apply": "filerouter apply [--yes]\n  Applies ~/.config/filerouter/config.json after showing the changes.",
    "undo": "filerouter undo [--yes]\n  Reverses the last apply. Types others changed since are left alone.",
    "finish": "filerouter finish [--yes]\n  Finishes an apply or undo that was interrupted.",
    "restore": "filerouter restore <snapshot-id> [--yes]\n  Emergency: writes a whole snapshot back, overwriting everything since.\nfilerouter restore initial [--yes]\n  Every managed type goes back to how it was before FileRouter; types others changed are left alone.",
    "snapshot": "filerouter snapshot [note]\n  Saves a snapshot of the LaunchServices settings now.",
    "prepare-uninstall": "filerouter prepare-uninstall [--yes]\n  Puts every file type FileRouter manages back to how it was before FileRouter (types other apps\n  changed since are left alone) and makes macOS forget FileRouter Helper, so the app can be deleted\n  safely. An unfinished change is finished first. The settings file isn't read or changed, so your\n  choices stay. Homebrew runs this on `brew uninstall` and `brew upgrade`.\n  Exit status: 0 = safe to delete FileRouter. 1 = don't: a file type still opens with FileRouter\n  Helper, or that couldn't be checked.",
]

/// Allowed arguments per command: (accepts --yes, number of positional arguments).
let shapes: [String: (Bool, ClosedRange<Int>)] = [
    "status": (false, 0...0), "groups": (false, 0...0), "plan": (false, 0...0), "list": (false, 0...1),
    "snapshots": (false, 0...0), "why": (false, 1...1), "resolve": (false, 0...10_000),
    "apply": (true, 0...0), "undo": (true, 0...0), "finish": (true, 0...0), "restore": (true, 1...1),
    "snapshot": (false, 0...1), "prepare-uninstall": (true, 0...0),
]

let args = CommandLine.arguments.dropFirst()
let command = args.first ?? "help"

if ["help", "-h", "--help"].contains(command) {
    print(usage)
    exit(0)
}
guard let shape = shapes[command] else {
    FileHandle.standardError.write(Data("error: unknown command \(command)\n\n\(usage)\n".utf8))
    exit(2)
}

let opts: Options
do {
    opts = try Options(args.dropFirst(), allowsYes: shape.0, positional: shape.1)
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n\n\(commandHelp[command] ?? usage)\n".utf8))
    exit(2)
}
if opts.help {
    print(commandHelp[command] ?? usage)
    exit(0)
}

do {
    switch command {
    case "status": try ReadCommands.status()
    case "groups": try ApplyCommands.groups()
    case "plan": try ApplyCommands.plan()
    case "list": try ReadCommands.list(filter: opts.positional.first)
    case "snapshot": try ReadCommands.snapshot(note: opts.positional.first)
    case "snapshots": try ReadCommands.snapshots()
    case "why": try ReadCommands.why(opts.positional[0])
    case "resolve":  // internal: one line per file, "-" for none; used to query from a fresh process
        for p in opts.positional { ReadCommands.resolve(p) }
    case "apply": try ApplyCommands.apply(yes: opts.yes)
    case "undo": try ApplyCommands.undo(yes: opts.yes)
    case "finish": try ApplyCommands.finish(yes: opts.yes)
    case "restore": try WriteCommands.restore(id: opts.positional[0], yes: opts.yes)
    case "prepare-uninstall": exit(ApplyCommands.prepareUninstall(yes: opts.yes))
    default: break
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
