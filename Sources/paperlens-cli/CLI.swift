import Foundation
import PDFKit
import AppKit
import AVFoundation
import PaperLensCore

@main
struct CLI {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else { usage(); exit(2) }
        args.removeFirst()
        do {
            switch command {
            case "import": try await runImport(args)
            case "stats": try runStats(args)
            case "sentences": try runSentences(args)
            case "translate": try await runTranslate(args)
            case "health": await runHealth(args)
            case "models": await runModels()
            case "restore-math": try await runRestoreMath(args)
            case "extract-figures": try runExtractFigures(args)
            case "repair-headings": try runRepairHeadings(args)
            case "show": try runShow(args)
            case "render": try runRender(args)
            case "export-vault": try runExportVault(args)
            case "layout-import": try runLayoutImport(args)
            case "layout-debug": try runLayoutDebug(args)
            case "render-pdf": try runRenderPDF(args)
            case "pdf-png": try runPDFPNG(args)
            case "web-import": try await runWebImport(args)
            case "web-shot": try await runWebShot(args)
            case "web-pair": try await runWebPair(args)
            case "ask": try await runAsk(args)
            case "search": await runSearch(args)
            case "layout-figures": try runLayoutFigures(args)
            case "web-figures": try await runWebFigures(args)
            case "fetch-images": try await runFetchImages(args)
            case "film": try await runFilm(args)
            case "speak": try await runSpeak(args)
            default: usage(); exit(2)
            }
        } catch {
            fputs("오류: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func usage() {
        print("""
        paperlens-cli <command> [options]

          import <arxiv-id|url> [-o <dir>] [--no-images] [--pdf]          arXiv HTML -> translation.json
          stats <dir>                                                      문서 통계
          sentences <dir> [--limit N]                                      문장 분할 샘플
          translate <dir> [--provider claude-cli|codex-cli] [--model M]
                          [--limit N] [--concurrency N] [--timeout S] [--no-retry-failed] [--force]
          show <dir> [--limit N]                                           번역 결과 샘플 (원문/번역 대응)
          render <dir> [--mode translation|compare]                        <dir>/preview.html + reader/ 생성
          export-vault <dir> --vault <vault-root>                          11_Translations + 10_INBOX 노트 생성
          health [--provider claude-cli|codex-cli]                         CLI 설치·인증 상태
          models                                                           엔진별 선택 가능한 모델 목록
          extract-figures <dir>                                            PDF 캡션 위치로 그림·표 영역을 잘라 figures/에 저장
          repair-headings <dir>                                            본문 줄을 제목으로 오인한 섹션을 문단으로 되돌림
          restore-math <dir> [--provider ..] [--model M] [--limit N] [--concurrency N] [--all]
                                                                           PDF 폴백 문단의 깨진 수식을 LLM으로 LaTeX 복원
          layout-import <file.pdf> [-o <dir>]                              레이아웃 유지 모드: layout.json + translation.json
          layout-debug <dir> [--page N] [-o <png>]                         블록 추출 결과를 PNG로 (역할별 색)
          layout-figures <dir> -o <폴더>                                   레이아웃 PDF에서 그림 뷰어가 찾는 그림을 PDF로 잘라 저장
          web-figures <dir> -o <폴더>                                      웹 페이지에서 요약 영상에 쓰는 그림을 저장
          render-pdf <dir> [--debug]                                       번역 PDF(translated.pdf) + layout-index.json 생성
          pdf-png <file.pdf> --page N [-o <png>] [--scale S]               PDF 한 페이지를 PNG로
          ask <dir> "질문" ["이어서 질문"...] [--agent claude|codex|antigravity] [--sentence p9-s3] [--model M]
                                                                           앱의 질문 패널과 같은 경로로 물어보기
          search <library-root> "검색어"... [--limit N]                    앱의 논문 검색과 같은 결과 (임시 라이브러리로)
          film <dir> [--storyboard <json>] [--script-only] [--length brief|full|deep] [--voice <id>] [--agent claude|codex] [--model M] [--effort E] [--stills <폴더>] [-o <mp4>] [--library <폴더>]
                                                                           앱의 요약 영상과 같은 경로. --stills: 자막마다 화면 한 장. 대본은 <mp4 옆>.json
          speak <lines.json> -o <폴더> [--voice <id>] [--library <폴더>]     [["이름", "읽을 글"], ...]를 요약 영상의 목소리로 읽는다 (다시 읽기 포함)
          fetch-images <dir>... [--vault <vault>]                          가져올 때 빠진 그림만 다시 받기 (arXiv 논문). vault에 내보낸 사본에도 넣는다
        """)
    }

    @MainActor
    static func runWebFigures(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let path = opts.positional.first, let out = opts.values["out"] else { usage(); exit(2) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let doc = try PaperDocument.load(from: URL(fileURLWithPath: path, isDirectory: true)), target = URL(fileURLWithPath: out, isDirectory: true)
        guard let page = doc.paper.meta.sourceURL.flatMap(URL.init(string:)) else { throw WebPageError.noText }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let from = Date(), found = try await PagePictureFiles.take(from: page, paper: doc, into: target).paper.figures
        print(String(format: "%d figures in %.1f s", found.count, Date().timeIntervalSince(from)))
        for f in found { print("\(f.id) \(f.label ?? "-") \(f.images.joined(separator: " ")) | \((f.caption?.text ?? "").prefix(110))") }
    }

    static func runLayoutFigures(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first, let out = opts.values["out"] else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path, isDirectory: true), target = URL(fileURLWithPath: out, isDirectory: true)
        guard let pdf = PDFDocument(url: dir.appendingPathComponent("paper.pdf")) else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let from = Date(), found = LayoutFigures.find(in: try LayoutModel.load(from: dir), pdf: pdf)
        print(String(format: "%d figures in %.2f s", found.count, Date().timeIntervalSince(from)))
        for f in found {
            try LayoutFigures.cut(f, from: pdf, to: target.appendingPathComponent(f.path))
            print("\(f.path) \(f.label) p\(f.page + 1) \(Int(f.rect.minX)),\(Int(f.rect.minY)) \(Int(f.rect.width))x\(Int(f.rect.height))")
        }
    }

    static func runFetchImages(_ args: [String]) async throws {
        let opts = Opts(args)
        let vault = opts.values["vault"].map { VaultConfig(vaultRoot: URL(fileURLWithPath: $0, isDirectory: true)) }
        for path in opts.positional {
            let dir = URL(fileURLWithPath: path, isDirectory: true)
            let paper = try PaperDocument.load(from: dir).paper
            let started = Date()
            let before = paper.missingImages(in: dir).count
            guard before > 0 else { print("\(paper.id): 빠진 그림 없음"); continue }
            let r = try await ArxivHTMLImporter().fetchMissingImages(of: paper, in: dir)
            print("\(paper.id): 빠진 \(before)개 중 받음 \(r.fetched.count), 실패 \(r.failed.count), 바뀐 그림 \(r.changed.count), 남음 \(paper.missingImages(in: dir).count) (\(String(format: "%.1f", Date().timeIntervalSince(started)))초)")
            for f in r.failed.prefix(5) { print("   \(f.relativePath)  \(f.url)  \(f.reason)") }
            if !r.changed.isEmpty { print("   바뀜: \(r.changed.prefix(8).joined(separator: ", "))") }
            if let vault { try VaultExporter.addFigures(r.fetched, of: paper, paperDirectory: dir, config: vault) }
        }
    }

    /// The library search of the app, with the time each query took.
    static func runSearch(_ args: [String]) async {
        let opts = Opts(args)
        guard let root = opts.positional.first.map({ URL(fileURLWithPath: $0, isDirectory: true) }), opts.positional.count > 1 else { usage(); exit(2) }
        let folders = LibraryFolders.load(from: root)
        let papers = LibraryEntry.loadAll(from: root).map { e in
            let dir = root.appendingPathComponent("papers/\(e.directoryName)", isDirectory: true)
            return SearchPaper(id: e.id, title: e.title, folder: folders.folder(containing: e.id)?.name,
                               document: try? PaperDocument.load(from: dir), notes: PaperNotes.load(from: dir))
        }
        let search = PaperSearch(), limit = opts.values["limit"].flatMap(Int.init) ?? 6
        for text in opts.positional.dropFirst() {
            guard let query = SearchQuery(text) else { print("## \(text): 찾을 것이 없음"); continue }
            let start = Date()
            let (content, names) = await search.find(query, in: papers)
            print("## \(text): 내용 \(content.papers.count)편, 제목 \(names.papers.count)편 (\(Int(Date().timeIntervalSince(start) * 1000))ms)")
            func show(_ parts: [SearchPart]) -> String { parts.map { $0.marked ? "[\($0.text)]" : $0.text }.joined() }
            for m in content.papers.prefix(limit) {
                print("  내용 \(m.title.prefix(60)) | \(m.folder ?? "-") | \(m.hits.count)곳")
                if let h = m.hits.first { print("       \(h.id) \(h.sentenceIDs): \(show(content.parts(h.text, lead: 24)).prefix(150))") }
            }
            for m in names.papers.prefix(limit) { print("  제목 \(show(names.parts(m.title)))" + (m.reason.map { " | " + show(names.parts($0, lead: 24)).prefix(120) } ?? "")) }
        }
    }

    /// A summary video without the app: script, voice, pictures. `--storyboard` skips the agent; `--stills` writes one PNG
    /// for each caption (with guessed lengths, so without the voice).
    @MainActor
    static func runFilm(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let path = opts.positional.first, let agent = AskAgent(rawValue: opts.values["agent"] ?? "claude") else { usage(); exit(2) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let fm = FileManager.default, dir = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let doc = try PaperDocument.load(from: dir)
        let library = opts.values["library"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? fm.temporaryDirectory.appendingPathComponent("paperlens-film", isDirectory: true)
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let out = URL(fileURLWithPath: opts.values["out"] ?? dir.appendingPathComponent("summary.mp4").path)
        let renderer = FilmRenderer(reader: try ReaderBundle.install(into: library), root: URL(fileURLWithPath: "/", isDirectory: true))
        var figures = (document: doc.figuresOnly(in: dir), base: dir)
        if doc.paper.meta.layoutPath != nil, let pdf = PDFDocument(url: dir.appendingPathComponent("paper.pdf")) {
            let folder = library.appendingPathComponent("cut/\(UUID().uuidString)", isDirectory: true), found = LayoutFigures.find(in: try LayoutModel.load(from: dir), pdf: pdf)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for f in found { try LayoutFigures.cut(f, from: pdf, to: folder.appendingPathComponent(f.path)) }
            figures = (doc.pictures(of: found), folder)
        } else if doc.paper.source == .web, let page = doc.paper.meta.sourceURL.flatMap(URL.init(string:)) {
            let folder = library.appendingPathComponent("cut/\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            figures = (try await PagePictureFiles.take(from: page, paper: doc, into: folder), folder)
        }
        let subject = FilmRenderer.Subject(paper: doc.paper, figures: figures.document, base: figures.base)
        final class Clock: @unchecked Sendable { var at = Date(); var last = "" }
        let clock = Clock()
        setlinebuf(stdout)
        let say: @Sendable (FilmMaker.Step) -> Void = { step in
            let done: String
            switch step {
            case .voice(.speaking(let n, let of)): done = n == of ? "voice \(n)/\(of)" : ""
            case .drawing(let p): done = p == 0 ? "drawing" : p == 1 ? "drawn" : ""
            case .correcting(let what): done = "correcting\n" + what.map { "          - " + $0 }.joined(separator: "\n")
            default: done = "\(step)"
            }
            guard !done.isEmpty, done != clock.last else { return }
            print(String(format: "%6.1fs  %@", Date().timeIntervalSince(clock.at), done))
            clock.last = done
        }
        let work = library.appendingPathComponent("video-work/\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let board: Storyboard
        if let file = opts.values["storyboard"] {
            let read = try Storyboard.read(String(contentsOfFile: file, encoding: .utf8)), pictures = try await renderer.pictures(of: subject, into: work.appendingPathComponent("figures"), most: doc.paper.source == .web ? PagePictureFiles.most : 10)
            board = read.framed(by: pictures)
            let ids = Set(pictures.map(\.id)), problems = board.problems(known: Storyboard.numbers(of: doc.paper).union(Storyboard.numbers(of: subject.figures.paper)), figures: ids)
            for p in try await problems + (problems.contains(where: \.drops) ? [] : renderer.problems(of: board, subject)) { print("  고칠 곳: \(p.text)\(p.drops ? "  [장면 빠짐]" : "")") }
        } else {
            let maker = FilmMaker(library: library, reader: library.appendingPathComponent("reader"), root: URL(fileURLWithPath: "/"))
            let made = try await maker.script(doc.paper, subject, length: FilmLength(rawValue: opts.values["length"] ?? "full") ?? .full, agent: agent, options: AskOptions(model: opts.values["model"], effort: opts.values["effort"], timeout: 1800), renderer: renderer, work: work, onStep: say)
            board = made.0
            for line in maker.log { print("          · \(line)") }
            try JSONCoding.encoder.encode(board).write(to: out.deletingPathExtension().appendingPathExtension("json"))
            print(String(format: "%6.1fs  대본 %@: 장면 %d, 줄 %d (%@)", Date().timeIntervalSince(clock.at), made.model ?? "-", board.scenes.count, board.spoken.count, board.scenes.map(\.kind.rawValue).joined(separator: " ")))
        }
        if let folder = opts.values["stills"].map({ URL(fileURLWithPath: $0, isDirectory: true) }) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let timing = FilmTiming(board, seconds: board.spoken.map { Double($0.count) / 6.4 })
            for (i, image) in try await renderer.stills(of: board, subject, timing: timing).enumerated() {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(String(format: "%03d.png", i + 1)))
            }
            print("화면 \(timing.voices.count)장: \(folder.path)")
        }
        if opts.flags.contains("script-only") || opts.values["stills"] != nil && opts.values["out"] == nil { return }
        // --voices: the recordings of an earlier run (--keep-voice), to look at the pictures again without speaking.
        if let folder = opts.values["voices"].map({ URL(fileURLWithPath: $0, isDirectory: true) }) {
            let files = board.spoken.indices.map { folder.appendingPathComponent("line\($0 + 1).0.wav") }
            let timing = FilmTiming(board, seconds: try files.map { let f = try AVAudioFile(forReading: $0); return Double(f.length) / f.fileFormat.sampleRate })
            say(.drawing(0))
            try await renderer.film(board, subject, timing: timing, voices: files, to: out) { say(.drawing($0)) }
            print(String(format: "%6.1fs  %@ (%.1f초)", Date().timeIntervalSince(clock.at), out.path, timing.duration))
            return
        }
        let voice = NarrationVoice.named(opts.values["voice"] ?? "")
        let timing = try await FilmMaker.film(board, subject, renderer: renderer, narrator: Narrator(directory: library.appendingPathComponent("voice"), voice: voice), work: work, to: out, onStep: say)
        let record = SummaryFilm(madeAt: Date(), seconds: timing.duration, agent: agent.rawValue, model: opts.values["model"], voice: voice.title, storyboard: board, starts: timing.voices)
        try JSONCoding.encoder.encode(record).write(to: out.deletingPathExtension().appendingPathExtension("record.json"))
        if opts.flags.contains("keep-voice") {
            // A folder of its own: one that is called like the video may be somebody's paper.
            let kept = out.deletingPathExtension().appendingPathExtension("voice")
            try? fm.removeItem(at: kept)
            try fm.copyItem(at: work.appendingPathComponent("voice"), to: kept)
        }
        print(String(format: "%6.1fs  %@ (%.1f초)", Date().timeIntervalSince(clock.at), out.path, timing.duration))
    }

    /// The lines read by the voice of summary videos, one file each (`<folder>/<id>.<name>.wav`).
    static func runSpeak(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let path = opts.positional.first, let out = opts.values["out"] else { usage(); exit(2) }
        let lines = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let fm = FileManager.default, voice = NarrationVoice.named(opts.values["voice"] ?? "")
        let library = opts.values["library"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? fm.temporaryDirectory.appendingPathComponent("paperlens-film", isDirectory: true)
        let folder = URL(fileURLWithPath: out, isDirectory: true), work = folder.appendingPathComponent("takes-\(voice.id)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let started = Date()
        let read = try await Narrator(directory: library.appendingPathComponent("voice"), voice: voice).read(lines.map { $0[1] }, into: work) { _ in }
        for (line, take) in zip(lines, read) {
            let to = folder.appendingPathComponent("\(voice.id).\(line[0]).wav")
            try? fm.removeItem(at: to)
            try fm.copyItem(at: take.file, to: to)
        }
        print(String(format: "%@: %d lines, %.1f s of audio in %.1f s", voice.id, read.count, read.map(\.seconds).reduce(0, +), Date().timeIntervalSince(started)))
    }

    // MARK: Options

    struct Opts {
        var positional: [String] = []
        var flags: Set<String> = []
        var values: [String: String] = [:]
        static let valued: Set<String> = ["limit", "provider", "model", "concurrency", "out", "timeout", "effort", "lang", "mode", "vault", "page", "scale", "y", "batch", "width", "height", "agent", "sentence", "storyboard", "stills", "library", "length", "voices", "voice"]

        init(_ args: [String]) {
            var i = 0
            while i < args.count {
                let a = args[i]
                if a.hasPrefix("--") {
                    let key = String(a.dropFirst(2))
                    if Self.valued.contains(key), i + 1 < args.count {
                        values[key] = args[i + 1]; i += 2; continue
                    }
                    flags.insert(key)
                } else if a == "-o", i + 1 < args.count {
                    values["out"] = args[i + 1]; i += 1
                } else {
                    positional.append(a)
                }
                i += 1
            }
        }
    }

    static func makeProvider(_ opts: Opts) -> any TranslationProvider {
        let name = opts.values["provider"] ?? "claude-cli"
        let timeout = TimeInterval(opts.values["timeout"] ?? "") ?? 300
        switch name {
        case "codex-cli", "codex":
            return CodexCLIProvider(model: opts.values["model"], timeout: timeout, reasoningEffort: opts.values["effort"] ?? "low")
        default:
            return ClaudeCLIProvider(model: opts.values["model"] ?? "sonnet", timeout: timeout, effort: opts.values["effort"] ?? ClaudeCLIProvider.noEffort)
        }
    }

    // MARK: Commands

    static func runImport(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let input = opts.positional.first else { usage(); exit(2) }
        if input.lowercased().hasSuffix(".pdf"), FileManager.default.fileExists(atPath: input) {
            try await runImportPDF(URL(fileURLWithPath: input), opts: opts)
            return
        }
        guard let id = ArxivID(parsing: input) else { throw ImportError.invalidArxivID(input) }
        let dir = URL(fileURLWithPath: opts.values["out"] ?? "out/\(id.slug)")
        var options = ArxivHTMLImporter.Options()
        options.downloadImages = !opts.flags.contains("no-images")
        options.downloadPDF = opts.flags.contains("pdf")
        let started = Date()
        let doc = try await ArxivHTMLImporter().importPaper(id: id, into: dir, options: options) { print($0) }
        print("완료 (\(String(format: "%.1f", Date().timeIntervalSince(started)))s)")
        print("제목: \(doc.paper.title.text)")
        print("저자: \(doc.paper.authors.joined(separator: ", "))")
        print(doc.paper.stats)
    }

    static func runImportPDF(_ url: URL, opts: Opts) async throws {
        if let id = PDFImporter.detectArxivID(at: url), !opts.flags.contains("force-pdf") {
            print("PDF에서 arXiv id 인식: \(id) -> HTML 경로로 가져오기")
            let dir = URL(fileURLWithPath: opts.values["out"] ?? "out/\(id.slug)")
            var options = ArxivHTMLImporter.Options()
            options.downloadImages = !opts.flags.contains("no-images")
            var doc = try await ArxivHTMLImporter().importPaper(id: id, into: dir, options: options) { print($0) }
            let target = dir.appendingPathComponent("paper.pdf")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: url, to: target)
            doc.paper.meta.pdfPath = "paper.pdf"
            try doc.save(to: dir)
            print(doc.paper.stats)
            return
        }
        let dir = URL(fileURLWithPath: opts.values["out"] ?? "out/\(url.deletingPathExtension().lastPathComponent)")
        let doc = try PDFImporter.importPaper(pdfURL: url, into: dir)
        print("PDF 폴백 모드 (source: pdf)")
        print("제목: \(doc.paper.title.text)")
        print(doc.paper.stats)
    }

    static func runStats(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let doc = try PaperDocument.load(from: URL(fileURLWithPath: path))
        print("제목: \(doc.paper.title.text)")
        print("source: \(doc.paper.source.rawValue)  arXiv: \(doc.paper.arxivId ?? "-")  published: \(doc.paper.meta.published ?? "-")")
        print(doc.paper.stats)
        let p = doc.progress
        print("번역: \(p.done)/\(p.total) done, \(p.failed) failed")
        for s in doc.paper.sections {
            let indent = String(repeating: "  ", count: max(0, s.level - 1))
            let counts = s.blocks.reduce(into: [String: Int]()) { acc, b in
                let k: String
                switch b { case .paragraph: k = "p"; case .equation: k = "eq"; case .figure: k = "fig"; case .table: k = "tab"; case .list: k = "list"; case .code: k = "code" }
                acc[k, default: 0] += 1
            }
            let summary = counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            print("\(indent)[\(s.number ?? "-")] \(s.heading?.text ?? "(제목 없음)")  \(summary)")
        }
    }

    static func runSentences(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let limit = Int(opts.values["limit"] ?? "") ?? 30
        let doc = try PaperDocument.load(from: URL(fileURLWithPath: path))
        var n = 0
        for p in doc.paper.translatableParagraphs() {
            print("== \(p.id) (\(p.sentences.count) sentences)")
            for s in p.sentences {
                print("  \(s.id): \(s.text)")
                n += 1
                if n >= limit { return }
            }
        }
    }

    static func runTranslate(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path)
        let doc = try PaperDocument.load(from: dir)
        let provider = makeProvider(opts)
        var options = TranslationOptions()
        if let l = Int(opts.values["limit"] ?? "") { options.limit = l }
        if let c = Int(opts.values["concurrency"] ?? "") { options.concurrency = c }
        options.retryFailed = !opts.flags.contains("no-retry-failed")
        options.force = opts.flags.contains("force")
        if doc.paper.source == .web { options.maxParagraphsPerBatch = TranslationOptions.webParagraphsPerBatch }
        if let b = Int(opts.values["batch"] ?? "") { options.maxParagraphsPerBatch = b }
        if let tag = opts.values["lang"] {
            guard let language = TargetLanguage(rawValue: tag) else { print("모르는 언어: \(tag) (\(TargetLanguage.allCases.map(\.rawValue).joined(separator: ", ")))"); exit(2) }
            options.language = language
        }

        print("provider: \(provider.id) model: \(provider.model ?? "(default)") concurrency: \(options.concurrency)")
        let queue = CallQueue(limit: 64)
        let waiting = Task {
            for await pause in queue.pauses { print(pause.map { "기다림: \($0.until.formatted(date: .abbreviated, time: .standard))까지 (\($0.detail))" } ?? "다시 시작") }
        }
        defer { waiting.cancel() }
        let runner = TranslationRunner(document: doc, directory: dir, provider: provider, queue: queue)
        let started = Date()
        _ = try await runner.run(options: options) { event in
            switch event {
            case .started(let total, let batches): print("대기 문단 \(total)개, 배치 \(batches)개")
            case .batchStarted(let ids): print("배치 시작: \(ids.first ?? "")..\(ids.last ?? "") (\(ids.count))")
            case .batchFinished(let ids, let s): print("배치 완료: \(ids.count)개, \(String(format: "%.1f", s))s")
            case .batchFailed(let ids, let error): print("배치 실패 (\(ids.count)개): \(error)")
            case .paragraphUpdated(let t):
                if t.status == .failed { print("  \(t.paragraphId): 실패 \(t.errorDetail ?? t.error ?? "")") }
                else if t.alignment == .paragraph { print("  \(t.paragraphId): 문단 단위 degrade") }
            case .log(let s): print("  \(s)")
            case .languageChanged(let l): print("언어 바뀜: \(l.rawValue)")
            case .finished(let p): print("끝: \(p.done)/\(p.total) done, \(p.failed) failed")
            }
        }
        print("소요: \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
    }

    static func runShow(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let limit = Int(opts.values["limit"] ?? "") ?? 8
        let doc = try PaperDocument.load(from: URL(fileURLWithPath: path))
        var n = 0
        for p in doc.paper.translatableParagraphs() {
            guard let t = doc.translation.paragraphs[p.id] else { continue }
            print("== \(p.id) [\(t.status.rawValue)/\(t.alignment.rawValue)] \(t.provider) \(t.model ?? "") \(t.error ?? "")")
            let byID = Dictionary(uniqueKeysWithValues: p.sentences.map { ($0.id, $0.text) })
            for s in t.sentences {
                let src = s.src.compactMap { byID[$0] }.joined(separator: " ")
                print("  EN: \(src)")
                print("  KO: \(s.ko)")
            }
            n += 1
            if n >= limit { return }
        }
    }

    static func runRender(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path)
        let doc = try PaperDocument.load(from: dir)
        try ReaderBundle.install(into: dir)
        let url = try ReaderBundle.writePreview(document: doc, paperDirectory: dir, readerHref: ReaderBundle.directoryName,
                                                mode: opts.values["mode"] ?? "translation")
        print("생성: \(url.path)")
    }

    static func runExportVault(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first, let vault = opts.values["vault"] else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path)
        let doc = try PaperDocument.load(from: dir)
        let result = try VaultExporter.export(document: doc, paperDirectory: dir, config: VaultConfig(vaultRoot: URL(fileURLWithPath: vault)))
        print("노트: \(result.noteURL.path) (\(result.createdNote ? "생성" : "frontmatter 갱신"))")
        print("번역: \(result.markdownURL.path)")
        print("폴더: \(result.translationDirectory.path)")
    }

    static func runRepairHeadings(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path)
        var doc = try PaperDocument.load(from: dir)
        let before = doc.paper.sections.compactMap { s -> String? in
            guard let h = s.heading, !PDFImporter.isPlausibleHeadingText(h.text, number: s.number) else { return nil }
            return "[\(s.number ?? "-")] \(h.text)"
        }
        let n = PDFImporter.repairFalseHeadings(in: &doc.paper)
        try doc.save(to: dir)
        print("되돌린 제목 \(n)개")
        for b in before { print("  " + b.prefix(100)) }
    }

    static func runExtractFigures(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path)
        var doc = try PaperDocument.load(from: dir)
        guard let pdfPath = doc.paper.meta.pdfPath else { throw ImportError.unsupportedInput("이 문서에는 PDF가 없습니다") }
        let pdfURL = dir.appendingPathComponent(pdfPath)
        print("캡션 후보: \(PDFFigureExtractor.candidates(in: doc.paper).count)")
        let result = try PDFFigureExtractor.extract(document: &doc, pdfURL: pdfURL, directory: dir) { print("  " + $0) }
        try doc.save(to: dir)
        print("문단 분리 \(result.split)개, 추출 \(result.extracted.count)개, 건너뜀 \(result.skipped.count)개, 잡문단 제거 \(result.dropped)개")
        for (id, why) in result.skipped { print("  건너뜀 \(id): \(why)") }
    }

