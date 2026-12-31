import XCTest
import PDFKit
@testable import PaperLensCore

/// Translating into other languages than Korean, and changing the language of a paper.
final class TargetLanguageTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("paperlens-language-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func paper(_ n: Int) -> PaperDocument {
        func p(_ i: Int) -> Paragraph {
            Paragraph(id: "p\(i)", sentences: [Sentence(id: "p\(i)-s1", text: "This is paragraph number \(i)."), Sentence(id: "p\(i)-s2", text: "It has two sentences.")])
        }
        return PaperDocument(paper: Paper(id: "x", source: .arxivHTML, arxivId: nil, title: p(0), authors: [], abstract: nil,
                                          sections: [Section(id: "S1", level: 1, blocks: (1...n).map { .paragraph(p($0)) })], inlineMath: [:],
                                          meta: PaperMeta(extractorVersion: "t")))
    }

    /// Answers with the name of the language it was asked for.
    private struct Fake: TranslationProvider {
        let id = "t", displayName = "t"
        let model: String? = "m"
        var fails: @Sendable ([String]) -> Bool = { _ in false }
        func healthCheck() async -> ProviderHealth { ProviderHealth(installed: true) }
        func completeJSON(instructions: String, input: String, schema: String) async throws -> Any { [:] as [String: Any] }
        func translate(_ r: TranslationRequest) async throws -> [ParagraphOutput] {
            if fails(r.paragraphs.map(\.id)) { throw TranslationError.cliFailed(code: 1, detail: "no") }
            return r.paragraphs.map { p in ParagraphOutput(id: p.id, sentences: p.sentences.map { TranslatedSentence(src: [$0.id], ko: "\(r.language.rawValue):\($0.id)") }) }
        }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        func add(_ e: TranslationEvent) {
            lock.withLock {
                switch e {
                case .languageChanged(let l): list.append("-> \(l.rawValue)")
                case .paragraphUpdated(let t): list.append("\(t.paragraphId) \(t.status.rawValue)")
                default: break
                }
            }
        }
        var events: [String] { lock.withLock { list } }
    }

    private func run(_ doc: PaperDocument, _ language: TargetLanguage?, only: Set<String>? = nil, fails: @escaping @Sendable ([String]) -> Bool = { _ in false }) async throws -> (PaperDocument, [String]) {
        var o = TranslationOptions()
        o.language = language; o.maxParagraphsPerBatch = 2; o.concurrency = 1; o.onlyParagraphIDs = only
        let seen = Seen()
        let out = try await TranslationRunner(document: doc, directory: folder, provider: Fake(fails: fails)).run(options: o) { seen.add($0) }
        return (out, seen.events)
    }

    /// Translations made before there was a choice are not made again.
    func testKoreanStaysValid() async throws {
        XCTAssertEqual(TranslationPrompt.version(for: .ko), "v2-2")
        XCTAssertEqual(TranslationPrompt.version(for: .ja), "v2-2-ja")
        XCTAssertTrue(TranslationPrompt.instructions(paperTitle: "T").contains("into Korean"))
        XCTAssertTrue(TranslationPrompt.instructions(paperTitle: "T").contains("\"ko\":\"번역 문장\""))
        let (first, _) = try await run(paper(5), .ko)
        XCTAssertEqual(first.progress.done, 6)
        let (_, events) = try await run(first, nil)
        XCTAssertEqual(events, [])
    }

    func testANewPaperTakesTheLanguageAtOnce() async throws {
        let (out, events) = try await run(paper(3), .de)
        XCTAssertEqual(events.first, "-> de")
        XCTAssertEqual(out.translation.language, .de)
        XCTAssertEqual(out.translation.paragraphs["p1"]?.promptVersion, "v2-2-de")
        XCTAssertEqual(try PaperDocument.load(from: folder).translation.targetLanguage, "de")
        // Continuing and trying again stay in the paper's language.
        let (_, again) = try await run(out, nil)
        XCTAssertEqual(again, [])
    }

    func testAnotherLanguageReplacesEverything() async throws {
        let (korean, _) = try await run(paper(5), .ko)
        let (out, events) = try await run(korean, .ja)
        XCTAssertEqual(events.first, "-> ja")
        XCTAssertEqual(out.progress.done, 6)
        XCTAssertTrue(out.translation.paragraphs.values.allSatisfy { $0.promptVersion == "v2-2-ja" && $0.sentences.allSatisfy { $0.ko.hasPrefix("ja:") } })
        // No space between two Japanese sentences.
        XCTAssertEqual(out.joined(out.translation.paragraphs["p1"]!.sentences), "ja:p1-s1ja:p1-s2")
        XCTAssertEqual(korean.joined(korean.translation.paragraphs["p1"]!.sentences), "ko:p1-s1 ko:p1-s2")
    }

    /// Nothing came in the new language: the paper keeps the translation it has.
    func testFailuresKeepTheOldTranslation() async throws {
        let (korean, _) = try await run(paper(5), .ko)
        let (out, events) = try await run(korean, .fr) { _ in true }
        XCTAssertEqual(events, [])
        XCTAssertEqual(out.translation.language, .ko)
        XCTAssertEqual(out.progress.done, 6)
        XCTAssertEqual(try PaperDocument.load(from: folder).progress.done, 6)
        // Half of it came: never two languages in one paper.
        let (half, _) = try await run(korean, .fr) { $0.contains("p0") }
        XCTAssertEqual(half.translation.language, .fr)
        XCTAssertFalse(half.translation.paragraphs.values.contains { $0.sentences.contains { $0.ko.hasPrefix("ko:") } })
    }

    func testInstructions() {
        for l in TargetLanguage.allCases where l != .ko {
            let text = TranslationPrompt.instructions(paperTitle: "T", language: l)
            XCTAssertTrue(text.contains("into \(l.englishName)"), l.rawValue)
            XCTAssertFalse(text.contains("Korean"), l.rawValue)
            XCTAssertTrue(TranslationPrompt.outputSchema(for: l).contains("\"text\""))
        }
        XCTAssertEqual(AskPrompt.system(for: .ko), AskPrompt.system)
        XCTAssertTrue(AskPrompt.system(for: .ja).contains("Answer in Japanese"))
        // How long an answer is stays the model's decision, in every language.
        for limit in ["short", "brief", "concise", "sentences"] { XCTAssertFalse(AskPrompt.system(for: .es).contains(limit), limit) }
    }

    func testClaudeEffort() {
        let off = ClaudeCLIProvider(model: "m")
        XCTAssertFalse(off.arguments(instructions: "i", schema: "s").contains("--effort"))
        XCTAssertEqual(off.environment["MAX_THINKING_TOKENS"], "0")
        let high = ClaudeCLIProvider(model: "m", effort: "high")
        XCTAssertEqual(high.arguments(instructions: "i", schema: "s").suffix(2), ["--effort", "high"])
        XCTAssertTrue(high.environment.isEmpty)
    }

    /// What is translated and asked about comes from outside. Neither call gets the user's settings, hooks or MCP servers.
    func testClaudeCallsLeaveTheUsersSetupOut() {
        let translate = ClaudeCLIProvider(model: "m").arguments(instructions: "i", schema: "s")
        let ask = AskAgent.claude.invocation(system: "s", prompt: "p", session: nil, model: nil, effort: nil).arguments
        for args in [translate, ask] {
            XCTAssertEqual(args.firstIndex(of: "--tools").map { args[$0 + 1] }, "")
            XCTAssertEqual(args.firstIndex(of: "--setting-sources").map { args[$0 + 1] }, "project")
            XCTAssertTrue(args.contains("--strict-mcp-config"))
        }
    }

    func testFigureNamesInOtherLanguages() {
        for (caption, label) in [("図3 概要", "Figure 3"), ("图 2：结果", "Figure 2"), ("Abbildung 4: x", "Figure 4"), ("Figura 1. x", "Figure 1"), ("그림 5. x", "Figure 5"), ("Figure 6: x", "Figure 6")] {
            XCTAssertEqual(PagePicture.label(of: caption), label)
        }
    }

    func testPDFInOtherLanguages() throws {
        let url = try LayoutTests.makePDF()
        defer { try? FileManager.default.removeItem(at: url) }
        let (source, layout) = try LayoutExtractor.importPaper(pdfURL: url, into: folder)
        for (language, text) in [(TargetLanguage.ja, "これは翻訳された文である。"), (.zhHans, "这是翻译后的句子。"), (.zhHant, "這是翻譯後的句子。"), (.fr, "L’élève a été très étonné.")] {
            var doc = source
            doc.translation = Translation(targetLanguage: language.rawValue)
            for p in doc.paper.translatableParagraphs() {
                doc.translation.paragraphs[p.id] = TranslatedParagraph(paragraphId: p.id, sourceHash: Hashing.sha256(p.text), status: .done, alignment: .sentence,
                                                                       sentences: p.sentences.map { TranslatedSentence(src: [$0.id], ko: text) }, provider: "t", model: nil, promptVersion: "t")
            }
            let result = try TranslatedPDFRenderer.render(document: doc, layout: layout, pdfURL: folder.appendingPathComponent("paper.pdf"), directory: folder)
            XCTAssertEqual(result.rendered.count, layout.units.count)
            let page = try XCTUnwrap(PDFDocument(url: folder.appendingPathComponent(TranslatedPDFRenderer.pdfFileName))?.page(at: 0)?.string)
            XCTAssertTrue(page.replacingOccurrences(of: "\n", with: "").contains(text), "\(language.rawValue): \(page.prefix(200))")
        }
    }
}
