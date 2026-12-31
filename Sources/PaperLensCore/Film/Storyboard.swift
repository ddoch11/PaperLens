import Foundation

/// A summary video as data: what the voice says, and what stands on the screen meanwhile. An agent writes it
/// (`StoryboardPrompt`), `problems` checks it against the paper, film.js draws it. Nothing in it is ever run.
public struct Storyboard: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case title, statement, figure, equation, derive, grid, flow, table, bars, compare, list, plot
    }

    /// A name in `show` and `focus`. Agents write 1 as well as "1".
    public struct Key: Codable, Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
        public var description: String
        public init(stringLiteral value: String) { description = value }
        public init(_ value: String) { description = value }
        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let i = try? c.decode(Int.self) { description = String(i) } else if let d = try? c.decode(Double.self) { description = String(d) } else { description = try c.decode(String.self) }
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(description)
        }
    }

    /// One spoken line, and what changes on the screen with it.
    public struct Beat: Codable, Hashable, Sendable {
        /// The caption, with coloured words "[blue:입력]" and formulas "$x$".
        public var sub: String
        /// The same line as it is read aloud: Hangul only.
        public var tts: String
        public var show: [Key]?
        public var focus: [Key]?
        /// The part of the figure to go to: [x0, y0, x1, y1], each 0...1 from the upper left corner. The agent gives it by eye, `framed` puts it right.
        public var zoom: [Double]?

        public init(sub: String, tts: String, show: [Key]? = nil, focus: [Key]? = nil, zoom: [Double]? = nil) {
            self.sub = sub; self.tts = tts; self.show = show; self.focus = focus; self.zoom = zoom
        }
    }

    public struct Part: Codable, Hashable, Sendable { public var id: Key; public var color: String?; public var note: String? }
    public struct Node: Codable, Hashable, Sendable { public var id: Key; public var text: String; public var note: String?; public var color: String?; public var at: [Double] }
    public struct Edge: Codable, Hashable, Sendable { public var from: Key; public var to: Key; public var text: String? }
    public struct Bar: Codable, Hashable, Sendable { public var label: String; public var value: Double; public var text: String?; public var hi: Bool?; public var color: String? }
    public struct Card: Codable, Hashable, Sendable { public var title: String; public var color: String?; public var lines: [String]? }
    public struct Axis: Codable, Hashable, Sendable { public var label: String?; public var min: Double?; public var max: Double?; public var log: Bool? }
    /// `fn`: a function of x that the paper gives; `points`: values it measured.
    public struct Curve: Codable, Hashable, Sendable { public var fn: String?; public var points: [[Double]]?; public var text: String?; public var color: String? }
    public struct Step: Codable, Hashable, Sendable { public var tex: String; public var note: String? }
    /// What happens to the numbers of a grid next (film.js knows the operations and works them out).
    public struct Way: Codable, Hashable, Sendable { public var op: String; public var by: Double?; public var values: [[Double]]?; public var cols: [String]?; public var text: String? }
    public struct Mark: Codable, Hashable, Sendable { public var x: Double; public var text: String }

    public struct Scene: Codable, Hashable, Sendable {
        public var kind: Kind
        public var chapter: String?
        public var heading: String?
        public var beats: [Beat]
        /// statement
        public var lines: [String]?
        /// figure: its id in the paper
        public var figure: String?
        /// equation: TeX with \part{1}{...} around the pieces that `parts` explains
        public var tex: String?
        public var parts: [Part]?
        /// derive: a formula worked out line by line
        public var steps: [Step]?
        /// grid: example numbers, and what is done to them
        public var rows: [String]?
        public var cols: [String]?
        public var values: [[Double]]?
        public var label: String?
        public var ways: [Way]?
        /// table: cells of a table of the paper
        public var columns: [String]?
        public var cells: [[Key]]?
        /// flow
        public var nodes: [Node]?
        public var edges: [Edge]?
        /// bars
        public var bars: [Bar]?
        public var unit: String?
        public var source: String?
        public var better: String?
        /// compare
        public var cards: [Card]?
        /// list
        public var items: [String]?
        /// plot
        public var curves: [Curve]?
        public var marks: [Mark]?
        public var x: Axis?
        public var y: Axis?
    }

    public var title: String
    public var scenes: [Scene]
    public init(title: String, scenes: [Scene]) { self.title = title; self.scenes = scenes }

    /// Something to mend, in words an agent can act on.
    public struct Problem: Codable, Hashable, Sendable {
        /// Which scene, counted from 0; nil: the whole.
        public var scene: Int?
        public var text: String
        /// The scene must not be shown like this (a number the paper does not have, a formula that cannot be drawn).
        public var drops: Bool

        public init(_ text: String, scene: Int? = nil, drops: Bool = false) { self.text = text; self.scene = scene; self.drops = drops }
    }

    // MARK: Reading an answer

    public enum Unreadable: LocalizedError, Equatable {
        case noJSON
        case malformed(String)
        public var errorDescription: String? {
            switch self {
            case .noJSON: return "답에 JSON이 없다"
            case .malformed(let why): return "JSON을 읽을 수 없다: \(why)"
            }
        }
    }

    /// The storyboard in an agent's answer, whatever stands around it.
    public static func read(_ answer: String) throws -> Storyboard { try json(Storyboard.self, in: answer) }

    static func json<T: Decodable>(_ type: T.Type, in answer: String) throws -> T {
        guard let from = answer.firstIndex(of: "{"), let to = answer.lastIndex(of: "}"), from < to else { throw Unreadable.noJSON }
        do {
            return try JSONDecoder().decode(T.self, from: Data(answer[from...to].utf8))
        } catch let error as DecodingError {
            func place(_ path: [CodingKey]) -> String { path.map { $0.intValue.map { "[\($0)]" } ?? "." + $0.stringValue }.joined() }
            switch error {
            case .keyNotFound(let key, let c): throw Unreadable.malformed("\(place(c.codingPath))에 \"\(key.stringValue)\"가 없다")
            case .typeMismatch(_, let c), .valueNotFound(_, let c): throw Unreadable.malformed("\(place(c.codingPath))의 값이 형식과 다르다")
            case .dataCorrupted(let c): throw Unreadable.malformed("\(place(c.codingPath)) \(c.debugDescription) \((c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? "")")
            @unknown default: throw Unreadable.malformed("\(error)")
            }
        }
    }

    /// Every line the voice reads, in order.
    public var spoken: [String] { scenes.flatMap { $0.beats.map(\.tts) } }
}