    static func runRestoreMath(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path)
        let doc = try PaperDocument.load(from: dir)
        let provider = makeProvider(opts)
        var options = RestorationOptions()
        if let l = Int(opts.values["limit"] ?? "") { options.limit = l }
        if let c = Int(opts.values["concurrency"] ?? "") { options.concurrency = c }
        options.includeRestored = opts.flags.contains("all")
        print("provider: \(provider.id) model: \(provider.model ?? "(default)") 후보 문단: \(MathRestorer.candidates(in: doc, includeRestored: options.includeRestored).count)")
        let runner = MathRestorationRunner(document: doc, directory: dir, providerFactory: { provider })
        let started = Date()
        _ = try await runner.run(options: options) { event in
            switch event {
            case .started(let total, let batches): print("복원 대상 \(total)개, 배치 \(batches)개")
            case .batchStarted(let ids): print("배치 시작: \(ids.first ?? "")..\(ids.last ?? "") (\(ids.count))")
            case .batchFinished(let applied, let rejected, let s):
                print("배치 완료: 적용 \(applied.count), 거부 \(rejected.count), \(String(format: "%.1f", s))s")
                for (id, why) in rejected { print("  거부 \(id): \(why)") }
            case .batchFailed(let ids, let error): print("배치 실패 (\(ids.count)개): \(error)")
            case .finished(let applied, let total): print("끝: \(applied)/\(total) 복원")
            }
        }
        print("소요: \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
    }

