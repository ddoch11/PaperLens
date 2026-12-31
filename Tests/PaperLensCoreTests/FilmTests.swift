import XCTest
@testable import PaperLensCore

final class FilmTests: XCTestCase {
    private func scene(_ json: String) throws -> Storyboard.Scene { try JSONDecoder().decode(Storyboard.Scene.self, from: Data(json.utf8)) }
    private func beats(_ extra: String = "") -> String { "\"beats\":[{\"sub\":\"점수를 봅니다.\",\"tts\":\"점수를 봅니다.\"\(extra)}]" }
    private func texts(_ s: Storyboard.Scene, known: Set<Double> = [28.4, 26.36], figures: Set<String> = ["fig1"]) -> [String] {
        Storyboard(title: "t", scenes: [s]).problems(known: known, figures: figures, whole: false).map(\.text)
    }

    // MARK: Reading

    func testReadsAStoryboardWithWordsAroundIt() throws {
        let b = try Storyboard.read("여기 있습니다.\n```json\n{\"title\":\"제목\",\"scenes\":[{\"kind\":\"statement\",\"lines\":[\"가\"],\"beats\":[{\"sub\":\"가\",\"tts\":\"가\",\"show\":[0,\"1\"]}]}]}\n```")
        XCTAssertEqual(b.title, "제목")
        XCTAssertEqual(b.scenes[0].beats[0].show, ["0", "1"])
        XCTAssertThrowsError(try Storyboard.read("죄송합니다.")) { XCTAssertEqual($0 as? Storyboard.Unreadable, .noJSON) }
        XCTAssertThrowsError(try Storyboard.read("{\"title\":\"제목\"}")) { XCTAssertTrue($0.localizedDescription.contains("scenes"), $0.localizedDescription) }
    }

    func testTableCellsMayBeNumbers() throws {
        let s = try scene("{\"kind\":\"table\",\"columns\":[\"모델\",\"BLEU\"],\"cells\":[[\"big\",28.4],[\"작은 모델\",\"26.36\"]],\"source\":\"표 2\",\(beats())}")
        XCTAssertEqual(s.cells?[0][1].description, "28.4")
        XCTAssertEqual(texts(s), [])
    }

    // MARK: Checking

    func testNumbersHaveToBeInThePaper() throws {
        let bars = { (v: Double) in "{\"kind\":\"bars\",\"source\":\"표 2\",\"bars\":[{\"label\":\"a\",\"value\":28.4},{\"label\":\"b\",\"value\":\(v)}],\(self.beats())}" }
        XCTAssertEqual(texts(try scene(bars(26.36))), [])
        XCTAssertTrue(texts(try scene(bars(27.9))).contains { $0.contains("27.9") })
        // A difference that was worked out is not in the paper either; small whole numbers may be words there.
        let said = { (n: String) in "{\"kind\":\"statement\",\"lines\":[\"가\"],\"beats\":[{\"sub\":\"차이는 \(n)입니다.\",\"tts\":\"차이는 얼마입니다.\"}]}" }
        XCTAssertTrue(texts(try scene(said("2.04"))).contains { $0.contains("2.04") })
        XCTAssertFalse(texts(try scene(said("6"))).contains { $0.contains("논문에 없다") })
        // The numbers of a vector are no thousands.
        XCTAssertEqual(texts(try scene(said("[gold:[3,1]]과 [28.4,0]"))), [])
        XCTAssertEqual(Storyboard.numbers(in: "[3,1], 2,048개와 1,234,567.5, (2019,2020)"), [3, 1, 2048, 1_234_567.5, 2019, 2020])
        // Numbers inside formulas are part of the formula.
        XCTAssertFalse(texts(try scene(said("$10000^{2i}$"))).contains { $0.contains("논문에 없다") })
    }

    func testWhatIsReadAloudIsHangulAndSaysTheSame() throws {
        func beat(_ sub: String, _ tts: String) throws -> [String] { texts(try scene("{\"kind\":\"statement\",\"lines\":[\"가\"],\"beats\":[{\"sub\":\"\(sub)\",\"tts\":\"\(tts)\"}]}")) }
        XCTAssertEqual(try beat("[blue:BLEU] 28.4를 얻었습니다.", "블루 이십팔점사를 얻었습니다."), [])
        XCTAssertTrue(try beat("BLEU를 얻었습니다.", "BLEU를 얻었습니다.").contains { $0.contains("한글로") })
        XCTAssertTrue(try beat("점수가 크게 올랐습니다.", "이제 다른 이야기를 해 보죠.").contains { $0.contains("다른 말") })
    }

