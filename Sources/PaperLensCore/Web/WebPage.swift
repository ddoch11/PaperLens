import Foundation
import WebKit
import AppKit

/// Which page text became which paragraph (`web.json`). The page script finds units by their
/// source text (`key`), so the same translation applies again after a reload or a re-render.
public struct WebPageIndex: Codable, Hashable, Sendable {
    public struct Unit: Codable, Hashable, Sendable {
        public var id: String
        /// Source text with inline elements as ⟦mN⟧ placeholders, exactly as the page script produced it.
        public var key: String
        public var tag: String
        public var hidden: Bool?
    }

    public static let fileName = "web.json"
    public static let version = "web-1"

    public var version: String = WebPageIndex.version
    public var url: String
    public var title: String
    public var units: [Unit]

    public init(url: String, title: String, units: [Unit]) {
        self.url = url
        self.title = title
        self.units = units
    }

    public static func load(from directory: URL) throws -> WebPageIndex {
        try JSONCoding.decoder.decode(WebPageIndex.self, from: Data(contentsOf: directory.appendingPathComponent(fileName)))
    }

    public func save(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONCoding.encoder.encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// `{key: {id, s: [{ko, src, sids}]}}` for the page script: the done paragraphs (optionally only `ids`).
    /// `sids` are the 0-based source sentences a translated sentence covers (empty = the whole paragraph);
    /// the two panes of the side-by-side view match sentences through them.
    public func translationsJSON(document: PaperDocument, only ids: Set<String>? = nil) -> String {
        var map: [String: Any] = [:]
        let paragraphs = Dictionary(uniqueKeysWithValues: document.paper.translatableParagraphs().map { ($0.id, $0) })
        for unit in units {
            if let ids, !ids.contains(unit.id) { continue }
            guard let t = document.translation.paragraphs[unit.id], t.status == .done, !t.sentences.isEmpty,
                  let p = paragraphs[unit.id] else { continue }
            let texts = Dictionary(uniqueKeysWithValues: p.sentences.map { ($0.id, $0.text) })
            let order = Dictionary(uniqueKeysWithValues: p.sentences.enumerated().map { ($0.element.id, $0.offset) })
            let sentences: [[String: Any]]
            if t.alignment == .sentence {
                sentences = t.sentences.map { s in
                    ["ko": s.ko, "src": s.src.compactMap { texts[$0] }.joined(separator: " "), "sids": s.src.compactMap { order[$0] }]
                }
            } else {
                sentences = [["ko": document.joined(t.sentences), "src": unit.key, "sids": [Int]()]]
            }
            map[unit.key] = ["id": unit.id, "s": sentences]
        }
        return Self.json(map)
    }

    /// The same shape for the ORIGINAL pane of the side-by-side view: every unit "translated" into its
    /// own source sentences, which wraps each sentence so it can be highlighted and used as a scroll anchor.
    public func sourcesJSON(document: PaperDocument) -> String {
        var map: [String: Any] = [:]
        let paragraphs = Dictionary(uniqueKeysWithValues: document.paper.translatableParagraphs().map { ($0.id, $0) })
        for unit in units {
            guard let p = paragraphs[unit.id], !p.sentences.isEmpty else { continue }
            map[unit.key] = ["id": unit.id, "s": p.sentences.enumerated().map { ["ko": $0.element.text, "src": "", "sids": [$0.offset]] as [String: Any] }]
        }
        return Self.json(map)
    }

    private static func json(_ object: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

public enum WebPageScript {
    /// The page script (Reader/words.js, marks.js and webpage.js), with the app's words for it.
    public static func source() throws -> String {
        let root = try ReaderBundle.resourceURL()
        return UILanguage.pageScript + "\n" + (try ["words.js", "marks.js", "webpage.js"].map { try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n"))
    }

    public static func setTranslations(_ json: String) -> String { "window.__paperlens ? window.__paperlens.setTranslations(\(json)) : -1" }
    public static func setMode(_ mode: String) -> String { "window.__paperlens && window.__paperlens.setMode('\(mode)')" }
    /// `side`: whether this pane shows the translation, which decides what memos are coloured in it.
    /// `language`: of the translation. To be told before `setTranslations`.
    public static func setLinked(_ linked: Bool, side: NotePiece.Side = .ko, language: TargetLanguage = .ko) -> String {
        "window.__paperlens && window.__paperlens.setOptions({linked: \(linked), side: '\(side.rawValue)', lang: '\(side == .src ? "en" : language.rawValue)'})"
    }
    public static func setMarks(_ json: String) -> String { "window.__paperlens && window.__paperlens.setMarks(\(json))" }
    /// A conversation is open in the panel: the menu at a selection offers to add it there.
    public static func setFollowUp(_ on: Bool) -> String { "window.__paperlens && window.__paperlens.setFollowUp(\(on))" }
    /// `token` = "memo:<id>" / "ask:<id>": the words it was made on. nil = the sentences themselves.
    public static func scrollToMark(paragraphID: String, indexes: [Int], token: String? = nil) -> String {
        let words = (try? JSONSerialization.data(withJSONObject: [paragraphID, token ?? ""])).map { String(decoding: $0, as: UTF8.self) } ?? "[\"\", \"\"]"
        return "window.__paperlens && window.__paperlens.scrollToMark(\(words)[0], [\(indexes.map(String.init).joined(separator: ","))], \(words)[1])"
    }
    /// `json` = `{id, when}` or null; `go` scrolls to the line.
    public static func setBookmark(_ json: String, go: Bool) -> String { "window.__paperlens && window.__paperlens.setBookmark(\(json), \(go))" }
    public static let bookmarkHere = "window.__paperlens && window.__paperlens.bookmarkHere()"
    public static let showBookmark = "window.__paperlens && window.__paperlens.showBookmark()"
    /// Tells the other pane where this one is.
    public static let report = "window.__paperlens && window.__paperlens.report()"
    /// Hands a message from the other pane (hover / leave / click / scroll) to this page.
    public static func receive(_ messageJSON: String) -> String { "window.__paperlens && window.__paperlens.receive(\(messageJSON))" }
}

public enum WebPageError: LocalizedError {
    case loadFailed(String)
    case timeout
    case noText
    case blocked
    case script(String)

    public var errorDescription: String? {
        switch self {
        case .loadFailed(let m): return L("Couldn't open the page: \(m)")
        case .timeout: return L("The page did not finish loading in time.")
        case .noText: return L("No text to translate was found. If the link opens a PDF, download it and add the file.")
        case .blocked: return L("The site blocks automated visits and showed only a check page. Download the PDF in your browser and add the file.")
        case .script(let m): return L("Page script error: \(m)")
        }
    }
}

/// An off-screen web view for importing a page (and for CLI screenshots of the translated page).
@MainActor
public final class WebPageSession: NSObject, WKNavigationDelegate {
    public let webView: WKWebView
    private let window: NSWindow
    private var continuation: CheckedContinuation<Void, Error>?

    public init(size: CGSize = CGSize(width: 1280, height: 900)) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        webView = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
        // A window keeps WebKit laying out and painting even though nothing is shown.
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        super.init()
        webView.navigationDelegate = self
    }

    public func load(_ url: URL, timeout: TimeInterval = 45, settle: TimeInterval = 2.5) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            webView.load(URLRequest(url: url, timeoutInterval: timeout))
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(.failure(WebPageError.timeout)) }
        }
        try await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
        _ = try await evaluate(WebPageScript.source() + "\n;true")
    }

    private func finish(_ result: Result<Void, Error>) {
        guard let c = continuation else { return }
        continuation = nil
        c.resume(with: result)
    }

    /// Nothing a page asks for leaves this view. Without an answer here WebKit passes an address it cannot load itself on to the system.
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        return OutsideLink.loads(url) ? .allow : .cancel
    }