// MARK: - Checking

public extension Storyboard {
    /// What is wrong with it. Empty: it can be made.
    /// `figures`: ids of the figures that can be shown. `known`: the numbers of the paper (`numbers(of:)`).
    func problems(known: Set<Double>, figures: Set<String>, whole: Bool = true) -> [Problem] {
        var out: [Problem] = []
        if whole, !(4...60).contains(scenes.count) { out.append(.init("장면이 \(scenes.count)개다. 7~11개로 한다.")) }
        if scenes.last?.kind == .title { out.append(.init("마지막 장면은 title이 될 수 없다.")) }
        for (i, s) in scenes.enumerated() {
            let name = "장면 \(i + 1)(\(s.kind.rawValue))"
            func say(_ what: String) { out.append(.init("\(name): \(what)", scene: i, drops: true)) }
            func mind(_ what: String) { out.append(.init("\(name): \(what)", scene: i)) }
            if s.beats.isEmpty { say("beats가 비어 있다.") }
            if s.beats.count > 9 { mind("beats가 \(s.beats.count)개로 너무 많다. 장면을 나눈다.") }
            switch s.kind {
            case .title: break
            case .statement: if !(1...4).contains(s.lines?.count ?? 0) { say("lines는 1~4줄이다.") }
            case .figure:
                if !figures.contains(s.figure ?? "") { say("figure \"\(s.figure ?? "")\"는 쓸 수 없다. 쓸 수 있는 그림: \(figures.sorted().joined(separator: ", "))") }
                for z in s.beats.compactMap(\.zoom) where z.count != 4 || z.contains(where: { !(-0.01...1.01).contains($0) }) || abs(z[0] - z[2]) < 0.02 || abs(z[1] - z[3]) < 0.02 {
                    say("zoom \(z)이 잘못됐다. [x0, y0, x1, y1]이고 값은 0~1이다.")
                }
            case .equation:
                if (s.tex ?? "").isEmpty { say("tex가 없다.") }
                for p in s.parts ?? [] where !(s.tex ?? "").contains("\\part{\(p.id)}{") { say("tex에 \\part{\(p.id)}{...}가 없다.") }
                if (s.parts?.count ?? 0) > 4 { mind("parts는 4개까지다.") }
                if (s.parts?.count ?? 0) > 1, s.beats.count < 2 { mind("수식 장면은 조각마다 줄을 나눠 설명한다. 한 줄로 지나가지 않는다.") }
            case .derive:
                if !(2...6).contains(s.steps?.count ?? 0) { say("steps는 2~6줄이다.") }
            case .grid:
                if (s.values ?? []).isEmpty { say("values가 없다.") }
                if (s.ways?.count ?? 0) > 5 { say("ways는 5개까지다.") }
            case .table:
                let cells = s.cells ?? []
                if !(2...6).contains(s.columns?.count ?? 0) || !(1...8).contains(cells.count) { say("table은 2~6칸, 1~8줄이다.") }
                if (s.source ?? "").isEmpty { say("source(표 번호와 조건)가 없다.") }
            case .flow:
                let nodes = s.nodes ?? [], ids = Set(nodes.map(\.id))
                if !(2...9).contains(nodes.count) { say("nodes는 2~9개다.") }
                if ids.count != nodes.count { say("nodes의 id가 겹친다.") }
                if nodes.contains(where: { $0.at.count != 2 || !(0...5).contains($0.at[0]) || !(0...3).contains($0.at[1]) }) { say("at은 [열 0~5, 줄 0~3]이다.") }
                else {
                    for (a, n) in nodes.enumerated() { for m in nodes[..<a] where abs(n.at[0] - m.at[0]) < 0.9 && abs(n.at[1] - m.at[1]) < 0.9 { say("\"\(n.text)\"와 \"\(m.text)\"가 같은 자리에 있다.") } }
                }
                for e in s.edges ?? [] where !ids.contains(e.from) || !ids.contains(e.to) { say("edges의 \(e.from) → \(e.to)가 없는 칸을 가리킨다.") }
            case .bars:
                let bars = s.bars ?? []
                if !(2...7).contains(bars.count) { say("bars는 2~7개다.") }
                if bars.contains(where: { $0.value < 0 }) { say("음수는 막대로 그릴 수 없다.") }
                if (s.source ?? "").isEmpty { say("source(표 번호와 조건)가 없다.") }
                for b in bars where !Self.isKnown(b.value, in: known) { say("막대 값 \(Self.plain(b.value))이 논문에 없다. 논문에 적힌 값만 쓴다.") }
            case .compare: if !(2...3).contains(s.cards?.count ?? 0) { say("cards는 2~3개다.") }
            case .list: if !(2...5).contains(s.items?.count ?? 0) { say("items는 2~5개다.") }
            case .plot:
                let curves = s.curves ?? []
                if !(1...4).contains(curves.count) { say("curves는 1~4개다.") }
                for c in curves {
                    guard let points = c.points else { if (c.fn ?? "").isEmpty { say("곡선에 fn이나 points가 있어야 한다.") }; continue }
                    if (s.source ?? "").isEmpty { say("points를 쓰면 source(표나 그림 번호와 조건)가 있어야 한다.") }
                    for p in points {
                        if p.count != 2 { say("points는 [x, y] 짝이다."); break }
                        for v in p where !Self.isKnown(v, in: known) { say("점의 값 \(Self.plain(v))이 글에 없다. 글에 적힌 값만 쓴다.") }
                    }
                }
            }
            if s.kind == .title, s.beats.count > 1 { mind("title 장면은 줄 하나만 쓴다. 나머지 말은 다음 장면에서 한다.") }
            if s.kind != .title, s.standstill > 2 { mind("\(s.standstill)줄이 이어서 화면이 그대로다. show, focus, zoom으로 줄마다 달라지게 하거나 줄을 합친다.") }
            let names = s.names
            for k in s.beats.flatMap({ ($0.show ?? []) + ($0.focus ?? []) }) where !names.isEmpty && !names.contains(k) {
                say("show/focus의 \"\(k)\"가 없다. 쓸 수 있는 것: \(names.prefix(12).map(\.description).joined(separator: ", "))")
            }
            // The numbers of a worked example are checked where they are worked out (film.js).
            for text in s.kind == .grid ? [] : s.shownTexts {
                for n in Self.numbers(in: Self.withoutMath(text)) where !Self.isKnown(n, in: known) {
                    say("\"\(Self.words(text))\"의 숫자 \(Self.plain(n))이 논문에 없다. 논문에 적힌 그대로 쓰거나 숫자를 뺀다.")
                }
            }
            for b in s.beats {
                let length = Self.words(b.sub).count
                if length > 88 { mind("자막이 \(length)자로 길다. 두 줄로 나눈다: \"\(b.sub)\"") }
                if let bad = b.tts.first(where: { !Self.canBeRead($0) }) { say("tts에 \"\(bad)\"가 있다. 숫자, 영어, 기호를 모두 읽는 소리대로 한글로 쓴다: \"\(b.tts)\"") }
                else if Self.kept(of: Self.hangul(Self.withoutMath(b.sub)), in: Self.hangul(b.tts)) < 0.8 { mind("tts가 자막과 다른 말을 한다. 자막: \"\(b.sub)\" tts: \"\(b.tts)\"") }
            }
        }
        let length = spoken.reduce(0) { $0 + Self.hangul($1).count }
        if whole, length < 300 { out.append(.init("말이 모두 \(length)음절로 너무 짧다.")) }
        return out
    }

