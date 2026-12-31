import WebKit
import XCTest
@testable import PaperLensCore

@MainActor
final class ReadingPlacesTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testPlacesAreKept() {
        var places = ReadingPlaces(in: folder)
        XCTAssertNil(places["a", .page])
        places["a", .page] = ReadingPlace(a: .init(id: "p7", f: 0.25, y: 240), p: 0.5)
        places["a", .pdf] = ReadingPlace(p: 0.75)
        places["b", .page] = ReadingPlace(p: 2)
        places.save(in: folder)
        let again = ReadingPlaces(in: folder)
        XCTAssertEqual(again["a", .page], ReadingPlace(a: .init(id: "p7", f: 0.25, y: 240), p: 0.5))
        XCTAssertEqual(again["a", .pdf], ReadingPlace(p: 0.75), "each view has its own")
        XCTAssertEqual(again["b", .page]?.p, 1)
        XCTAssertNil(again["b", .pdf])
    }

    /// The script of a site can write such a message, too.
    func testOnlyAPlaceGetsIn() {
        func place(_ a: Any, _ p: Any) -> ReadingPlace? { ReadingPlace(message: ["a": a, "p": p]) }
        XCTAssertEqual(place(["id": "p7", "n": 1, "f": -0.5, "y": 240.0] as [String: Any], 0.5), ReadingPlace(a: .init(id: "p7", n: 1, f: -0.5, y: 240), p: 0.5))
        XCTAssertEqual(place(NSNull(), 0.5), ReadingPlace(p: 0.5), "no paragraph at that line")
        for odd in [["id": String(repeating: "x", count: 65), "f": 0.0, "y": 1.0], ["id": "p7", "f": Double.infinity, "y": 1.0], ["id": "p7", "f": 0.0, "y": -5.0], ["id": "", "f": 0.0, "y": 1.0]] as [[String: Any]] {
            XCTAssertEqual(place(odd, 0.5), ReadingPlace(p: 0.5))
        }
        XCTAssertNil(place(NSNull(), "0.5"))
        XCTAssertNil(place(NSNull(), Double.nan))
        XCTAssertEqual(place(NSNull(), 7)?.p, 1)
    }

    /// The last place a page told.
    private final class Ear: NSObject, WKScriptMessageHandler {
        var place: [String: Any]?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any], body["type"] as? String == "place" { place = body }
        }
        func hear() async throws -> ReadingPlace? {
            for _ in 0..<100 where place == nil { try await Task.sleep(for: .milliseconds(20)) }
            defer { place = nil }
            return place.flatMap(ReadingPlace.init(message:))
        }
    }

    private func page() -> (WKWebView, Ear) {
        let ear = Ear(), config = WKWebViewConfiguration()
        config.userContentController.add(ear, name: "paperlens")
        return (WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: config), ear)
    }

    /// A page that is not on a screen does not tell itself that it was scrolled.
    private func scroll(_ web: WKWebView, _ y: Int) async throws { _ = try await web.evaluateJavaScript("window.scrollTo(0, \(y)); window.dispatchEvent(new Event('scroll')); true") }
    private func number(_ web: WKWebView, _ script: String) async throws -> Double { (try await web.evaluateJavaScript(script) as? NSNumber)?.doubleValue ?? .nan }

    private func paper(_ id: String, pages: Int) throws -> String {
        func p(_ n: Int) -> Paragraph { Paragraph(id: "p\(n)", sentences: [Sentence(id: "p\(n)-s1", text: String(repeating: "Words of paragraph \(n) in \(id). ", count: 5 + n % 7))]) }
        let paper = Paper(id: id, source: .arxivHTML, arxivId: nil, title: p(0), authors: [], abstract: nil,
                          sections: [Section(id: "s1", level: 1, blocks: (1...pages).map { .paragraph(p($0)) })], inlineMath: [:], meta: PaperMeta(extractorVersion: "t"))
        return String(decoding: try JSONCoding.encoder.encode(PaperDocument(paper: paper, translation: Translation())), as: UTF8.self)
    }

    /// Two papers with the same paragraph ids: each comes back to where it was left.
    func testAPaperComesBackToItsPlace() async throws {
        let (web, ear) = page()
        web.loadFileURL(try ReaderBundle.install(into: folder).appendingPathComponent("reader.html"), allowingReadAccessTo: folder)
        for _ in 0..<200 { if try await web.evaluateJavaScript("typeof window.PaperLens") as? String == "object" { break }; try await Task.sleep(for: .milliseconds(20)) }
        func open(_ id: String, _ place: ReadingPlace?) async throws -> ReadingPlace? {
            ear.place = nil
            _ = try await web.evaluateJavaScript("window.PaperLens.load(\(try paper(id, pages: 60)), { place: \(place?.json ?? "null") }); true")
            for _ in 0..<100 where ear.place == nil { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(ear.place?["paper"] as? String, id)
            return try await ear.hear()
        }
        let top = try await open("a", nil)
        XCTAssertEqual(top?.p, 0)
        try await scroll(web, 2345)
        let left = try await ear.hear()
        XCTAssertGreaterThan(left?.p ?? 0, 0.1)
        _ = try await open("b", nil)
        let elsewhere = try await number(web, "scrollY")
        XCTAssertEqual(elsewhere, 0)
        try await scroll(web, 900)
        let other = try await ear.hear()
        _ = try await open("a", left)
        let back = try await number(web, "scrollY")
        XCTAssertEqual(back, 2345, accuracy: 1.5)
        _ = try await open("b", other)
        let second = try await number(web, "scrollY")
        XCTAssertEqual(second, 900, accuracy: 1.5)

        // A narrower window breaks the lines anew: the same words are at the line that is read at.
        let line = "Math.max(80, innerHeight * 0.3)", at = "(() => { const r = document.querySelector('[data-pid=\"\(left?.a?.id ?? "")\"]').getBoundingClientRect(); return (\(line) - r.top) / r.height; })()"
        web.frame.size = CGSize(width: 620, height: 560)
        for _ in 0..<100 { if try await number(web, "innerWidth") == 620 { break }; try await Task.sleep(for: .milliseconds(20)) }
        _ = try await open("a", left)
        let share = try await number(web, at)
        XCTAssertEqual(share, left?.a?.f ?? .nan, accuracy: 0.03)
    }

    func testAWebPageComesBackToItsPlace() async throws {
        let (web, ear) = page()
        let html = "<body style='width:600px'>" + (1...60).map { "<p>\(String(repeating: "Words of paragraph \($0). ", count: 8 + $0 % 5))</p>" }.joined() + "</body>"
        func open() async throws {
            web.loadHTMLString(html, baseURL: nil)
            for _ in 0..<200 where web.isLoading { try await Task.sleep(for: .milliseconds(20)) }
            _ = try await web.evaluateJavaScript(WebPageScript.source() + "\n;true")
            let extracted = try await web.evaluateJavaScript("window.__paperlens.extract()") as? String
            let units = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(XCTUnwrap(extracted).utf8)) as? [String: Any])?["units"] as? [[String: Any]])
            let words = Dictionary(uniqueKeysWithValues: units.enumerated().map { ($1["key"] as! String, ["id": "p\($0 + 1)", "s": [["ko": "\($0 + 1)번째 문단의 번역. 원문보다 짧다.", "src": "", "sids": [0]]]] as [String: Any]) })
            _ = try await web.evaluateJavaScript("window.__paperlens.setTranslations(\(String(decoding: try JSONSerialization.data(withJSONObject: words), as: UTF8.self))); true")
        }
        try await open()
        try await scroll(web, 1000)
        let told = try await ear.hear(), left = try XCTUnwrap(told)
        XCTAssertNotNil(left.a)
        try await open()
        let top = try await number(web, "scrollY")
        XCTAssertEqual(top, 0)
        _ = try await web.evaluateJavaScript(WebPageScript.returnTo(left.json))
        let back = try await number(web, "scrollY")
        XCTAssertEqual(back, 1000, accuracy: 1.5)
        // The paragraph is gone: about as far down.
        _ = try await web.evaluateJavaScript(WebPageScript.returnTo(ReadingPlace(a: .init(id: "p999", f: 0, y: 10), p: 0.5).json))
        let share = try await number(web, "scrollY / (document.documentElement.scrollHeight - innerHeight)")
        XCTAssertEqual(share, 0.5, accuracy: 0.01)
    }
}
