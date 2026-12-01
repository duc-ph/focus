import CryptoKit
import XCTest
@testable import FocusCore

/// Treats the user running the tests as the trusted owner, so temp dirs pass
/// the checks that require root ownership in production.
let testTrust = Trust(ownerUID: getuid())

/// A fresh temp directory with symlinks resolved (/var -> /private/var), so
/// the "no symlinked path component" check can pass.
func makeTempDir() -> String {
    // realpath, not URL.resolvingSymlinksInPath (which hides the /private prefix).
    let resolved = realpath(NSTemporaryDirectory(), nil)!
    defer { free(resolved) }
    let base = String(cString: resolved)
    let dir = base + "/focus-tests-" + UUID().uuidString
    try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                             attributes: [.posixPermissions: 0o755])
    return dir
}

func testPaths(_ dir: String) -> Paths {
    Paths(baseDir: dir + "/focus", hostsFile: dir + "/hosts",
          plistFile: dir + "/LaunchDaemons/\(Paths.launchdLabel).plist")
}

func writeText(_ path: String, _ text: String) {
    try! text.write(toFile: path, atomically: true, encoding: .utf8)
}

func readText(_ path: String) -> String {
    (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
}

/// SHA-256 of a file's bytes as lowercase hex, worked out independently of FocusCore.
func sha256(ofFile path: String) -> String {
    let data = FileManager.default.contents(atPath: path) ?? Data()
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func mode(_ path: String) -> Int {
    var info = stat()
    XCTAssertEqual(lstat(path, &info), 0, "missing: \(path)")
    return Int(info.st_mode & 0o7777)
}

func exists(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0
}

/// A local wall-clock time (the engine works in local time, like the Python did).
func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0,
               _ second: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone.current
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour,
                                              minute: minute, second: second))!
}

/// Records what the engine asked the operating system to do.
final class FakeSystem {
    var flushCount = 0
    var launchctlCalls: [[String]] = []
    var launchctlStatus: [String: Int32] = [:]  // by subcommand, default 0
    var bootstrapFailuresFirst = 0              // this many bootstraps fail before one succeeds
    var pauses: [TimeInterval] = []
    var logs: [String] = []
    var trust = testTrust
    var executablePath = "/nonexistent/focus-helper"

    var system: System {
        System(trust: trust,
               executablePath: executablePath,
               flushDNS: { self.flushCount += 1 },
               launchctl: { arguments in
                   self.launchctlCalls.append(arguments)
                   if arguments.first == "bootstrap", self.bootstrapFailuresFirst > 0 {
                       self.bootstrapFailuresFirst -= 1
                       return 5
                   }
                   return self.launchctlStatus[arguments.first ?? ""] ?? 0
               },
               pause: { self.pauses.append($0) },
               log: { self.logs.append($0) })
    }
}

/// A temp machine with the helper and daemon plist installed (owned by the
/// test user, so pass `testTrust` to anything that checks ownership).
func makeInstalledFocus() throws -> Paths {
    let dir = makeTempDir()
    let paths = testPaths(dir)
    try FileManager.default.createDirectory(atPath: dir + "/LaunchDaemons", withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o755])
    writeText(paths.hostsFile, "")
    let fake = FakeSystem()
    fake.executablePath = dir + "/bundled-helper"
    writeText(fake.executablePath, "helper")
    try Service.install(paths: paths, system: fake.system)
    return paths
}

/// Temp-dir paths with the directories created and a plain hosts file.
func makeInstalledLayout() -> Paths {
    let paths = testPaths(makeTempDir())
    try! FileSafety.ensureDirs(paths, trust: testTrust)
    writeText(paths.hostsFile, "127.0.0.1 localhost\n")
    return paths
}
