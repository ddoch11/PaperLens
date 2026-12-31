import CoreText
import WebKit
import XCTest
@testable import PaperLensCore

/// What stands on the screen of a summary video: film.html is opened the way the renderer opens it, and read back.
@MainActor
final class FilmPageTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("film-page-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    /// The page with these scenes on it, two seconds for every line.
    private func open(_ scenes: String, figures: [Figure] = []) async throws -> (page: WKWebView, timing: FilmTiming) {
        let board = Storyboard(title: "t", scenes: try JSONDecoder().decode([Storyboard.Scene].self, from: Data(scenes.utf8))), timing = FilmTiming(board, seconds: board.spoken.map { _ in 2 })
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 540))
        page.loadFileURL(try ReaderBundle.install(into: folder).appendingPathComponent("film.html"), allowingReadAccessTo: folder)
        for _ in 0..<200 { if try await page.evaluateJavaScript("typeof Film") as? String == "object" { break }; try await Task.sleep(for: .milliseconds(20)) }
        let paper = Paper(id: "p", source: .pdf, arxivId: nil, title: Paragraph(id: "p0", sentences: [Sentence(id: "p0-s1", text: "t")]), authors: [], abstract: nil,
                          sections: [Section(id: "s1", level: 1, blocks: figures.map { .figure($0) })], inlineMath: [:], meta: PaperMeta(extractorVersion: "t"))
        func json<T: Encodable>(_ v: T) throws -> String { String(decoding: try JSONCoding.encoder.encode(v), as: UTF8.self) }
        let input = "{\"storyboard\":\(try json(board)),\"timing\":\(try json(timing)),\"paper\":\(try json(PaperDocument(paper: paper, translation: Translation()))),\"basePath\":\"\(folder.absoluteString)\",\"about\":{\"title\":\"t\",\"by\":\"\",\"of\":\"논문의\"},\"width\":960}"
        let problems: [String]? = try await page.callAsyncJavaScript("return (await Film.open(JSON.parse(input))).problems.map(p => p.text)", arguments: ["input": input], contentWorld: .page) as? [String]
        XCTAssertEqual(problems, [])
        return (page, timing)
    }
    private func read(_ page: WKWebView, _ script: String) async throws -> [String] { try await page.callAsyncJavaScript("return \(script)", contentWorld: .page) as? [String] ?? [] }
    private func measure(_ page: WKWebView, _ script: String) async throws -> [[Double]] {
        try await page.callAsyncJavaScript("const box = e => { const r = e.getBoundingClientRect(); return [r.left, r.top, r.right, r.bottom]; }; return \(script)", contentWorld: .page) as? [[Double]] ?? []
    }

    func testAColourMarkMayHoldBrackets() async throws {
        let lines = ["키 [blue:[0, 1, 0]]에 값 [gold:[3, 1]]을 묶었다", "행렬 [green:[[1, 0], [0, 1]]]과 [6,2]", "[red:구간 [0, 1)]에서 [teal:(0, 1]]까지", "[blue:$x_{[1]}$]은 [gold:값(value)]이다",
                     "하나가 모자란 [blue:[0, 1, 0]에 값 [gold:[3, 1]]", "끝이 없는 [purple:벡터다"]
        let scenes = lines.map { "{\"kind\":\"statement\",\"lines\":[\"\($0)\"],\"beats\":[{\"sub\":\"\($0)\",\"tts\":\"가\"}]}" }
        let (page, timing) = try await open("[\(scenes.joined(separator: ","))]")
        // The formula letters come with marks of no width.
        let shown = try await read(page, "[...document.querySelectorAll('.say p')].map(p => (p.textContent + ' | ' + [...p.querySelectorAll('span')].filter(s => /^(blue|green|gold|red|purple|teal)$/.test(s.className)).map(s => s.textContent).join(' | ')).replace(/\\u200b/g, ''))")
        XCTAssertEqual(shown, ["키 [0, 1, 0]에 값 [3, 1]을 묶었다 | [0, 1, 0] | [3, 1]", "행렬 [[1, 0], [0, 1]]과 [6,2] | [[1, 0], [0, 1]]", "구간 [0, 1)에서 (0, 1]까지 | 구간 [0, 1) | (0, 1]", "x[1]은 값(value)이다 | x[1] | 값(value)",
                               "하나가 모자란 [0, 1, 0]에 값 [3, 1] | [0, 1, 0] | [3, 1]", "끝이 없는 벡터다 | "])
        for (scene, line) in zip(timing.scenes, shown) {
            let caption = try await read(page, "(Film.seek(\(scene.start + 1)), [document.getElementById('caption').textContent.replace(/\\u200b/g, '')])")
            XCTAssertEqual(caption, [String(line.prefix { $0 != "|" }.dropLast())])
        }
        XCTAssertEqual(Storyboard.words(lines[0]), "키 [0, 1, 0]에 값 [3, 1]을 묶었다")
    }

    func testIndexLettersAreSetSmall() async throws {
        let (page, _) = try await open(#"[{"kind":"table","columns":["모델","전이 행렬 Aₜ"],"cells":[["Mamba2","λₜI"],["셀프","O(n²·d)"],["수","10⁻³"]],"source":"표 1","beats":[{"sub":"가","tts":"가"}]}]"#)
        let cells = try await read(page, "[...document.querySelectorAll('.sheet th, .sheet td')].map(c => c.innerHTML)")
        XCTAssertEqual(cells, ["모델", "전이 행렬 A<sub>t</sub>", "Mamba2", "λ<sub>t</sub>I", "셀프", "O(n<sup>2</sup>·d)", "수", "10<sup>−3</sup>"])
    }

    /// A formula that is too wide used to push its note out of the white line, and off the screen.
    func testNotesOfALongFormulaStayInTheirLine() async throws {
        let long = #"\\cos(\\omega(pos+k))=\\cos(\\omega k)\\,\\cos(\\omega\\,pos)-\\sin(\\omega k)\\,\\sin(\\omega\\,pos)"#
        let (page, _) = try await open("[{\"kind\":\"derive\",\"heading\":\"가\",\"steps\":[{\"tex\":\"a=b\",\"note\":\"짧은 줄\"},{\"tex\":\"\(long)\",\"note\":\"코사인도 같은 두 값의 선형 결합이다\"}],\"beats\":[{\"sub\":\"가\",\"tts\":\"가\"}]}]")
        let rows = try await measure(page, "[...document.querySelectorAll('.step')].map(box)"), notes = try await measure(page, "[...document.querySelectorAll('.step .n')].map(box)"), formulas = try await measure(page, "[...document.querySelectorAll('.step .f > span')].map(box)")
        XCTAssertEqual(rows.count, 2)
        for i in rows.indices {
            XCTAssertLessThanOrEqual(notes[i][2], rows[i][2]); XCTAssertGreaterThanOrEqual(formulas[i][0], rows[i][0])
            XCTAssertLessThan(formulas[i][2], notes[i][0])
            XCTAssertEqual(notes[i][0], notes[0][0], accuracy: 0.5, "all notes begin at one place"); XCTAssertEqual(formulas[i][2], formulas[0][2], accuracy: 0.5)
        }
    }

    /// "1 - 2 sigmoid(x)" ends below zero. With the axis at the lowest value it seemed to end at zero.
    func testTheAxisOfACurveStandsAtZero() async throws {
        let plot = { (fn: String) in "[{\"kind\":\"plot\",\"heading\":\"가\",\"curves\":[{\"fn\":\"\(fn)\",\"text\":\"곡선\"}],\"x\":{\"label\":\"축\",\"min\":-5,\"max\":5},\"beats\":[{\"sub\":\"가\",\"tts\":\"가\"}]}]" }
        func axis(_ fn: String) async throws -> (axis: Double, foot: Double, zero: Bool) {
            let (page, _) = try await open(plot(fn))
            let boxes = try await measure(page, "[...document.querySelectorAll('.plot > g > path')].map(box)"), texts = try await read(page, "[...document.querySelectorAll('.plot-text')].map(e => e.textContent)")
            return ((boxes[2][1] + boxes[2][3]) / 2, boxes[0][3], texts.contains("0"))
        }
        let below = try await axis("1-2*sigmoid(x)"), above = try await axis("sigmoid(x)")
        XCTAssertTrue(below.zero); XCTAssertGreaterThan(below.foot - below.axis, 80)
        XCTAssertFalse(above.zero); XCTAssertEqual(above.axis, above.foot, accuracy: 2)
    }

    func testTheFrameOfAPartIsSeenWhole() async throws {
        let file = folder.appendingPathComponent("a.png")
        try FigureFrameTests.png(FigureFrameTests.drawing()).write(to: file)
        let zooms = ["[0,0,0.4,1]", "[0.6,0,1,1]", "[0,0,1,0.3]", "[0.5,0.7,1,1]"]
        let (page, timing) = try await open("[{\"kind\":\"figure\",\"figure\":\"fig1\",\"heading\":\"가\",\"beats\":[\(zooms.map { "{\"sub\":\"가\",\"tts\":\"가\",\"zoom\":\($0)}" }.joined(separator: ","))]}]",
                                            figures: [Figure(id: "fig1", images: ["a.png"], caption: nil, label: "Figure 1")])
        for beat in timing.scenes[0].beats {
            let r = try await measure(page, "(Film.seek(\(beat.end - 0.05)), ['.stage', '.around'].map(s => box(document.querySelector(s))))")
            for k in 0..<4 { XCTAssertGreaterThan((r[1][k] - r[0][k]) * (k < 2 ? 1 : -1), 3, "side \(k)") }
        }
    }

    /// The words on an arrow grow pale with it. The line must not show through behind them.
    func testALineStaysHiddenBehindPaleWords() async throws {
        let (page, timing) = try await open(#"[{"kind":"flow","heading":"가","nodes":[{"id":"a","text":"가","at":[0,0]},{"id":"b","text":"나","at":[1,1]},{"id":"c","text":"다","at":[2,0]}],"edges":[{"from":"a","to":"b","text":"더한다"}],"beats":[{"sub":"가","tts":"가","focus":["c"]}]}]"#)
        let seen = try await read(page, "(Film.seek(\(timing.duration - 0.5)), [getComputedStyle(document.querySelector('.wire-text')).opacity, getComputedStyle(document.querySelector('.wire-text > span')).opacity])")
        XCTAssertEqual(seen.compactMap(Double.init), [1, 0.35])
    }
}