    func testShowAndFocusNameWhatIsThere() throws {
        XCTAssertTrue(texts(try scene("{\"kind\":\"list\",\"items\":[\"가\",\"나\"],\(beats(",\"show\":[2]"))}")).contains { $0.contains("\"2\"") })
        XCTAssertEqual(texts(try scene("{\"kind\":\"grid\",\"values\":[[1,2],[3,4]],\"ways\":[{\"op\":\"softmax\"}],\(beats(",\"show\":[1],\"focus\":[\"r1c0\"]"))}")), [])
        XCTAssertTrue(texts(try scene("{\"kind\":\"figure\",\"figure\":\"fig9\",\(beats())}")).contains { $0.contains("fig9") })
        XCTAssertTrue(texts(try scene("{\"kind\":\"figure\",\"figure\":\"fig1\",\(beats(",\"zoom\":[0.2,0.2,1.4,0.6]"))}")).contains { $0.contains("zoom") })
        XCTAssertTrue(texts(try scene("{\"kind\":\"equation\",\"tex\":\"a+b\",\"parts\":[{\"id\":1}],\(beats())}")).contains { $0.contains("\\part{1}") })
    }

    // MARK: Time

    func testEveryLineStaysAsLongAsItIsSpoken() throws {
        let s = try scene("{\"kind\":\"statement\",\"lines\":[\"가\"],\"beats\":[{\"sub\":\"가\",\"tts\":\"가\"},{\"sub\":\"나\",\"tts\":\"나\"}]}")
        let t = FilmTiming(Storyboard(title: "", scenes: [s, s]), seconds: [2, 3, 1, 4])
        XCTAssertEqual(t.voices.count, 4)
        for (i, length) in [2.0, 3, 1, 4].enumerated() {
            let b = t.scenes[i / 2].beats[i % 2]
            XCTAssertGreaterThanOrEqual(b.voice, b.start)
            XCTAssertGreaterThan(b.end, b.voice + length)
        }
        // Nothing overlaps and nothing is left out.
        let all = t.scenes.flatMap(\.beats)
        for (a, b) in zip(all, all.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 1e-9) }
        XCTAssertEqual(t.scenes.last?.end, t.duration)
    }

    // MARK: The look at the whole

    private func board() throws -> Storyboard {
        Storyboard(title: "t", scenes: [
            try scene("{\"kind\":\"statement\",\"lines\":[\"가\"],\"beats\":[{\"sub\":\"첫 질문입니다.\",\"tts\":\"첫 질문입니다.\"}]}"),
            try scene("{\"kind\":\"title\",\"heading\":\"제목\",\"beats\":[{\"sub\":\"제목입니다.\",\"tts\":\"제목입니다.\"}]}"),
            try scene("{\"kind\":\"list\",\"items\":[\"가\",\"나\",\"다\"],\"beats\":[{\"sub\":\"하나를 봅니다.\",\"tts\":\"하나를 봅니다.\",\"show\":[0]},{\"sub\":\"둘을 봅니다.\",\"tts\":\"둘을 봅니다.\",\"show\":[1]},{\"sub\":\"셋을 봅니다.\",\"tts\":\"셋을 봅니다.\",\"show\":[2]}]}"),
        ])
    }
    private func applied(_ edits: String) throws -> (scenes: [Storyboard.Scene?], notes: [String]) {
        let e = try JSONDecoder().decode([FilmMaker.Edit].self, from: Data(edits.utf8))
        return FilmMaker.apply(e, to: try board(), known: [], figures: [])
    }

    func testAnEditIsTakenOverOnlyWhenTheSceneStaysSound() throws {
        var r = try applied("[{\"line\":\"3.2\",\"sub\":\"둘째를 봅니다.\",\"tts\":\"둘째를 봅니다.\"}]")
        XCTAssertEqual(r.scenes[2]?.beats[1].sub, "둘째를 봅니다.")
        XCTAssertEqual(r.scenes[2]?.beats[1].show, ["1"])
        // Latin letters to be read aloud, and a number the paper does not have.
        r = try applied("[{\"line\":\"3.2\",\"sub\":\"BLEU를 봅니다.\",\"tts\":\"BLEU를 봅니다.\"},{\"line\":\"3.3\",\"sub\":\"점수는 27.9입니다.\",\"tts\":\"점수는 얼마입니다.\"}]")
        XCTAssertEqual(r.scenes[2]?.beats.map(\.sub), ["하나를 봅니다.", "둘을 봅니다.", "셋을 봅니다."])
        XCTAssertEqual(r.notes.count, 2)
    }

    func testARemovedLineHandsOnWhatItShowed() throws {
        let r = try applied("[{\"line\":\"3.2\",\"remove\":true}]")
        XCTAssertEqual(r.scenes[2]?.beats.map(\.sub), ["하나를 봅니다.", "셋을 봅니다."])
        XCTAssertEqual(r.scenes[2]?.beats[1].show, ["2", "1"])
    }

    func testNotEverythingCanBeRemoved() throws {
        let r = try applied("[{\"scene\":1,\"remove\":true},{\"scene\":2,\"remove\":true},{\"line\":\"9.9\",\"remove\":true},{\"line\":\"3.1\",\"remove\":true},{\"line\":\"3.2\",\"remove\":true},{\"line\":\"3.3\",\"remove\":true}]")
        XCTAssertNotNil(r.scenes[0]); XCTAssertNotNil(r.scenes[1])
        XCTAssertEqual(r.scenes[2]?.beats.count, 3)
        XCTAssertNil(try applied("[{\"scene\":3,\"remove\":true}]").scenes[2])
    }

    func testScreensThatStandStillAreNamed() throws {
        let still = "{\"kind\":\"list\",\"items\":[\"가\",\"나\"],\"beats\":[{\"sub\":\"가\",\"tts\":\"가\",\"show\":[0,1]},{\"sub\":\"나\",\"tts\":\"나\"},{\"sub\":\"다\",\"tts\":\"다\"}]}"
        XCTAssertTrue(texts(try scene(still)).contains { $0.contains("그대로") })
        XCTAssertTrue(texts(try scene("{\"kind\":\"title\",\"beats\":[{\"sub\":\"가\",\"tts\":\"가\"},{\"sub\":\"나\",\"tts\":\"나\"}]}")).contains { $0.contains("줄 하나") })
    }

    // MARK: Voices

    func testTheVoicesOnOfferArePinnedAndToldApart() {
        XCTAssertEqual(Set(NarrationVoice.all.map(\.id)).count, NarrationVoice.all.count)
        XCTAssertEqual(NarrationVoice.named("nobody"), .standard)
        for v in NarrationVoice.all {
            XCTAssertEqual(v.revision.count, 40, v.id)
            XCTAssertTrue(v.revision.allSatisfy(\.isHexDigit), v.id)
            XCTAssertGreaterThan(v.download, 0, v.id)
        }
    }

    func testACountedMessageReadsInKorean() {
        let n = 2
        XCTAssertEqual(Phrase("Only \(n, "scene") could be used").text(in: .ko), "쓸 수 있는 장면이 2개뿐입니다")
    }

    // MARK: Listening

    func testWhatIsHeardIsComparedBySound() {
        XCTAssertEqual(Narrator.readOut("28.4점, 1만 2,048개").0, "이십팔점사점, 일만 이천사십팔개")
        XCTAssertGreaterThan(Narrator.likeness(said: "트랜스포머는 이십팔점사를 얻었습니다.", heard: "Transformer는 28.4를 얻었습니다."), 0.9)
        XCTAssertGreaterThan(Narrator.likeness(said: "큐는 엔 곱하기 디케이입니다.", heard: "Q는 N × DK입니다."), 0.9)
        // Words that were never written, and a line that breaks off.
        XCTAssertLessThan(Narrator.likeness(said: "핵심은 세 가지입니다.", heard: "핵심은 세 가지입니다. 바로 서코토토 심은 세 가지입니다."), Narrator.good)
        XCTAssertLessThan(Narrator.likeness(said: "점수를 비율로 바꾸고 내용을 섞습니다.", heard: "점수를"), Narrator.good)
    }

    // MARK: Calls

    func testPicturesGoAlongAndNothingIsKept() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("film-\(UUID().uuidString).png")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let c = AskAgent.claude.invocation(system: "s", prompt: "글", session: nil, model: nil, effort: nil, pictures: [file], after: "할 일", keeps: false)
        XCTAssertTrue(c.arguments.contains("--no-session-persistence"))
        XCTAssertEqual(c.arguments[c.arguments.firstIndex(of: "--tools")! + 1], "")
        let line = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(c.stdin.utf8)) as? [String: Any])
        let content = try XCTUnwrap((line["message"] as? [String: Any])?["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["text", "image", "text"])
        XCTAssertEqual(content.last?["text"] as? String, "할 일")
        let x = AskAgent.codex.invocation(system: "s", prompt: "글", session: nil, model: nil, effort: nil, pictures: [file], after: "할 일", keeps: false)
        XCTAssertTrue(x.arguments.contains("--ephemeral"))
        let i = try XCTUnwrap(x.arguments.firstIndex(of: "-i"))
        XCTAssertEqual(x.arguments[i + 1], file.path)
        XCTAssertEqual(x.arguments[i + 2], "-c")
        XCTAssertEqual(x.arguments.last, "-")
        XCTAssertTrue(x.stdin.hasSuffix("할 일"))
    }

    func testWordsInAPictureGoAlongWithIt() {
        let paper = Paper(id: "t", source: .web, arxivId: nil, title: Paragraph(id: "p0", sentences: [Sentence(id: "p0-s1", text: "T")]), authors: [], abstract: nil, sections: [],
                          inlineMath: [:], meta: PaperMeta(extractorVersion: "t", sourceURL: "https://example.com"))
        let file = URL(fileURLWithPath: "/tmp/a.png")
        let text = StoryboardPrompt.first(paper: paper, pictures: [.init(id: "web1", label: "Figure 1", caption: "Figure 1: Who needs how many.", words: "54% of people", file: file), .init(id: "web2", label: nil, caption: "", file: file)])
        XCTAssertTrue(text.hasSuffix("1. web1 (Figure 1): Figure 1: Who needs how many.\n   그림 속 글자: 54% of people\n2. web2: \n"), text)
    }

    func testEveryKindIsExplainedToTheAgent() {
        for kind in Storyboard.Kind.allCases { XCTAssertTrue(StoryboardPrompt.system.contains("- \(kind.rawValue): "), kind.rawValue) }
    }
}
