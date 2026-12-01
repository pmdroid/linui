#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation

/// An exclusive `flock(2)` on a file beside a store, held while the store is
/// open. It keeps a second container off the same store file: another LinUI
/// process (the menu bar instance and a freshly built app) or a second cache
/// object in this process. `flock` locks belong to the open file, so two
/// descriptors in one process exclude each other too.
///
/// The lock is released when the object goes away or the process exits,
/// including a crash, so a stale lock file never blocks the next launch.
public final class StoreFileLock: Sendable {
    /// Lock files end in this, so `LocalAccountData.purge` can find them.
    public static let fileSuffix = ".lock"

    private let descriptor: Int32

    /// Takes the lock, creating the file if needed. Returns nil when someone
    /// else holds it.
    public init?(url: URL) throws {
        let opened = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard opened >= 0 else {
            throw Self.posixError(errno)
        }
        guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            _ = close(opened)
            if code == EAGAIN {
                return nil
            }
            throw Self.posixError(code)
        }
        descriptor = opened
    }

    deinit {
        // Closing the descriptor drops the lock.
        _ = close(descriptor)
    }

    /// Whether a lock object, in this process or another, holds `url` now.
    /// A missing or unreadable file is not held.
    public static func isHeld(at url: URL) -> Bool {
        let opened = open(url.path, O_RDONLY | O_CLOEXEC)
        guard opened >= 0 else {
            return false
        }
        defer { _ = close(opened) }
        guard flock(opened, LOCK_SH | LOCK_NB) == 0 else {
            return errno == EAGAIN
        }
        _ = flock(opened, LOCK_UN)
        return false
    }

    private static func posixError(_ code: Int32) -> any Error {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
