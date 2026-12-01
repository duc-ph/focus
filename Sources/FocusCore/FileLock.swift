import Foundation

/// An exclusive lock on a file (`flock`), held until `unlock()` or until the
/// process exits. Taking it waits for whoever holds it now.
final class FileLock {
    private var descriptor: Int32

    /// Creates the lock file if needed (mode 0644). Refuses a symlink and a
    /// folder that `trust` does not cover.
    init(path: String, trust: Trust) throws {
        try FileSafety.checkSecure(path, trust: trust)
        descriptor = try FileLock.openFile(path)
        do {
            try FileLock.waitForLock(descriptor, path: path)
        } catch {
            close(descriptor)
            throw error
        }
    }

    deinit { unlock() }

    func unlock() {
        guard descriptor >= 0 else { return }
        close(descriptor)  // closing the file releases the lock
        descriptor = -1
    }

    static func openFile(_ path: String) throws -> Int32 {
        let descriptor = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            throw FocusError.io("cannot open the lock file \(path): \(String(cString: strerror(errno)))")
        }
        return descriptor
    }

    /// Wait for the lock, then make sure the file is still the one at `path`.
    /// Uninstall deletes the lock file while holding the lock; a command that
    /// was waiting behind it must stop, not carry on in a removed install.
    static func waitForLock(_ descriptor: Int32, path: String) throws {
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else {
                throw FocusError.io("cannot lock \(path): \(String(cString: strerror(errno)))")
            }
        }
        var held = stat()
        guard fstat(descriptor, &held) == 0, let current = try FileSafety.fileInfo(path),
              current.st_dev == held.st_dev, current.st_ino == held.st_ino else {
            throw FocusError.io("Focus was changed by another command; try again")
        }
    }
}