    static func runModels() async {
        for a in CLIAccount.allCases {
            do {
                let list = try await ModelCatalog.read(a)
                print("\(a.toolName) \(list.toolVersion ?? "?")  기본: \(list.defaultModel ?? "-")\(list.defaultEffort.map { " (\($0))" } ?? "")")
                for m in list.models {
                    print("  \(m.id)  [\(m.current.map { "지금 \($0)" } ?? m.displayName)]" + (m.efforts.isEmpty ? "" : "  efforts=\(m.efforts.joined(separator: "/"))"))
                }
            } catch { print("\(a.toolName): \(error.localizedDescription)") }
        }
    }

    static func runHealth(_ args: [String]) async {
        let opts = Opts(args)
        let providers: [any TranslationProvider]
        if let name = opts.values["provider"] {
            providers = [makeProvider(Opts(["--provider", name]))]
        } else {
            providers = [ClaudeCLIProvider(), CodexCLIProvider()]
        }
        for p in providers {
            let h = await p.healthCheck()
            print("\(p.id): installed=\(h.installed) path=\(h.executablePath ?? "-") version=\(h.version ?? "-") auth=\(h.authenticated.map { "\($0)" } ?? "unknown")")
            if let m = h.message, !m.isEmpty { print("  \(m)") }
        }
        guard opts.values["provider"] == nil else { return }
        for a in CLIAccount.allCases {
            let s = await a.status()
            print("\(a.displayName) (\(a.command)): installed=\(s.installed) signedIn=\(s.signedIn.map { "\($0)" } ?? "unknown")" + (s.expiresAt.map { " until \($0.formatted(.iso8601))" } ?? ""))
        }
    }

