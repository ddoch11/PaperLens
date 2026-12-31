import Foundation

/// The summary video of a paper: `<paper>/video/summary.mp4`, with a note of how it was made next to it.
public struct SummaryFilm: Codable, Sendable {
    static let folder = "video", fileName = "summary.mp4", recordName = "summary.json"

    public var madeAt: Date
    public var seconds: Double
    public var agent: String
    /// The model that wrote the script, in the tool's words.
    public var model: String?
    public var voice: String
    public var storyboard: Storyboard
    /// When each spoken line begins, in seconds.
    public var starts: [Double]?

    public init(madeAt: Date, seconds: Double, agent: String, model: String?, voice: String, storyboard: Storyboard, starts: [Double]?) {
        self.madeAt = madeAt; self.seconds = seconds; self.agent = agent; self.model = model; self.voice = voice; self.storyboard = storyboard; self.starts = starts
    }

    public static func file(in paperDirectory: URL) -> URL { paperDirectory.appendingPathComponent("\(folder)/\(fileName)") }

    /// nil when there is no video.
    public static func load(from paperDirectory: URL) -> SummaryFilm? {
        guard FileManager.default.fileExists(atPath: file(in: paperDirectory).path),
              let data = try? Data(contentsOf: paperDirectory.appendingPathComponent("\(folder)/\(recordName)")) else { return nil }
        return try? JSONCoding.decoder.decode(SummaryFilm.self, from: data)
    }
}

/// Makes a summary video: an agent writes a storyboard, a voice on this Mac reads it, film.html draws it.
@MainActor
public final class FilmMaker {
    public enum Step: Equatable, Sendable {
        /// Pictures of the figures for the agent.
        case looking
        case planning
        /// Chapters that are written, and all of them.
        case writing(Int, Int)
        /// What went back to the agent, last of all.
        case correcting([String])
        /// The whole is read once more.
        case reviewing
        case voice(Narrator.Step)
        /// How much of the video is drawn, 0...1.
        case drawing(Double)
    }

    /// What was mended or left out on the way, one line each.
    public private(set) var log: [String] = []

    /// Where the voice's environment and passing files are kept.
    private let library: URL
    private let reader: URL, root: URL

    /// `reader`: the folder with film.html. `root`: a folder that holds it and the papers (the pages may read nothing else).
    public init(library: URL, reader: URL, root: URL) { self.library = library; self.reader = reader; self.root = root }