    // MARK: Pieces of the check

    /// The numbers a video may say: those of the text, its tables and its formulas.
    static func numbers(of paper: Paper) -> Set<Double> { numbers(in: source(of: paper)) }

    internal static func source(of paper: Paper) -> String {
        ([paper.title.text, paper.meta.published ?? "", paper.arxivId ?? ""] + paper.authors).joined(separator: "\n") + "\n" + AskPrompt.paperText(paper, around: nil, limit: .max, cells: .max)
    }

    /// A comma belongs to a number when three digits follow it: "2,048" is one number, "[3,1]" are two.
    internal static func numbers(in text: String) -> Set<Double> {
        var out = Set<Double>()
        for m in text.matches(of: #/(?:\d{1,3}(?:,\d{3})+(?!\d)|\d+)(?:\.\d+)?/#) { if let v = Double(m.output.replacing(",", with: "")) { out.insert(v) } }
        return out
    }

    /// Small whole numbers are often written as words in a paper ("six layers").
    internal static func isKnown(_ n: Double, in known: Set<Double>) -> Bool { known.contains(n) || (n == n.rounded() && (0...12).contains(n)) }

    internal static func plain(_ n: Double) -> String { n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n) }

    internal static func withoutMath(_ text: String) -> String { text.replacing(#/\$[^$]*\$/#, with: " ") }

    /// A caption as it is read on the screen, about as long as it looks.
    internal static func words(_ text: String) -> String {
        // The brackets of a mark go, those of a vector stay: "[blue:[0, 1]]".
        var plain = "", open: [Bool] = [], rest = text[...]
        while let c = rest.first {
            if let mark = rest.prefixMatch(of: #/\[(?:blue|green|gold|red|purple|teal):/#) { open.append(true); rest = rest[mark.range.upperBound...]; continue }
            rest = rest.dropFirst()
            if c == "[" { open.append(false) } else if c == "]", open.popLast() == true { continue }
            plain.append(c)
        }
        return plain
            .replacing(#/\\[a-zA-Z]+/#, with: "x").replacing(#/[\${}^_]/#, with: "")
    }

    internal static func hangul(_ text: String) -> String { String(text.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.map(Character.init)) }

    internal static func canBeRead(_ c: Character) -> Bool {
        c.isWhitespace || ".,?!…'\"‘’“”-~·:;()".contains(c) || c.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) }
    }

    /// How much of `a` comes back in `b` in the same order (0...1).
    internal static func kept(of a: String, in b: String) -> Double {
        let x = Array(a), y = Array(b)
        guard !x.isEmpty else { return 1 }
        var row = [Int](repeating: 0, count: y.count + 1)
        for c in x {
            var corner = 0
            for j in 0..<y.count {
                let up = row[j + 1]
                row[j + 1] = c == y[j] ? corner + 1 : max(up, row[j])
                corner = up
            }
        }
        return Double(row[y.count]) / Double(x.count)
    }
}

private extension Storyboard.Scene {
    /// The most lines in a row during which nothing on the screen changes.
    var standstill: Int {
        var seen = Set<Storyboard.Key>(), before = "", run = 0, most = 0
        for b in beats {
            seen.formUnion(b.show ?? [])
            let now = "\(seen.map(\.description).sorted())\(b.focus?.map(\.description) ?? [])\(b.zoom ?? [])"
            run = now == before ? run + 1 : 1
            before = now
            most = max(most, run)
        }
        return most
    }

    /// What `show` and `focus` may name.
    var names: [Storyboard.Key] {
        func count(_ n: Int?) -> [Storyboard.Key] { (0..<(n ?? 0)).map { .init(String($0)) } }
        switch kind {
        case .title, .figure: return []
        case .statement: return count(lines?.count)
        case .equation: return (parts ?? []).map(\.id)
        case .derive: return count(steps?.count)
        case .grid: return count((ways?.count ?? 0) + 1) + places(values?.count, values?.first?.count)
        case .table: return count(cells?.count) + places(cells?.count, columns?.count)
        case .flow: return (nodes ?? []).map(\.id)
        case .bars: return count(bars?.count)
        case .compare: return count(cards?.count)
        case .list: return count(items?.count)
        case .plot: return count(curves?.count)
        }
    }

    /// "r0", "c1", "r0c1". A grid may change its shape on the way: up to seven each.
    private func places(_ rows: Int?, _ cols: Int?) -> [Storyboard.Key] {
        let r = kind == .grid ? 7 : rows ?? 0, c = kind == .grid ? 7 : cols ?? 0
        return (0..<r).map { .init("r\($0)") } + (0..<c).map { .init("c\($0)") } + (0..<r).flatMap { i in (0..<c).map { .init("r\(i)c\($0)") } }
    }

    /// Everything a viewer reads in this scene, besides formulas and bar values.
    var shownTexts: [String] {
        var out = beats.map(\.sub) + [heading, chapter].compactMap { $0 } + (lines ?? []) + (items ?? [])
        out += (steps ?? []).compactMap(\.note) + (columns ?? []) + (cells ?? []).flatMap { $0.map(\.description) }
        out += (parts ?? []).compactMap(\.note) + (nodes ?? []).flatMap { [$0.text, $0.note ?? ""] } + (edges ?? []).compactMap(\.text)
        out += (bars ?? []).flatMap { [$0.label, $0.text ?? ""] } + (cards ?? []).flatMap { [$0.title] + ($0.lines ?? []) }
        return out + (curves ?? []).compactMap(\.text) + (marks ?? []).map(\.text)
    }
}