    /// A page that does not exist is not a paper. (403 and 503 are let through: some sites answer with them
    /// first and show the content after a check.)
    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame, let status = (navigationResponse.response as? HTTPURLResponse)?.statusCode, status == 404 || status == 410 {
            finish(.failure(WebPageError.loadFailed(L("No such page (HTTP \(status))"))))
            return .cancel
        }
        return .allow
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(WebPageError.loadFailed(error.localizedDescription)))
    }
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(WebPageError.loadFailed(error.localizedDescription)))
    }

    @discardableResult
    public func evaluate(_ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Any?, Error>) in
            webView.evaluateJavaScript(script) { value, error in
                if let error { c.resume(throwing: WebPageError.script(error.localizedDescription)) }
                else { c.resume(returning: value is NSNull ? nil : value) }
            }
        }
    }

    public func extractJSON() async throws -> String {
        guard let json = try await evaluate("window.__paperlens.extract()") as? String else { throw WebPageError.noText }
        return json
    }

    /// PNG of the viewport after scrolling to `y` (CSS px).
    public func snapshot(scrollY: CGFloat = 0) async throws -> Data {
        try await evaluate("window.scrollTo({top: \(Int(scrollY)), behavior: 'instant'}); true")
        try await Task.sleep(nanoseconds: 900_000_000)
        let image: NSImage = try await withCheckedThrowingContinuation { c in
            webView.takeSnapshot(with: nil) { image, error in
                if let image { c.resume(returning: image) }
                else { c.resume(throwing: error ?? WebPageError.script("snapshot")) }
            }
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { throw WebPageError.script("snapshot") }
        return png
    }
}

