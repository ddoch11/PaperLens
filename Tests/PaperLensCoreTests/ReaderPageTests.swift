import WebKit
import XCTest
@testable import PaperLensCore

/// How a paper stands on the reader page: reader.html is opened and measured.
@MainActor
final class ReaderPageTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("reader-page-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func p(_ n: Int, _ text: String) -> Paragraph { Paragraph(id: "p\(n)", sentences: [Sentence(id: "p\(n)-s1", text: text)]) }

    private func open(_ blocks: [Block], width: CGFloat = 1100) async throws -> WKWebView {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 800))
        web.loadFileURL(try ReaderBundle.install(into: folder).appendingPathComponent("reader.html"), allowingReadAccessTo: folder)
        for _ in 0..<200 { if try await web.evaluateJavaScript("typeof window.PaperLens") as? String == "object" { break }; try await Task.sleep(for: .milliseconds(20)) }
        let paper = Paper(id: "p", source: .arxivHTML, arxivId: nil, title: p(0, "A title"), authors: [], abstract: nil,
                          sections: [Section(id: "s1", level: 1, blocks: blocks)], inlineMath: [:], meta: PaperMeta(extractorVersion: "t"))
        let json = String(decoding: try JSONCoding.encoder.encode(PaperDocument(paper: paper, translation: Translation())), as: UTF8.self)
        _ = try await web.evaluateJavaScript("window.PaperLens.load(\(json), { embedded: true }); true")
        return web
    }
    private func number(_ web: WKWebView, _ script: String) async throws -> Double { (try await web.evaluateJavaScript(script) as? NSNumber)?.doubleValue ?? .nan }

    /// A figure that is narrower than the text stood at its right edge, and small parts one below the other.
    func testFiguresStandInTheMiddle() async throws {
        func picture(_ width: Int) -> String { "<svg xmlns='http://www.w3.org/2000/svg' width='\(width)' height='80'><rect width='\(width)' height='80'/></svg>" }
        let web = try await open([.figure(Figure(id: "f1", images: ["a.svg"], svg: ["a.svg": picture(300)])),
                                  .figure(Figure(id: "f2", images: ["b.svg", "c.svg"], svg: ["b.svg": picture(200), "c.svg": picture(240)]))])
        let off = try await number(web, "(() => { const r = document.querySelector('#f1 .pl-img-btn').getBoundingClientRect(), t = document.querySelector('.pl-title, .pl-row').getBoundingClientRect(); return Math.abs((r.left + r.right) - (t.left + t.right)) / 2; })()")
        XCTAssertLessThan(off, 1)
        let apart = try await number(web, "(() => { const [a, b] = [...document.querySelectorAll('#f2 .pl-img-btn')].map(e => e.getBoundingClientRect()); return Math.abs(a.bottom - b.bottom) + (b.left > a.right ? 0 : 1000); })()")
        XCTAssertLessThan(apart, 1, "side by side")
    }

    func testAWideTableTakesTheMargins() async throws {
        let row = "<tr>" + (1...16).map { "<td>column \($0)</td>" }.joined() + "</tr>"
        let blocks = [Block.table(Table(id: "t1", html: "<table>\(row)\(row)</table>"))], hidden = "(e => e.scrollWidth - e.clientWidth)(document.querySelector('.pl-table-scroll'))"
        let web = try await open(blocks, width: 1500), wide = try await number(web, "document.querySelector('.pl-table-scroll').clientWidth - document.querySelector('.pl-row').clientWidth")
        XCTAssertGreaterThan(wide, 100)
        let cut = try await number(web, hidden), page = try await number(web, "document.documentElement.scrollWidth - innerWidth")
        XCTAssertEqual(cut, 0)
        XCTAssertEqual(page, 0, "the page itself does not scroll sideways")
        let narrow = try await open(blocks, width: 700), rest = try await number(narrow, hidden), edge = try await number(narrow, "innerWidth - document.querySelector('.pl-table-scroll').getBoundingClientRect().right")
        XCTAssertGreaterThan(rest, 100)
        XCTAssertGreaterThanOrEqual(edge, 23)
    }

    func testAFormulaGetsItsSizeBack() async throws {
        let long = (1...7).map { "x_{\($0)}\\,y_{\($0)}" }.joined(separator: " + ")
        let web = try await open([.equation(Equation(id: "e1", latex: long, number: "1"))]), size = "parseFloat(getComputedStyle(document.querySelector('.pl-one .pl-eq-math')).fontSize)"
        let before = try await number(web, size)
        _ = try await web.evaluateJavaScript("window.PaperLens.setMode('compare'); true")
        let beside = try await number(web, size)
        _ = try await web.evaluateJavaScript("window.PaperLens.setMode('translation'); true")
        let after = try await number(web, size)
        XCTAssertLessThan(beside, before, "it is too wide for one pane")
        XCTAssertEqual(after, before)
    }

    func testParagraphsWaitOnlyWhileSomebodyTranslates() async throws {
        let web = try await open([.paragraph(p(1, "One.")), .paragraph(p(2, "Two."))]), shown = "[...document.querySelectorAll('.pl-badge-pending')].filter(e => getComputedStyle(e).display !== 'none').length"
        let idle = try await number(web, shown)
        _ = try await web.evaluateJavaScript("window.PaperLens.setTranslating(true); true")
        let busy = try await number(web, shown)
        _ = try await web.evaluateJavaScript("window.PaperLens.setTranslating(false); true")
        let done = try await number(web, shown)
        XCTAssertEqual([idle, busy, done], [0, 3, 0])
    }
}
