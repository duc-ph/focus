import Foundation

/// Where the app is running from. Setup and the login agent only happen once
/// Focus has been dragged into /Applications; a copy run straight from the
/// disk image or the Downloads folder must not register itself anywhere.
public enum AppLocation {
    /// True if `path` is an absolute path inside /Applications.
    public static func isInApplications(_ path: String) -> Bool {
        path.hasPrefix("/Applications/") && !path.split(separator: "/").contains("..")
    }

    /// Whether the Focus that is already running is this very copy: the same
    /// app bundle and the same version. Anything else (an older Focus still
    /// running, or one whose details cannot be read) is a different copy,
    /// which will not understand a request to show its window.
    public static func isSameCopy(runningPath: String?, runningVersion: String?,
                                  path: String, version: String) -> Bool {
        runningPath == path && runningVersion == version
    }

    /// When the file at `path` was put where it is. Copying an app into
    /// Applications keeps its modification date but always changes this.
    public static func placedAt(_ path: String) -> Date? {
        guard let info = try? FileSafety.fileInfo(path) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_ctimespec.tv_sec)
            + TimeInterval(info.st_ctimespec.tv_nsec) / 1_000_000_000)
    }

    /// Whether a running Focus is a leftover: it was started before the app
    /// file now on disk was put there, so it is the previous build still in
    /// memory (the app was replaced without quitting it first). If either
    /// time is unknown, it is not treated as a leftover.
    public static func isLeftover(launched: Date?, placed: Date?) -> Bool {
        guard let launched = launched, let placed = placed else { return false }
        return launched < placed
    }
}
