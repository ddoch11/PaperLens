import Foundation

/// Where a paper was left, as the page scripts tell it and take it: `{a: {id, n, f, y}, p}`.
public struct ReadingPlace: Codable, Hashable, Sendable {
    /// The paragraph at a line of the window: which of the elements that show it, the share of it above that line,
    /// and how far down the window the line is.
    public struct Spot: Codable, Hashable, Sendable {
        public var id: String
        public var n: Int
        public var f: Double
        public var y: Double

        public init(id: String, n: Int = 0, f: Double, y: Double) { self.id = id; self.n = n; self.f = f; self.y = y }
    }

    public var a: Spot?
    /// The share of the whole length above the window, in a PDF above its middle. For PDFs, and for a paragraph that is gone.
    public var p: Double

    public init(a: Spot? = nil, p: Double) { self.a = a; self.p = min(1, max(0, p)) }

    /// From a page's message. The site of a web page can write such a message, too: only what can be a place gets in.
    public init?(message: [String: Any]) {
        guard let p = (message["p"] as? NSNumber)?.doubleValue, p.isFinite else { return nil }
        self.init(p: p)
        guard let a = message["a"] as? [String: Any], let id = a["id"] as? String, !id.isEmpty, id.count <= 64,
              let f = (a["f"] as? NSNumber)?.doubleValue, abs(f) < 10_000, let y = (a["y"] as? NSNumber)?.doubleValue, (0...10_000).contains(y) else { return }
        self.a = Spot(id: id, n: min(10_000, max(0, (a["n"] as? NSNumber)?.intValue ?? 0)), f: f, y: y)
    }

    public var json: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "null" }
}

/// Where every paper was left (`places.json` in the library). Only the app writes it. A paper that keeps the look of its
/// PDF has two views, the text and the two PDFs side by side, and each has a place of its own.
public struct ReadingPlaces: Sendable {
    public enum View: String, Sendable { case page = "", pdf = "/pdf" }

    static let fileName = "places.json"
    private var places: [String: ReadingPlace]

    public init(in root: URL? = nil) {
        let data = root.flatMap { try? Data(contentsOf: $0.appendingPathComponent(Self.fileName)) }
        places = data.flatMap { try? JSONDecoder().decode([String: ReadingPlace].self, from: $0) } ?? [:]
    }

    public subscript(_ id: String, _ view: View) -> ReadingPlace? {
        get { places[id + view.rawValue] }
        set { places[id + view.rawValue] = newValue }
    }

    public func save(in root: URL) {
        if let data = try? JSONEncoder().encode(places) { try? data.write(to: root.appendingPathComponent(Self.fileName), options: .atomic) }
    }
}
