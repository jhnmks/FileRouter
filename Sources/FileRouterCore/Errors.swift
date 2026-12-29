import Foundation

/// FileRouter's own errors explain themselves in plain words (review 2, B8). Through
/// `LocalizedError`, `localizedDescription` gives the same text, so no window or command ever
/// shows "The operation couldn't be completed. (… error 0.)".
public protocol FileRouterError: LocalizedError, CustomStringConvertible {}

extension FileRouterError {
    public var errorDescription: String? { description }
}

/// Plain words for any error: FileRouter's own text, or macOS's.
public func plainDescription(_ error: Error) -> String {
    (error as? any FileRouterError)?.description ?? error.localizedDescription
}
