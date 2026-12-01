import Foundation

/// Who counts as a trustworthy file owner. In production only root (uid 0).
/// Tests pass their own uid so temp directories can stand in for /Library.
public struct Trust: Equatable {
    public var ownerUID: uid_t
    public init(ownerUID: uid_t) { self.ownerUID = ownerUID }
    public static let root = Trust(ownerUID: 0)

    func trusts(_ uid: uid_t) -> Bool { uid == 0 || uid == ownerUID }
}

/// Filesystem helpers that guard the privilege boundary: root must never read
/// or write through a symlink, or inside a directory a non-root user can change.
public enum FileSafety {
    /// `lstat` (never follows a symlink). Returns nil if the path does not exist.
    static func fileInfo(_ path: String) throws -> stat? {
        var info = stat()
        if lstat(path, &info) == 0 { return info }
        if errno == ENOENT || errno == ENOTDIR { return nil }
        throw FocusError.io("cannot inspect \(path): \(String(cString: strerror(errno)))")
    }

    static func isSymlink(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFLNK }
    static func isDirectory(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFDIR }
    static func isRegularFile(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFREG }

    /// Throw unless `path` and every existing ancestor is owned by a trusted
    /// user, is not group/other-writable, and is not a symlink. Components
    /// that do not exist yet are skipped.
    public static func checkSecure(_ path: String, trust: Trust) throws {
        guard path.hasPrefix("/") else {
            throw FocusError.insecurePath("refusing to use a relative path: \(path)")
        }
        guard !path.split(separator: "/").contains("..") else {
            throw FocusError.insecurePath("refusing to use a path containing '..': \(path)")
        }
        var current = path
        while true {
            if let info = try fileInfo(current) {
                if isSymlink(info) {
                    throw FocusError.insecurePath("refusing to use symlinked path component: \(current)")
                }
                if !trust.trusts(info.st_uid) {
                    throw FocusError.insecurePath("path not owned by root: \(current) (uid \(info.st_uid))")
                }
                if info.st_mode & 0o022 != 0 {
                    throw FocusError.insecurePath("path is group/other-writable: \(current)")
                }
            }
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current || parent.isEmpty { break }
            current = parent
        }
    }

    /// Verify and create the config, state/log and helper directories, each
    /// mode 0755 (and root:wheel when running as root).
    public static func ensureDirs(_ paths: Paths, trust: Trust) throws {
        for dir in [paths.configDir, paths.stateDir, paths.helperDir] {
            try makeSecureDir(dir, trust: trust)
        }
    }

    static func makeSecureDir(_ dir: String, trust: Trust) throws {
        try checkSecure(dir, trust: trust)
        // Find the missing components, then create them top-down.
        var missing: [String] = []
        var current = dir
        while try fileInfo(current) == nil {
            missing.insert(current, at: 0)
            current = (current as NSString).deletingLastPathComponent
        }
        for path in missing {
            guard mkdir(path, 0o755) == 0 else {
                throw FocusError.io("cannot create \(path): \(String(cString: strerror(errno)))")
            }
            try harden(path, mode: 0o755)  // mkdir's mode is subject to the umask
        }
        guard let info = try fileInfo(dir), isDirectory(info) else {
            throw FocusError.io("not a directory: \(dir)")
        }
        try harden(dir, mode: 0o755)
    }

    /// Set the mode, and hand the file to root:wheel when we are root.
    static func harden(_ path: String, mode: mode_t) throws {
        if geteuid() == 0 { _ = lchown(path, 0, 0) }
        guard chmod(path, mode) == 0 else {
            throw FocusError.io("cannot set permissions on \(path): \(String(cString: strerror(errno)))")
        }
    }

    /// Write `data` to `path` atomically: a temp file in the same directory is
    /// written, synced and renamed into place, so readers never see half a
    /// file and an existing symlink at `path` is replaced, not followed.
    public static func atomicWrite(_ path: String, _ data: Data, mode: mode_t) throws {
        let dir = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let temp = "\(dir)/.\(name).\(UUID().uuidString).tmp"
        func fail(_ what: String) -> FocusError {
            FocusError.io("\(what) \(path): \(String(cString: strerror(errno)))")
        }

        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw fail("cannot write") }
        var renamed = false
        defer { if !renamed { unlink(temp) } }

        do {
            defer { close(fd) }
            var offset = 0
            let bytes = [UInt8](data)
            while offset < bytes.count {
                let written = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                if written < 0 {
                    if errno == EINTR { continue }
                    throw fail("cannot write")
                }
                offset += written
            }
            guard fsync(fd) == 0 else { throw fail("cannot sync") }
            if geteuid() == 0 { _ = fchown(fd, 0, 0) }
            guard fchmod(fd, mode) == 0 else { throw fail("cannot set permissions on") }
        }
        guard rename(temp, path) == 0 else { throw fail("cannot replace") }
        renamed = true
    }
}
