// focus-helper: the root helper for the Focus app.
//
// launchd runs `focus-helper tick` every minute as root, and the app runs the
// other commands through the macOS admin prompt. All behaviour lives in
// FocusCore (see HelperCLI.swift); this file only wires in the real system.
import FocusCore
import Foundation

umask(0o022)  // nothing this process creates may be group/other-writable

let paths = Paths.production
let status = HelperCLI.run(
    arguments: Array(CommandLine.arguments.dropFirst()),
    isRoot: geteuid() == 0,
    paths: paths,
    system: .live(paths: paths),
    out: { print($0) },
    err: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })
exit(status)
