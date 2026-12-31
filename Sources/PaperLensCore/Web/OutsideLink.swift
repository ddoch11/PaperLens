import Foundation

/// What a page or a paper may ask of the system: an address to open, and the name of a file to download.
/// Both come from outside. In web page mode the page's own scripts run, and they can ask without a click.
public enum OutsideLink {
    /// Web and mail addresses only. Another scheme starts whatever app answers to it, and `file:` opens or runs a local file.
    public static func opens(_ url: URL) -> Bool {
        ["http", "https", "mailto"].contains(url.scheme?.lowercased())
    }

    /// What a view may load in itself while it shows a page: the web, a file the app gave it, and what a page makes for its own frames.
    /// The app has to turn the rest down. Left to itself, WebKit hands an address it cannot load to the system.
    public static func loads(_ url: URL) -> Bool {
        ["http", "https", "file", "about", "data", "blob"].contains(url.scheme?.lowercased())
    }

    /// The name for a file downloaded from `url`: the last part of its path and nothing before it.
    /// `%2F` in a link is a slash once it is decoded, so "..%2F..%2Fa.pdf" would leave the download folder.
    public static func fileName(of url: URL, or fallback: String) -> String {
        let last = url.lastPathComponent.split(separator: "/").last.map(String.init) ?? ""
        return last.isEmpty || last.hasPrefix(".") ? fallback : last
    }
}
