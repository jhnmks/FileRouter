import FileRouterCore
import Darwin
import Foundation

public enum LockError: FileRouterError {
    case busy
    case cannotOpen(errno: Int32)

    public var description: String {
        switch self {
        case .busy: "another FileRouter process is applying changes"
        case .cannotOpen(let e): "cannot open lock file: \(String(cString: strerror(e)))"
        }
    }
}

/// Single-writer lock so the CLI and the app never write or restart lsd at the same time.
/// Released automatically if the process dies.
public final class WriteLock {
    private let fd: Int32

    public init(paths: Paths = Paths()) throws {
        try FileManager.default.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
        // O_CLOEXEC: child processes (the resolver) must not inherit the lock.
        let fd = open(paths.lockFile.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw LockError.cannotOpen(errno: errno) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw LockError.busy
        }
        self.fd = fd
    }

    deinit {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
