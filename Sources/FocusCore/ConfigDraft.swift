import CryptoKit
import Foundation

/// Settings on their way from the app to the root helper: the app writes the
/// edited config to a private temp file, and `focus-helper import-config`
/// validates it again before saving it.
public enum ConfigDraft {
    /// Validate `config` and write it to a new file in `directory`, readable
    /// and writable only by the current user (mode 0600). Returns the path
    /// and the SHA-256 of the exact bytes written. The digest goes on the
    /// helper's command line, so a file swapped in afterwards is refused.
    public static func write(_ config: Config, directory: String = NSTemporaryDirectory()) throws
        -> (path: String, sha256: String) {
        try config.validate()
        let path = (directory as NSString).appendingPathComponent("focus-config-\(UUID().uuidString).json")
        let data = try JSONText.encode(config.jsonObject())
        try FileSafety.atomicWrite(path, data, mode: 0o600)
        return (path, sha256(data))
    }

    /// SHA-256 as 64 lowercase hex digits.
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
