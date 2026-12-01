import Foundation

/// The per-user LaunchAgent that starts the menu-bar app at login. Without it
/// the icon would silently disappear after a restart while blocking stays on.
public enum LoginAgent {
    public static let label = "com.ducpham.focus.menubar"

    public static func plistPath(home: String = NSHomeDirectory()) -> String {
        "\(home)/Library/LaunchAgents/\(label).plist"
    }

    public static func renderPlist(executable: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(Service.xmlEscape(label))</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(Service.xmlEscape(executable))</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
        </dict>
        </plist>

        """
    }

    /// True if the plist is missing, unreadable, or starts a different program.
    public static func isStale(existing: Data?, executable: String) -> Bool {
        guard let data = existing,
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any] else {
            return true
        }
        return root["Label"] as? String != label
            || root["ProgramArguments"] as? [String] != [executable]
            || root["RunAtLoad"] as? Bool != true
    }

    /// Make sure the plist exists and starts `executable`. Does nothing (and
    /// returns false) unless `executable` is inside /Applications. Returns
    /// true if the plist was written.
    @discardableResult
    public static func ensure(plistPath: String, executable: String) throws -> Bool {
        guard AppLocation.isInApplications(executable) else { return false }
        let existing = FileManager.default.contents(atPath: plistPath)
        guard isStale(existing: existing, executable: executable) else { return false }
        let dir = (plistPath as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        } catch {
            throw FocusError.io("cannot create \(dir): \(error.localizedDescription)")
        }
        try FileSafety.atomicWrite(plistPath, Data(renderPlist(executable: executable).utf8), mode: 0o644)
        return true
    }

    /// Delete the plist so Focus no longer starts at login.
    public static func remove(plistPath: String) {
        unlink(plistPath)
    }
}