/// Where the frame around a part of a figure stands.
final class FigureFrameTests: XCTestCase {
    /// Two boxes with words in them, arrows and labels, 1000 x 500 dots.
    static func drawing() -> CGImage {
        let ctx = CGContext(data: nil, width: 1000, height: 500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 500))
        func words(_ s: String, _ x: CGFloat, _ y: CGFloat) {
            ctx.textPosition = CGPoint(x: x, y: 500 - y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 22, nil)])), ctx)
        }
        ctx.setLineWidth(3)
        for x in [80.0, 620] { ctx.stroke(CGRect(x: x, y: 500 - 220, width: 280, height: 160)); ctx.move(to: CGPoint(x: x + 140, y: 500 - 340)); ctx.addLine(to: CGPoint(x: x + 140, y: 500 - 232)); ctx.strokePath() }
        words("Learning", 170, 130); words("Algorithm", 165, 160)
        words("Sequence Model", 680, 130); words("Dynamics", 715, 160)
        words("target", 100, 380); words("observation", 240, 380)
        words("(delayed) target", 560, 380); words("observation", 800, 380)
        return ctx.makeImage()!
    }
    static func png(_ image: CGImage) -> Data {
        let data = NSMutableData(), to = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(to, image, nil); CGImageDestinationFinalize(to)
        return data as Data
    }
    private func cut(_ z: [Double], _ f: FigureFrame) -> [CGRect] {
        let frame = CGRect(x: z[0] * f.size.width, y: z[1] * f.size.height, width: (z[2] - z[0]) * f.size.width, height: (z[3] - z[1]) * f.size.height)
        return f.pieces.map(\.rect).filter { let r = $0.insetBy(dx: 2, dy: 2); return frame.intersects(r) && !frame.contains(r) }
    }

    func testReadsWordsAndBoxes() throws {
        let f = try XCTUnwrap(FigureFrame(Self.drawing()))
        XCTAssertEqual(f.pieces.filter { $0.kind == .box }.count, 2)
        // "(delayed) target" is one piece, and the two arrows are none.
        XCTAssertEqual(f.pieces.filter { $0.kind == .words }.count, 8)
        let delayed = try XCTUnwrap(f.pieces.first { abs($0.rect.minX - 562) < 5 && $0.rect.midY > 300 })
        XCTAssertEqual(delayed.rect.width, 160, accuracy: 25)
    }

    func testNothingIsCut() throws {
        let f = try XCTUnwrap(FigureFrame(Self.drawing()))
        // Through a box, through words beside it, right at the edge of some words, and a part that is good as it is.
        let asked: [[Double]] = [[0.55, 0.4, 0.97, 0.9], [0.1, 0.05, 0.62, 0.5], [0.06, 0.66, 0.36, 0.82], [0.04, 0.05, 0.42, 0.9]]
        for z in asked {
            let s = f.settled(z)
            XCTAssertEqual(cut(s, f), [], "\(z) → \(s)")
            for k in 0..<4 { XCTAssertEqual(s[k], z[k], accuracy: 0.15) }
            for (again, first) in zip(f.settled(s), s) { XCTAssertEqual(again, first, accuracy: 0.002, "a good frame stays") }
        }
        XCTAssertFalse(cut(asked[0], f).isEmpty)
        // The labels under the right box were asked for, its lower side was not.
        let labels = f.settled(asked[0])
        XCTAssertGreaterThan(labels[1], 0.44); XCTAssertGreaterThan(labels[3], 0.78)
        XCTAssertEqual(f.settled(asked[3])[0], 0.04, accuracy: 0.01)
    }

    func testAVerySmallPartGetsWider() {
        let f = FigureFrame(size: CGSize(width: 1000, height: 500), pieces: []), s = f.settled([0.98, 0.5, 1, 0.52])
        XCTAssertEqual((s[2] - s[0]) * (s[3] - s[1]), 0.06, accuracy: 0.001)
        XCTAssertLessThanOrEqual(s[2], 1.01)
        XCTAssertEqual(f.settled([0.2, 0.7, 0.6, 0.1]), [0.2, 0.1, 0.6, 0.7])
    }

    /// Of a table or a plot that fills the figure a part can still be shown.
    func testAPartOfALargeBoxStaysThere() {
        let f = FigureFrame(size: CGSize(width: 1000, height: 500), pieces: [.init(kind: .box, rect: CGRect(x: 60, y: 40, width: 900, height: 420))])
        for (a, b) in zip(f.settled([0.3, 0.3, 0.6, 0.6]), [0.3, 0.3, 0.6, 0.6]) { XCTAssertEqual(a, b, accuracy: 0.001) }
    }

    func testOnlyFiguresThatWereSeenAreFramed() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.png(Self.drawing()).write(to: file)
        let figure = { (id: String) in "{\"kind\":\"figure\",\"figure\":\"\(id)\",\"beats\":[{\"sub\":\"가\",\"tts\":\"가\"},{\"sub\":\"가\",\"tts\":\"가\",\"zoom\":[0.55,0.4,0.97,0.9]}]}" }
        let board = Storyboard(title: "", scenes: try JSONDecoder().decode([Storyboard.Scene].self, from: Data("[\(figure("fig1")),\(figure("fig2"))]".utf8)))
        let framed = board.framed(by: [.init(id: "fig1", label: nil, caption: "", file: file)])
        XCTAssertNil(framed.scenes[0].beats[0].zoom)
        XCTAssertGreaterThan(try XCTUnwrap(framed.scenes[0].beats[1].zoom)[1], 0.44)
        XCTAssertEqual(framed.scenes[1], board.scenes[1])
    }
}
