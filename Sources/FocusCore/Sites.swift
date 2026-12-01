import Foundation

/// A blocklist entry is a site name like "messenger.com". The hosts file only
/// matches exact names, so each site is blocked under several addresses: the
/// name itself, its "www." form, and any known extra addresses of that site.
/// This is the one place that knows how a name becomes addresses.
public enum Sites {
    /// Extra addresses of popular sites that a browser reaches without going
    /// through the main name. The hosts file cannot say "every subdomain", so
    /// the common ones are listed here.
    public static let extraAddresses: [String: [String]] = [
        "facebook.com": ["m.facebook.com", "web.facebook.com", "mbasic.facebook.com", "touch.facebook.com"],
        "twitter.com": ["mobile.twitter.com"],
        "x.com": ["mobile.x.com"],
        "reddit.com": ["old.reddit.com", "new.reddit.com"],
        "youtube.com": ["m.youtube.com"],
        "tiktok.com": ["m.tiktok.com"],
        "whatsapp.com": ["web.whatsapp.com"],
        "telegram.org": ["web.telegram.org"],
    ]

    /// What the user typed or pasted, reduced to a site name:
    /// "https://www.Messenger.com/t/1" becomes "messenger.com". Text that is
    /// not an address comes back unchanged (trimmed, lowercased) so that
    /// `Config.validate` can reject it with a clear message.
    public static func tidy(_ entry: String) -> String {
        var text = entry.trimmingCharacters(in: .whitespaces).lowercased()
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        if let end = text.firstIndex(where: { "/?#".contains($0) }) { text = String(text[..<end]) }
        if let at = text.lastIndex(of: "@") { text = String(text[text.index(after: at)...]) }
        if let colon = text.firstIndex(of: ":") { text = String(text[..<colon]) }
        while text.hasSuffix(".") { text.removeLast() }
        if text.hasPrefix("www."), text.dropFirst(4).contains(".") { text.removeFirst(4) }
        return text
    }

    /// The list as Settings shows and saves it: each site once, by its plain
    /// name. An address that another listed site already covers is left out.
    public static func names(_ entries: [String]) -> [String] {
        var seen = Set<String>()
        let tidied = entries.map(tidy).filter { !$0.isEmpty && seen.insert($0).inserted }
        let covered = Set(tidied.flatMap { extraAddresses[$0] ?? [] })
        return tidied.filter { !covered.contains($0) }
    }

    /// Every address to put in the hosts file for these entries, each once.
    /// Built from `names`, so a list and its tidied form block the same.
    public static func hosts(for entries: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names(entries) {
            let www = name.hasPrefix("www.") ? [] : ["www." + name]
            for host in [name] + www + (extraAddresses[name] ?? []) where seen.insert(host).inserted {
                result.append(host)
            }
        }
        return result
    }
}
