import Foundation

/// The hosts file and the marker-delimited block focus manages inside it.
/// Everything outside the two marker lines is left exactly as it was.
public struct HostsFile {
    // Same markers as the Python engine, so a block it wrote is recognised.
    public static let blockStart = "# === FOCUS BLOCKER START ==="
    public static let blockEnd = "# === FOCUS BLOCKER END ==="
    /// Each blocked host is pointed at both, so blocking holds on IPv4 and IPv6.
    public static let sinkholes = ["127.0.0.1", "::1"]

    public var path: String

    public init(path: String) {
        self.path = path
    }

    // ---- public operations -------------------------------------------------

    /// True if a focus block is present.
    public func isBlocked() throws -> Bool {
        try read().range(of: HostsFile.blockStart, options: .literal) != nil
    }

    /// True if a block is present and lists exactly `hosts`. Lets the tick
    /// notice blocklist edits and re-apply them while already blocked.
    public func matches(_ hosts: [String]) throws -> Bool {
        let content = try read()
        guard let start = content.range(of: HostsFile.blockStart, options: .literal),
              let end = content.range(of: HostsFile.blockEnd, options: .literal,
                                      range: start.upperBound..<content.endIndex) else {
            return false
        }
        return content[start.lowerBound..<end.upperBound] == HostsFile.renderBlock(hosts)
    }

    /// Replace any existing block with one listing `hosts`.
    public func block(_ hosts: [String]) throws {
        let base = HostsFile.stripBlock(try read())
        try write(base + HostsFile.renderBlock(hosts) + "\n")
    }

    /// Remove the block. Does nothing if there is none.
    public func unblock() throws {
        let content = try read()
        guard content.range(of: HostsFile.blockStart, options: .literal) != nil else { return }
        try write(HostsFile.stripBlock(content))
    }

    // ---- pure text ---------------------------------------------------------

    /// The block text, markers included, without a trailing newline.
    public static func renderBlock(_ hosts: [String]) -> String {
        var lines = [blockStart, managedNote]
        var seen = Set<String>()
        for host in hosts {
            // Defence in depth: config validation already rejects hostnames
            // with whitespace, but never emit more than the first token, so a
            // bad entry can't add extra hosts lines or aliases.
            guard let token = host.split(whereSeparator: { $0.isWhitespace }).first.map(String.init),
                  seen.insert(token).inserted else { continue }
            for sinkhole in sinkholes {
                lines.append("\(sinkhole)\t\(token)")
            }
        }
        lines.append(blockEnd)
        return lines.joined(separator: "\n")
    }

    private static let managedNote = "# Managed by focus — do not edit by hand."

    /// `content` without the focus block, ending in exactly one newline
    /// (or empty). Lines outside the markers are kept byte-for-byte.
    ///
    /// A damaged block (a start marker with no end marker before the next
    /// start marker or the end of the file) loses only the lines focus itself
    /// writes, stopping at the first other line, so the user's own entries
    /// below it are never deleted.
    public static func stripBlock(_ content: String) -> String {
        let lines = splitLines(content)
        func has(_ marker: String, _ index: Int) -> Bool {
            lines[index].range(of: marker, options: .literal) != nil
        }
        var kept: [String] = []
        var index = 0
        while index < lines.count {
            if has(blockStart, index) {
                var next = index + 1
                while next < lines.count, !has(blockEnd, next), !has(blockStart, next) { next += 1 }
                if next < lines.count, has(blockEnd, next) {
                    index = next + 1  // a complete block: drop it whole
                } else {
                    index += 1        // damaged: drop the marker and focus's own lines
                    while index < lines.count, isFocusLine(lines[index]) { index += 1 }
                }
            } else if has(blockEnd, index) {
                index += 1            // a stray end marker
            } else {
                kept.append(lines[index])
                index += 1
            }
        }
        var text = kept.joined(separator: "\n")
        while text.unicodeScalars.last == "\n" { text.unicodeScalars.removeLast() }
        return text.isEmpty ? "" : text + "\n"
    }

    /// True for a line exactly as `renderBlock` writes it: the note under the
    /// start marker, or "<sinkhole><tab><hostname>".
    private static func isFocusLine(_ line: String) -> Bool {
        var text = line
        if text.unicodeScalars.last == "\r" { text.unicodeScalars.removeLast() }
        if text == managedNote { return true }
        let parts = text.components(separatedBy: "\t")
        return parts.count == 2 && sinkholes.contains(parts[0]) && Config.isValidHostname(parts[1])
    }

    /// Split on "\n" only, keeping any "\r" on the line it belongs to.
    private static func splitLines(_ content: String) -> [String] {
        content.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0)) }
    }

    // ---- file I/O ----------------------------------------------------------

    private func read() throws -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw FocusError.io("cannot read \(path): \(error.localizedDescription)")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw FocusError.io("\(path) is not valid UTF-8 text; leaving it untouched")
        }
        return text
    }

    private func write(_ content: String) throws {
        try FileSafety.atomicWrite(path, Data(content.utf8), mode: 0o644)
    }
}
