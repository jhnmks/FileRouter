import Dispatch
import Synchronization

/// Races blocking work against a time limit (review 2, M8).
///
/// A task group can't do this: it waits for every child before returning, and a blocking file
/// read can't be cancelled, so a slow read (network disk, iCloud) would hold the caller for the
/// whole read. Here the caller resumes as soon as either the work or the timer finishes; work
/// that's still running is left to finish on its own in the background and its result dropped.
public enum Deadline {
    public static func first<T: Sendable>(
        within seconds: Double, default fallback: T, _ work: @escaping @Sendable () -> T
    ) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            let once = ResumeOnce(continuation)
            DispatchQueue.global(qos: .userInitiated).async { once.resume(work()) }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + max(0, seconds)) {
                once.resume(fallback)
            }
        }
    }
}

/// Resumes a continuation exactly once; later calls do nothing.
private final class ResumeOnce<T: Sendable>: Sendable {
    private let continuation: Mutex<CheckedContinuation<T, Never>?>

    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = Mutex(continuation) }

    func resume(_ value: T) {
        continuation.withLock { $0.take() }?.resume(returning: value)
    }
}
