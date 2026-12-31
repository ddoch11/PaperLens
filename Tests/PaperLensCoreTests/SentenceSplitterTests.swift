import XCTest
@testable import PaperLensCore

final class SentenceSplitterTests: XCTestCase {
    let splitter = SentenceSplitter()

    func testBasicSplit() {
        let s = splitter.split("We propose a method. It works well. Results follow.")
        XCTAssertEqual(s, ["We propose a method.", "It works well.", "Results follow."])
    }

    func testEtAlDoesNotSplit() {
        let s = splitter.split("This follows Vaswani et al. (2017) closely. We extend it.")
        XCTAssertEqual(s.count, 2)
        XCTAssertTrue(s[0].hasPrefix("This follows"))
    }

    func testAbbreviationsDoNotSplit() {
        let s = splitter.split("See Fig. 3 for details, e.g. the top row. Sec. 4 discusses it.")
        XCTAssertEqual(s.count, 2)
    }

    func testPlaceholdersSurvive() {
        let text = "Let ⟦m1⟧ be the input. Then ⟦m2⟧ follows."
        let s = splitter.split(text)
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(MathPlaceholder.ids(in: s[0]), ["m1"])
        XCTAssertEqual(MathPlaceholder.ids(in: s[1]), ["m2"])
    }

    func testLowercaseContinuationMerges() {
        XCTAssertTrue(splitter.shouldMerge(previous: "This is approx.", next: "half of it."))
        XCTAssertFalse(splitter.shouldMerge(previous: "This is the end.", next: "Next sentence."))
    }

    func testWhitespaceNormalization() {
        let s = splitter.split("Line one\n   continues here .  Second\u{00A0}sentence ( inside ) ends.")
        XCTAssertEqual(s, ["Line one continues here.", "Second sentence (inside) ends."])
    }
}

final class ArxivIDTests: XCTestCase {
    func testParsing() {
        XCTAssertEqual(ArxivID(parsing: "2404.16130")?.description, "2404.16130")
        XCTAssertEqual(ArxivID(parsing: "2404.16130v2")?.version, 2)
        XCTAssertEqual(ArxivID(parsing: "https://arxiv.org/abs/2404.16130v1")?.description, "2404.16130v1")
        XCTAssertEqual(ArxivID(parsing: "https://arxiv.org/pdf/2410.05229")?.base, "2410.05229")
        XCTAssertEqual(ArxivID(parsing: "arxiv.org/html/2410.05229v3/")?.description, "2410.05229v3")
        XCTAssertEqual(ArxivID(parsing: "hep-th/9901001")?.base, "hep-th/9901001")
        XCTAssertNil(ArxivID(parsing: "not an id"))
    }

    func testSitesThatShowArxivPapers() {
        func id(_ link: String) -> String? { URL(string: link).flatMap(ArxivID.init(link:))?.description }
        XCTAssertEqual(id("https://doi.org/10.48550/arXiv.1706.03762"), "1706.03762")
        XCTAssertEqual(id("https://dx.doi.org/10.48550/ARXIV.hep-th/9901001"), "hep-th/9901001")
        XCTAssertEqual(id("https://huggingface.co/papers/2005.08100"), "2005.08100")
        XCTAssertEqual(id("https://www.alphaxiv.org/abs/2508.08435v2"), "2508.08435v2")
        XCTAssertEqual(id("https://www.alphaxiv.org/overview/2508.08435/"), "2508.08435")
        XCTAssertEqual(id("https://www.alphaxiv.org/pdf/2508.08435.pdf"), "2508.08435")
        for other in ["https://doi.org/10.1145/3292500.3330701", "https://huggingface.co/papers", "https://huggingface.co/papers/date/2026-01-01", "https://huggingface.co/blog/2005.08100",
                      "https://huggingface.co/papers/2005.08100/community", "https://example.com/abs/2005.08100", "https://nothuggingface.co/papers/2005.08100", "https://www.alphaxiv.org/explore"] {
            XCTAssertNil(id(other), other)
        }
    }
}
