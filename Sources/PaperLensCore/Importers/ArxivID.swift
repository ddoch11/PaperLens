import Foundation

public struct ArxivID: Hashable, Sendable, CustomStringConvertible {
    /// "2404.16130" or old-style "hep-th/9901001"
    public let base: String
    public let version: Int?

    public init(base: String, version: Int? = nil) {
        self.base = base
        self.version = version
    }

    private static let newStyle = try! NSRegularExpression(pattern: "(?<![\\d.])(\\d{4}\\.\\d{4,5})(?:v(\\d+))?(?![\\d])")
    private static let oldStyle = try! NSRegularExpression(pattern: "([a-z][a-z\\-]+(?:\\.[A-Z]{2})?/\\d{7})(?:v(\\d+))?")

    /// Accepts a bare id, an id with version, or any arxiv.org / ar5iv URL (abs, pdf, html).
    public init?(parsing input: String) {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let range = NSRange(s.startIndex..., in: s)
        for regex in [Self.newStyle, Self.oldStyle] {
            guard let m = regex.firstMatch(in: s, range: range),
                  let baseRange = Range(m.range(at: 1), in: s) else { continue }
            var version: Int? = nil
            if m.range(at: 2).location != NSNotFound, let vr = Range(m.range(at: 2), in: s) {
                version = Int(s[vr])
            }
            self.init(base: String(s[baseRange]), version: version)
            return
        }
        return nil
    }

    /// The paper behind a link of a site that shows arXiv papers under their number: its DOI, Hugging Face, alphaXiv.
    /// The page itself has only the abstract, or the PDF in a viewer of its own. nil for any other page.
    public init?(link: URL) {
        guard let host = link.host?.lowercased() else { return nil }
        let path = link.path
        for (site, folders) in [("doi.org", ["/10.48550/arxiv."]), ("huggingface.co", ["/papers/"]), ("alphaxiv.org", ["/abs/", "/overview/", "/pdf/", "/html/"])]
        where host == site || host.hasSuffix("." + site) {
            guard let folder = folders.first(where: { path.lowercased().hasPrefix($0) }) else { return nil }
            var number = path.dropFirst(folder.count)
            if number.hasSuffix("/") { number.removeLast() }
            if number.lowercased().hasSuffix(".pdf") { number.removeLast(4) }
            // The whole rest: "/papers/date/2026-01-01" is a list.
            guard let id = ArxivID(parsing: String(number)), id.description == number else { return nil }
            self = id
            return
        }
        return nil
    }

    public var description: String { version.map { "\(base)v\($0)" } ?? base }

    public var absURL: URL { URL(string: "https://arxiv.org/abs/\(description)")! }
    public var pdfURL: URL { URL(string: "https://arxiv.org/pdf/\(description)")! }
    public var htmlURL: URL { URL(string: "https://arxiv.org/html/\(description)")! }
    public var ar5ivURL: URL { URL(string: "https://ar5iv.labs.arxiv.org/html/\(base)")! }
    public var apiURL: URL { URL(string: "https://export.arxiv.org/api/query?id_list=\(base)")! }

    /// Safe for file and folder names.
    public var slug: String { base.replacingOccurrences(of: "/", with: "_") }
}