public enum WebPageImporter {
    public static let version = "web-1"

    public static func paperID(for url: URL) -> String {
        "web-" + String(Hashing.sha256(Data(url.absoluteString.utf8)).prefix(12))
    }

    /// Opens the page, collects its translatable text units and writes translation.json + web.json.
    /// An existing translation in `directory` is kept for units whose text did not change.
    @MainActor
    public static func importPage(url: URL, into directory: URL) async throws -> (PaperDocument, WebPageIndex) {
        let session = WebPageSession()
        try await session.load(url)
        return try build(extractJSON: try await session.extractJSON(), url: url, directory: directory)
    }

    struct Extract: Decodable {
        struct Unit: Decodable { var key: String; var tag: String; var hidden: Bool? }
        var url: String
        var title: String
        var units: [Unit]
    }

    /// The "checking your browser" page some sites (OpenReview, Cloudflare) answer with instead of the content.
    static func isBotCheck(title: String, unitCount: Int) -> Bool {
        let signs = ["verifying your browser", "checking your browser", "just a moment", "attention required", "verify you are human", "are you a robot", "access denied"]
        return unitCount <= 25 && signs.contains { title.lowercased().contains($0) }
    }

    public static func build(extractJSON: String, url: URL, directory: URL) throws -> (PaperDocument, WebPageIndex) {
        let extract = try JSONDecoder().decode(Extract.self, from: Data(extractJSON.utf8))
        guard !extract.units.isEmpty else { throw WebPageError.noText }
        if isBotCheck(title: extract.title, unitCount: extract.units.count) { throw WebPageError.blocked }
        let splitter = SentenceSplitter()
        var paragraphs: [Paragraph] = []
        var units: [WebPageIndex.Unit] = []
        for unit in extract.units {
            let pieces = splitter.split(unit.key)
            guard !pieces.isEmpty else { continue }
            let pid = "p\(paragraphs.count + 1)"
            paragraphs.append(Paragraph(id: pid, sentences: pieces.enumerated().map { Sentence(id: "\(pid)-s\($0.offset + 1)", text: $0.element) }))
            units.append(WebPageIndex.Unit(id: pid, key: unit.key, tag: unit.tag, hidden: unit.hidden))
        }
        let titleText = extract.title.isEmpty ? (url.host ?? url.absoluteString) : extract.title
        let title = Paragraph(id: "p0", sentences: [Sentence(id: "p0-s1", text: titleText)])
        var meta = PaperMeta(extractorVersion: version, sourceURL: url.absoluteString)
        meta.webIndexPath = WebPageIndex.fileName
        let paper = Paper(id: paperID(for: url), source: .web, arxivId: nil, title: title, authors: [], abstract: nil,
                          sections: [Section(id: "sec1", level: 1, blocks: paragraphs.map { .paragraph($0) })], inlineMath: [:], meta: meta)
        // Re-import: the page may have changed, so paragraph ids shift. Carry translations over by source text.
        var translation = Translation()
        if let existing = try? PaperDocument.load(from: directory), let oldIndex = try? WebPageIndex.load(from: directory) {
            translation.targetLanguage = existing.translation.targetLanguage
            var byKey: [String: (String, TranslatedParagraph)] = [:]
            for u in oldIndex.units { if let t = existing.translation.paragraphs[u.id] { byKey[u.key] = (u.id, t) } }
            for u in units {
                guard var (oldID, t) = byKey[u.key] else { continue }
                if oldID != u.id {
                    t.paragraphId = u.id
                    t.sentences = t.sentences.map { s in
                        TranslatedSentence(src: s.src.map { $0.hasPrefix(oldID + "-") ? u.id + $0.dropFirst(oldID.count) : $0 }, ko: s.ko)
                    }
                    oldID = u.id
                }
                translation.paragraphs[u.id] = t
            }
            if let t = existing.translation.paragraphs["p0"] { translation.paragraphs["p0"] = t }
        }
        let doc = PaperDocument(paper: paper, translation: translation)
        let index = WebPageIndex(url: url.absoluteString, title: titleText, units: units)
        try index.save(to: directory)
        try doc.save(to: directory)
        return (doc, index)
    }
}