    // MARK: Layout-preserving mode

    static func runLayoutImport(_ args: [String]) throws {
        let opts = Opts(args)
        guard let input = opts.positional.first else { usage(); exit(2) }
        let url = URL(fileURLWithPath: input)
        let dir = URL(fileURLWithPath: opts.values["out"] ?? "out/\(url.deletingPathExtension().lastPathComponent)-layout")
        let started = Date()
        let (doc, layout) = try LayoutExtractor.importPaper(pdfURL: url, into: dir)
        print("레이아웃 모드 가져오기 (\(String(format: "%.1f", Date().timeIntervalSince(started)))s): \(dir.path)")
        print("제목: \(doc.paper.title.text)")
        var roles: [String: Int] = [:]
        for b in layout.blocks { roles[b.role.rawValue + (b.translate ? "" : "(skip)"), default: 0] += 1 }
        print("페이지 \(layout.pages.count), 블록 \(layout.blocks.count): " + roles.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        print("단위(문단) \(layout.units.count), 여러 블록에 걸친 단위 \(layout.units.filter { $0.blockIDs.count > 1 }.count)")
        print(doc.paper.stats)
    }

    static func runLayoutDebug(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path)
        let layout = try LayoutModel.load(from: dir)
        let page = Int(opts.values["page"] ?? "") ?? 0
        guard let pdf = PDFDocument(url: dir.appendingPathComponent("paper.pdf")) else { throw ImportError.unsupportedInput("paper.pdf 없음") }
        let unitOf = Dictionary(uniqueKeysWithValues: layout.units.flatMap { u in u.blockIDs.map { ($0, u.paragraphID) } })
        for b in layout.blocks where b.page == page {
            let r = b.rect
            print("\(unitOf[b.id] ?? "-")/\(b.id) \(b.role.rawValue)\(b.translate ? "" : "(skip)") size=\(b.fontSize) pitch=\(String(format: "%.1f", b.linePitch)) lines=\(b.lines.count) [\(Int(r.minX))..\(Int(r.maxX)) x \(Int(r.minY))..\(Int(r.maxY))]\(b.centered ? " centered" : "")\(b.bold ? " bold" : "")")
            print("    " + b.text.prefix(110))
        }
        if let out = opts.values["out"], let data = LayoutExtractor.debugImage(document: pdf, layout: layout, page: page) {
            try data.write(to: URL(fileURLWithPath: out))
            print("PNG: \(out)")
        }
    }