    /// Makes the video and puts it into `directory`, the paper's folder; one that is there already stays until then.
    /// `figures`: the paper's pictures and the folder they are in.
    public func make(_ document: PaperDocument, figures: (document: PaperDocument, base: URL), into directory: URL, length: FilmLength = .full, voice: NarrationVoice = .standard, agent: AskAgent, options: AskOptions,
                     onStep: @escaping @Sendable (Step) -> Void) async throws -> SummaryFilm {
        let narrator = Narrator(directory: library.appendingPathComponent("voice", isDirectory: true), voice: voice)
        try narrator.check()
        let work = library.appendingPathComponent("video-work/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let renderer = FilmRenderer(reader: reader, root: root)
        defer { renderer.close(); try? FileManager.default.removeItem(at: work) }
        let subject = FilmRenderer.Subject(paper: document.paper, figures: figures.document, base: figures.base)
        let (board, model) = try await script(document.paper, subject, length: length, agent: agent, options: options, renderer: renderer, work: work, onStep: onStep)
        let film = work.appendingPathComponent(SummaryFilm.fileName)
        let timing = try await Self.film(board, subject, renderer: renderer, narrator: narrator, work: work, to: film, onStep: onStep)
        let record = SummaryFilm(madeAt: Date(), seconds: timing.duration, agent: agent.rawValue, model: model, voice: voice.title, storyboard: board, starts: timing.voices)
        // The new one takes the place of the old one only when it is whole.
        let target = SummaryFilm.file(in: directory), folder = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.moveItem(at: film, to: target)
        try JSONCoding.encoder.encode(record).write(to: folder.appendingPathComponent(SummaryFilm.recordName), options: .atomic)
        try? log.joined(separator: "\n").write(to: folder.appendingPathComponent("script.log"), atomically: true, encoding: .utf8)
        return record
    }

    /// The storyboard: first a plan of the whole, then every chapter by a call of its own, at the same time. What is wrong with
    /// an answer goes back to the agent, twice at most; scenes that still say or show what they must not are left out.
    public func script(_ paper: Paper, _ subject: FilmRenderer.Subject, length: FilmLength = .full, agent: AskAgent, options: AskOptions, renderer: FilmRenderer, work: URL,
                       onStep: @escaping @Sendable (Step) -> Void) async throws -> (Storyboard, model: String?) {
        onStep(.looking)
        let pictures = try await renderer.pictures(of: subject, into: work.appendingPathComponent("figures", isDirectory: true), most: paper.source == .web ? PagePictureFiles.most : 10)
        let desk = library.appendingPathComponent("video-script", isDirectory: true), files = pictures.map(\.file)
        let source = StoryboardPrompt.first(paper: paper, pictures: pictures), usable = Set(pictures.map(\.id)), known = Storyboard.numbers(of: paper).union(Storyboard.numbers(of: subject.figures.paper))
        // Many calls in a row: one that fails for a passing reason must not take the others with it.
        let ask: @Sendable (String) async throws -> AskAnswer = { task in
            let call = { try await AskRunner.write(agent, system: StoryboardPrompt.system, prompt: source, pictures: files, after: task, options: options, workDirectory: desk) }
            do { return try await call() } catch let error as AskError {
                if case .signIn = error { throw error }
                if case .notInstalled = error { throw error }
                try await Task.sleep(for: .seconds(3))
                return try await call()
            }
        }

        onStep(.planning)
        var plan: FilmPlan?, model: String?, task = StoryboardPrompt.plan(length, characters: source.count), why = ""
        for _ in 0..<3 where plan == nil {
            let answer = try await ask(task)
            model = answer.model ?? options.model
            do {
                let p = try Storyboard.json(FilmPlan.self, in: answer.text)
                if (1...10).contains(p.chapters.count) { plan = p } else { why = StoryboardPrompt.chapterCount(p.chapters.count) }
            } catch { why = error.localizedDescription }
            if plan == nil {
                log.append("plan written again: \(why)")
                task = StoryboardPrompt.plan(length, characters: source.count) + "\n\n" + StoryboardPrompt.again(answer.text, [.init(why)])
            }
        }
        guard let plan else { throw FilmError.script(why) }

        let count = plan.chapters.count, done = Counter()
        onStep(.writing(0, count))
        let chapters = try await withThrowingTaskGroup(of: (Int, [Storyboard.Scene], [String]).self) { group in
            for i in 0..<count {
                group.addTask {
                    let made = try await Self.chapter(i, of: plan, length, known: known, figures: usable, ask: ask, look: { try await renderer.problems(of: $0, subject) })
                    onStep(.writing(done.next(), count))
                    return (i, made.scenes, made.notes)
                }
            }
            return try await group.reduce(into: [Int: ([Storyboard.Scene], [String])]()) { $0[$1.0] = ($1.1, $1.2) }
        }
        log += (0..<count).flatMap { chapters[$0]?.1 ?? [] }
        var board = Storyboard(title: plan.title, scenes: (0..<count).flatMap { chapters[$0]?.0 ?? [] })
        guard board.scenes.count >= 3, board.spoken.count >= 6 else { throw FilmError.script(L("Only \(board.scenes.count, "scene") could be used")) }
        // What only shows when the chapters stand together. The video can be made without it.
        onStep(.reviewing)
        do {
            let mended = try await Self.review(board, plan: plan, known: known, figures: usable, ask: ask, look: { try await renderer.problems(of: $0, subject) })
            board = mended.board
            log += mended.notes
        } catch let error as CancellationError {
            throw error
        } catch {
            try Task.checkCancellation()
            log.append("review skipped: \(error.localizedDescription)")
        }
        // Parts of figures are given by eye. Now that the script stands, their frames go to where they cut through nothing.
        let written = board
        return (await Task.detached { written.framed(by: pictures) }.value, model)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }

    /// `look`: what the page finds when it lays the scenes out.
    nonisolated private static func chapter(_ i: Int, of plan: FilmPlan, _ length: FilmLength, known: Set<Double>, figures: Set<String>, ask: @Sendable (String) async throws -> AskAnswer,
                                            look: @Sendable (Storyboard) async throws -> [Storyboard.Problem]) async throws -> (scenes: [Storyboard.Scene], notes: [String]) {
        var notes: [String] = []
        let name = "chapter \(i + 1) \(plan.chapters[i].name)"
        struct Part: Decodable { var scenes: [Storyboard.Scene] }
        let request = StoryboardPrompt.chapter(i, of: plan, length)
        var best: (scenes: [Storyboard.Scene], problems: [Storyboard.Problem])?, task = request, unreadable = ""
        for _ in 0..<3 {
            let answer = try await ask(task)
            var problems: [Storyboard.Problem]
            do {
                let scenes = try Storyboard.json(Part.self, in: answer.text).scenes.map { s in var s = s; s.chapter = plan.chapters[i].name; return s }
                let board = Storyboard(title: plan.title, scenes: scenes)
                problems = board.problems(known: known, figures: figures, whole: false)
                if i > 0 { for (n, s) in scenes.enumerated() where s.kind == .title { problems.append(.init(StoryboardPrompt.titleOnlyFirst(n + 1), scene: n, drops: true)) } }
                // The page only sees what has the right shape.
                if !scenes.isEmpty, !problems.contains(where: \.drops) { problems += try await look(board) }
                if best == nil || problems.count(where: \.drops) <= best!.problems.count(where: \.drops) { best = (scenes, problems) }
                if problems.isEmpty { break }
                notes.append("\(name): \(problems.count) to mend (\(problems[0].text.prefix(160)))")
            } catch let error as Storyboard.Unreadable {
                unreadable = error.localizedDescription
                problems = [.init(unreadable)]
            }
            task = request + "\n\n" + StoryboardPrompt.again(answer.text, problems)
        }
        guard let best else { throw FilmError.script("\(name): \(unreadable)") }
        let bad = Set(best.problems.filter(\.drops).compactMap(\.scene))
        for n in bad.sorted() where best.scenes.indices.contains(n) {
            notes.append("\(name): left out a \(best.scenes[n].kind.rawValue) scene (\(best.problems.first { $0.scene == n && $0.drops }?.text.prefix(160) ?? ""))")
        }
        return (best.scenes.enumerated().filter { !bad.contains($0.offset) }.map(\.element), notes)
    }

    // MARK: The look at the whole

    struct Edit: Decodable {
        var line: String?
        var scene: Int?
        var remove: Bool?
        var sub: String?
        var tts: String?
    }

    nonisolated private static func review(_ board: Storyboard, plan: FilmPlan, known: Set<Double>, figures: Set<String>, ask: @Sendable (String) async throws -> AskAnswer,
                                           look: @Sendable (Storyboard) async throws -> [Storyboard.Problem]) async throws -> (board: Storyboard, notes: [String]) {
        struct Answer: Decodable { var edits: [Edit] }
        let answer = try await ask(StoryboardPrompt.review(plan, script: StoryboardPrompt.outline(of: board)))
        let edits = try Storyboard.json(Answer.self, in: answer.text).edits
        var (scenes, notes) = apply(edits, to: board, known: known, figures: figures)
        // The page has the last word on every scene that changed.
        let kept = scenes.indices.filter { scenes[$0] != nil }
        let drawn = Storyboard(title: board.title, scenes: kept.compactMap { scenes[$0] })
        for p in try await look(drawn) where p.drops {
            guard let n = p.scene, kept.indices.contains(n), scenes[kept[n]] != board.scenes[kept[n]] else { continue }
            scenes[kept[n]] = board.scenes[kept[n]]
            notes.append("review: took back the edit of scene \(kept[n] + 1): \(p.text.prefix(160))")
        }
        return (Storyboard(title: board.title, scenes: scenes.compactMap { $0 }), notes)
    }

    /// Takes over the edits that leave a scene no worse than it was. A scene is nil when it is left out.
    nonisolated static func apply(_ edits: [Edit], to board: Storyboard, known: Set<Double>, figures: Set<String>) -> (scenes: [Storyboard.Scene?], notes: [String]) {
        var scenes: [Storyboard.Scene?] = board.scenes, notes: [String] = [], drop: [Int: Set<Int>] = [:], gone = 0
        func trouble(_ s: Storyboard.Scene) -> [Storyboard.Problem] { Storyboard(title: board.title, scenes: [s]).problems(known: known, figures: figures, whole: false) }
        for e in edits.prefix(20) {
            if let n = e.scene, e.remove == true, e.line == nil {
                guard n > 1, n <= scenes.count, board.scenes[n - 1].kind != .title, scenes[n - 1] != nil, gone < 3 else { continue }
                scenes[n - 1] = nil
                gone += 1
                notes.append("review: dropped scene \(n)")
                continue
            }
            let at = (e.line ?? "").split(separator: ".").compactMap { Int($0) }
            guard at.count == 2, at[0] >= 1, at[0] <= scenes.count, var s = scenes[at[0] - 1], s.beats.indices.contains(at[1] - 1) else { continue }
            if e.remove == true {
                drop[at[0] - 1, default: []].insert(at[1] - 1)
            } else if let sub = e.sub, let tts = e.tts {
                let before = trouble(s)
                s.beats[at[1] - 1].sub = sub
                s.beats[at[1] - 1].tts = tts
                let after = trouble(s)
                if after.count(where: \.drops) > before.count(where: \.drops) || after.count > before.count {
                    notes.append("review: kept line \(e.line ?? "") as it was, the new one did not pass (\(after.last?.text.prefix(120) ?? ""))")
                } else {
                    scenes[at[0] - 1] = s
                    notes.append("review: \(e.line ?? "") \"\(sub)\"")
                }
            }
        }
        for (i, beats) in drop.sorted(by: { $0.key < $1.key }) {
            guard var s = scenes[i], beats.count < s.beats.count else { continue }
            // What a line made appear comes with the next one, else with the one before.
            for j in beats.sorted(by: >) {
                let shown = s.beats[j].show ?? []
                s.beats.remove(at: j)
                let to = min(j, s.beats.count - 1)
                if !shown.isEmpty { s.beats[to].show = (s.beats[to].show ?? []) + shown }
                notes.append("review: dropped line \(i + 1).\(j + 1)")
            }
            scenes[i] = s
        }
        return (scenes, notes)
    }

    /// Voice and pictures for a storyboard. Answers when everything happens in it.
    public static func film(_ board: Storyboard, _ subject: FilmRenderer.Subject, renderer: FilmRenderer, narrator: Narrator, work: URL, to url: URL,
                            onStep: @escaping @Sendable (Step) -> Void) async throws -> FilmTiming {
        let lines = try await narrator.read(board.spoken, into: work.appendingPathComponent("voice", isDirectory: true)) { onStep(.voice($0)) }
        let timing = FilmTiming(board, seconds: lines.map(\.seconds))
        onStep(.drawing(0))
        try await renderer.film(board, subject, timing: timing, voices: lines.map(\.file), to: url) { onStep(.drawing($0)) }
        return timing
    }
}