    static func runRenderPDF(_ args: [String]) throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        let dir = URL(fileURLWithPath: path)
        let doc = try PaperDocument.load(from: dir)
        let layout = try LayoutModel.load(from: dir)
        guard let pdfPath = doc.paper.meta.pdfPath else { throw ImportError.unsupportedInput("이 문서에는 PDF가 없습니다") }
        var options = TranslatedPDFRenderer.Options()
        options.debug = opts.flags.contains("debug")
        let started = Date()
        let result = try TranslatedPDFRenderer.render(document: doc, layout: layout, pdfURL: dir.appendingPathComponent(pdfPath), directory: dir, options: options)
        print("번역 PDF: \(dir.appendingPathComponent(TranslatedPDFRenderer.pdfFileName).path) (\(String(format: "%.1f", Date().timeIntervalSince(started)))s)")
        print("페이지 \(result.pages), 채운 단위 \(result.rendered.count), 넘침 \(result.overflow.count), 미번역 \(result.untranslated.count)")
        if !result.overflow.isEmpty { print("  넘침: " + result.overflow.prefix(20).joined(separator: " ")) }
        let index = try LayoutRenderIndex.load(from: dir)
        let approx = index.sources.filter(\.approximate).count
        print("색인: 원문 문장 \(index.sources.count) (근사 \(approx)), 번역 문장 \(index.targets.count)")
    }

    // MARK: Web pages

    @MainActor
    static func runWebImport(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let input = opts.positional.first, let url = URL(string: input), url.scheme?.hasPrefix("http") == true else { usage(); exit(2) }
        _ = NSApplication.shared
        let dir = URL(fileURLWithPath: opts.values["out"] ?? "out/\(WebPageImporter.paperID(for: url))")
        let started = Date()
        let (doc, index) = try await WebPageImporter.importPage(url: url, into: dir)
        let chars = index.units.reduce(0) { $0 + $1.key.count }
        var tags: [String: Int] = [:]
        for u in index.units { tags[u.tag, default: 0] += 1 }
        print("완료 (\(String(format: "%.1f", Date().timeIntervalSince(started)))s) -> \(dir.path)")
        print("제목: \(doc.paper.title.text)")
        print("번역 단위: \(index.units.count)개 (숨김 \(index.units.filter { $0.hidden == true }.count)개), \(chars)자")
        print("태그: " + tags.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        if opts.flags.contains("list") {
            for u in index.units { print("\(u.id) [\(u.tag)\(u.hidden == true ? ",hidden" : "")] \(u.key.prefix(110))") }
        }
    }

    /// Same path as the app's question panel: first question with the paper, then follow-ups in that session.
    static func runAsk(_ args: [String]) async throws {
        let opts = Opts(args)
        guard opts.positional.count >= 2, let agent = AskAgent(rawValue: opts.values["agent"] ?? "claude") else { usage(); exit(2) }
        let doc = try PaperDocument.load(from: URL(fileURLWithPath: opts.positional[0]))
        var anchor: NoteAnchor?
        if let sid = opts.values["sentence"], let pid = sid.split(separator: "-").first.map(String.init) {
            let quote = doc.translation.paragraphs[pid]?.sentences.filter { $0.src.contains(sid) }.map(\.ko).joined(separator: " ") ?? ""
            anchor = NoteAnchor(paper: doc.paper, paragraphID: pid, sentenceIDs: [sid], quote: PaperText.plain(quote, inlineMath: doc.paper.inlineMath))
        }
        var conversation = Conversation(anchor: anchor)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("paperlens-ask", isDirectory: true)
        for question in opts.positional.dropFirst() {
            let started = Date()
            final class First: @unchecked Sendable { var at: Date?; var updates = 0 }
            let first = First()
            let answer = try await AskRunner.ask(agent, conversation: conversation, question: question, document: doc,
                                                 options: AskOptions(model: opts.values["model"], effort: opts.values["effort"]), workDirectory: work) { _ in
                if first.at == nil { first.at = Date() }
                first.updates += 1
            }
            conversation.messages += [ChatMessage(role: .user, text: question, agent: agent.rawValue),
                                      ChatMessage(role: .assistant, text: answer.text, agent: agent.rawValue)]
            conversation.sessionAgent = agent.rawValue
            conversation.sessionID = answer.sessionID
            print("질문: \(question)\n답 (\(answer.model ?? agent.displayName), 첫 글자 \(String(format: "%.1f", (first.at ?? Date()).timeIntervalSince(started)))초, 전체 \(String(format: "%.1f", Date().timeIntervalSince(started)))초, 갱신 \(first.updates)번): \(answer.text)\n")
        }
    }

    /// Side-by-side check without the app: one page with the translation, one with the source sentences.
    /// Reports whether the source pane still reads exactly like the page, and whether scrolling and
    /// sentence highlighting carry over from one pane to the other.
    @MainActor
    static func runWebPair(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        _ = NSApplication.shared
        let dir = URL(fileURLWithPath: path)
        let doc = try PaperDocument.load(from: dir)
        let index = try WebPageIndex.load(from: dir)
        guard let url = URL(string: index.url) else { throw WebPageError.loadFailed(index.url) }
        let size = CGSize(width: Double(opts.values["width"] ?? "") ?? 900, height: Double(opts.values["height"] ?? "") ?? 900)
        let left = WebPageSession(size: size), right = WebPageSession(size: size)
        try await left.load(url)
        try await right.load(url)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let text = "(function(){var r=document.querySelector('article')||document.body;return r.textContent.replace(/\\s+/g,'')})()"
        let before = try await right.evaluate(text) as? String ?? ""
        let nl = try await left.evaluate(WebPageScript.setTranslations(index.translationsJSON(document: doc)))
        let nr = try await right.evaluate(WebPageScript.setTranslations(index.sourcesJSON(document: doc)))
        let after = try await right.evaluate(text) as? String ?? ""
        print("적용: 번역 쪽 \(nl ?? "?")개, 원문 쪽 \(nr ?? "?")개")
        if before == after { print("원문 쪽 글자: 문장 단위로 나눈 뒤에도 원본과 일치 (\(after.count)자)") }
        else {
            let a = Array(before), b = Array(after)
            let k = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(a.count, b.count)
            print("원문 쪽 글자: 다름 (\(a.count) vs \(b.count)), 첫 차이 \(k): …\(String(a[max(0, k - 40)..<min(a.count, k + 40)]))… / …\(String(b[max(0, k - 40)..<min(b.count, k + 40)]))…")
        }
        for s in [left, right] { try await s.evaluate(WebPageScript.setLinked(true)) }
        let ys = (opts.values["y"] ?? "1500,6000,20000").split(separator: ",").compactMap { Double($0) }
        var matched = 0
        for y in ys {
            try await left.evaluate("window.scrollTo({top: \(Int(y)), behavior: 'instant'}); true")
            try await Task.sleep(nanoseconds: 600_000_000)
            guard let a = try await left.evaluate("JSON.stringify(window.__paperlens.anchor())") as? String, a != "null" else { print("y=\(Int(y)): 기준 문단 없음"); continue }
            try await right.evaluate(WebPageScript.receive("{\"type\":\"scroll\",\"a\":\(a),\"p\":0}"))
            try await Task.sleep(nanoseconds: 400_000_000)
            let b = try await right.evaluate("JSON.stringify(window.__paperlens.anchor())") as? String ?? "null"
            func field(_ json: String, _ key: String) -> String {
                ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]).flatMap { $0[key] }.map { "\($0)" } ?? "?"
            }
            let same = field(a, "id") == field(b, "id") && field(a, "n") == field(b, "n")
            if same { matched += 1 }
            print("y=\(Int(y)): 번역 쪽 \(field(a, "id")) → 원문 쪽 \(field(b, "id")) \(same ? "같은 문단" : "다른 문단") (원문 쪽 scrollY \(try await right.evaluate("Math.round(window.scrollY)") ?? "?"))")
        }
        print("스크롤 연동: \(matched)/\(ys.count)")
        // Hover: a translated sentence in the left pane -> which source text lights up on the right.
        let ref = "(function(){var s=[...document.querySelectorAll('article p[data-pl-id] .pl-s')].filter(x=>x.textContent.length>40)[3];if(!s)return null;var h=s.closest('[data-pl-id]');return JSON.stringify({ko:s.textContent.slice(0,70),msg:{type:'hover',id:h.dataset.plId,n:0,sids:JSON.parse(window.__paperlens.sidsOf(s))}})})()"
        if let r = try await left.evaluate(ref) as? String, let obj = (try? JSONSerialization.jsonObject(with: Data(r.utf8))) as? [String: Any],
           let msg = obj["msg"], let msgData = try? JSONSerialization.data(withJSONObject: msg) {
            try await right.evaluate(WebPageScript.receive(String(decoding: msgData, as: UTF8.self)))
            let lit = try await right.evaluate("[...document.querySelectorAll('.pl-hl2')].map(x=>x.textContent).join(' ').slice(0,110)") as? String ?? ""
            print("hover: 번역 \"\(obj["ko"] ?? "")\" → 원문 강조 \"\(lit)\"")
        }
        if let out = opts.values["out"] {
            try await left.evaluate("window.scrollTo({top: \(Int(ys.first ?? 0)), behavior: 'instant'}); true")
            if let a = try await left.evaluate("JSON.stringify(window.__paperlens.anchor())") as? String {
                try await right.evaluate(WebPageScript.receive("{\"type\":\"scroll\",\"a\":\(a),\"p\":0}"))
            }
            try await left.snapshot(scrollY: ys.first ?? 0).write(to: URL(fileURLWithPath: out.replacingOccurrences(of: ".png", with: "-left.png")))
            let ry = (try await right.evaluate("window.scrollY") as? Double) ?? 0
            try await right.snapshot(scrollY: ry).write(to: URL(fileURLWithPath: out.replacingOccurrences(of: ".png", with: "-right.png")))
            print("저장: \(out) (-left / -right)")
        }
    }

    /// Loads the page, applies the stored translation and writes a PNG of the viewport at --y.
    @MainActor
    static func runWebShot(_ args: [String]) async throws {
        let opts = Opts(args)
        guard let path = opts.positional.first else { usage(); exit(2) }
        _ = NSApplication.shared
        let dir = URL(fileURLWithPath: path)
        let doc = try PaperDocument.load(from: dir)
        let index = try WebPageIndex.load(from: dir)
        guard let url = URL(string: index.url) else { throw WebPageError.loadFailed(index.url) }
        let size = CGSize(width: Double(opts.values["width"] ?? "") ?? 1280, height: Double(opts.values["height"] ?? "") ?? 900)
        let session = WebPageSession(size: size)
        try await session.load(url)
        if opts.flags.contains("check") { try await Task.sleep(nanoseconds: 4_000_000_000) }
        if opts.flags.contains("check") { try await session.evaluate("window.__plBefore=(document.querySelector('article')||document.body).cloneNode(true);true") }
        if !opts.flags.contains("original") {
            let applied = try await session.evaluate(WebPageScript.setTranslations(index.translationsJSON(document: doc)))
            print("적용: \(applied ?? "?")개 단위")
        }
        if let stats = try await session.evaluate("window.__paperlens.stats()") { print(stats) }
        if opts.flags.contains("check") {
            // Round trip: original mode must give back exactly the page as it was before translating.
            try await session.evaluate(WebPageScript.setMode("original"))
            let diff = "(function(){var out=[];function sn(n){return n?((n.outerHTML||n.data||'').replace(/\\s+/g,' ').slice(0,200)):'(none)'}function w(a,b,path){if(out.length>=8)return;if(a.nodeType!==b.nodeType||a.nodeName!==b.nodeName||(a.nodeType===3&&a.data!==b.data)){out.push(path+' | '+sn(a)+'  =>  '+sn(b));return}if(a.childNodes.length!==b.childNodes.length){var i=0;while(i<a.childNodes.length&&i<b.childNodes.length&&a.childNodes[i].nodeName===b.childNodes[i].nodeName&&(a.childNodes[i].textContent===b.childNodes[i].textContent))i++;out.push(path+'/'+a.nodeName+' children '+a.childNodes.length+' vs '+b.childNodes.length+' at '+i+' | '+sn(a.childNodes[i-1])+' || '+sn(a.childNodes[i])+'  =>  '+sn(b.childNodes[i-1])+' || '+sn(b.childNodes[i]));return}for(var i=0;i<a.childNodes.length;i++)w(a.childNodes[i],b.childNodes[i],path+'/'+a.nodeName)}w(window.__plBefore,document.querySelector('article')||document.body,'');return out.join('\\n---\\n')})()"
            let d = (try await session.evaluate(diff) as? String) ?? ""
            print(d.isEmpty ? "원문 복원: 번역 전 DOM과 일치" : "원문 복원: 번역 전 DOM과 다른 곳 (페이지가 스스로 바꾼 부분 포함)\n" + d)
            try await session.evaluate(WebPageScript.setMode("translation"))
            if let stats = try await session.evaluate("window.__paperlens.stats()") { print("다시 적용: \(stats)") }
        }
        if opts.flags.contains("check"), !opts.flags.contains("original") {
            // Hover: the sentence under the pointer is highlighted and its source text shows in the tip.
            try await session.evaluate("(function(){var s=[...document.querySelectorAll('article p .pl-s')].find(x=>x.textContent.length>30);if(!s)return;s.scrollIntoView({block:'center'});window.__plHover=s})();true")
            try await Task.sleep(nanoseconds: 2_500_000_000)
            try await session.evaluate("(function(){var s=window.__plHover;if(!s)return;var r=s.getBoundingClientRect();s.dispatchEvent(new MouseEvent('mouseover',{bubbles:true,clientX:r.left+20,clientY:r.top+5}));window.__plHover=s})();true")
            try await Task.sleep(nanoseconds: 900_000_000)
            if let hover = try await session.evaluate("(function(){var t=document.getElementById('paperlens-tip');return JSON.stringify({ko:window.__plHover&&window.__plHover.textContent.slice(0,60),highlighted:document.querySelectorAll('.pl-hl').length,tip:t&&t.classList.contains('on')?t.textContent.slice(0,90):null})})()") {
                print("hover: \(hover)")
            }
            try await session.evaluate("document.dispatchEvent(new Event('scroll'));true")
        }
        let ys = (opts.values["y"] ?? "0").split(separator: ",").compactMap { Double($0) }
        let out = opts.values["out"] ?? dir.appendingPathComponent("web.png").path
        for (i, y) in ys.enumerated() {
            let data = try await session.snapshot(scrollY: y)
            let target = ys.count == 1 ? out : out.replacingOccurrences(of: ".png", with: "-\(i).png")
            try data.write(to: URL(fileURLWithPath: target))
            print("저장: \(target)")
        }
    }

    static func runPDFPNG(_ args: [String]) throws {
        let opts = Opts(args)
        guard let input = opts.positional.first else { usage(); exit(2) }
        let page = Int(opts.values["page"] ?? "") ?? 0
        let scale = CGFloat(Double(opts.values["scale"] ?? "") ?? 2)
        guard let pdf = PDFDocument(url: URL(fileURLWithPath: input)), let p = pdf.page(at: page) else { throw ImportError.unsupportedInput("PDF/페이지 없음") }
        let box = p.bounds(for: .mediaBox)
        let image = p.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let data = rep.representation(using: .png, properties: [:]) else {
            throw ImportError.unsupportedInput("렌더 실패")
        }
        let out = opts.values["out"] ?? "page\(page).png"
        try data.write(to: URL(fileURLWithPath: out))
        print("PNG: \(out)")
    }
}
