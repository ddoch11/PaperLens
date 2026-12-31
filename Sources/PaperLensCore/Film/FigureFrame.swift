import CoreGraphics
import Foundation
import ImageIO

/// Where the words and boxes of a figure are, so that the frame around a part of it cuts through none of them. An agent gives the part
/// by eye (`Storyboard.Beat.zoom`): `settled` moves each side a little, to where the least is in its way.
/// Everything is counted in dots of the picture, from its upper left corner; a zoom is 0...1 of it.
struct FigureFrame {
    enum Kind { case words, box }
    struct Piece: Equatable { var kind: Kind; var rect: CGRect }

    let size: CGSize
    /// Lines, curves and dots are not among them: a frame may cross those.
    let pieces: [Piece]
    /// The longer side of the picture. What counts as a letter or as near goes by it.
    private var long: CGFloat { max(size.width, size.height) }

    init(size: CGSize, pieces: [Piece]) { self.size = size; self.pieces = pieces }

    init?(contentsOf file: URL) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.init(image)
    }

    init?(_ image: CGImage) {
        let w = image.width, h = image.height
        guard w > 40, h > 40, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let grey = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h), long = CGFloat(max(w, h))
        let ink = Self.areas(grey, w, h, corners: true) { $0 < 190 }
        let letter = 0.05 * long
        var pieces = Self.words(ink.map(\.rect).filter { $0.height <= letter && $0.width <= 1.5 * letter }, long: long).map { Piece(kind: .words, rect: $0) }
        // Boxes: what a line goes all around, and areas filled with a colour.
        let edge = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: 1, dy: 1)
        let closed = Self.areas(grey, w, h, corners: false) { $0 >= 190 }.filter { edge.contains($0.rect) && CGFloat($0.dots) > 0.4 * $0.rect.width * $0.rect.height }.map { $0.rect.insetBy(dx: -2, dy: -2) }
        let filled = Self.areas(grey, w, h, corners: false) { $0 < 246 }.filter { CGFloat($0.dots) > 0.6 * $0.rect.width * $0.rect.height }.map(\.rect)
        for r in closed + filled where r.width > 0.025 * long && r.height > 0.018 * long {
            // Not the inside of a letter, and not the same box again: a filled one with a line around it is found twice.
            if pieces.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(r) && ($0.kind == .words || r.insetBy(dx: -4, dy: -4).contains($0.rect)) }) { continue }
            pieces.append(Piece(kind: .box, rect: r))
        }
        self.init(size: CGSize(width: w, height: h), pieces: pieces)
    }

    // MARK: Reading the picture

    /// Areas of dots that hang together. `corners`: dots that only touch at a corner do.
    private static func areas(_ grey: UnsafeBufferPointer<UInt8>, _ w: Int, _ h: Int, corners: Bool, _ belongs: (UInt8) -> Bool) -> [(rect: CGRect, dots: Int)] {
        struct Run { var from: Int, to: Int, row: Int, parent: Int }
        var runs: [Run] = [], before = 0..<0
        func root(_ i: Int) -> Int {
            var i = i
            while runs[i].parent != i { runs[i].parent = runs[runs[i].parent].parent; i = runs[i].parent }
            return i
        }
        let reach = corners ? 1 : 0
        for y in 0..<h {
            let first = runs.count, row = y * w
            var x = 0, k = before.lowerBound
            while x < w {
                guard belongs(grey[row + x]) else { x += 1; continue }
                let from = x
                while x < w, belongs(grey[row + x]) { x += 1 }
                let i = runs.count
                runs.append(Run(from: from, to: x - 1, row: y, parent: i))
                while k < before.upperBound, runs[k].to + reach < from { k += 1 }
                var j = k
                while j < before.upperBound, runs[j].from <= x - 1 + reach { let a = root(j), b = root(i); if a != b { runs[max(a, b)].parent = min(a, b) }; j += 1 }
            }
            before = first..<runs.count
        }
        var place: [Int: Int] = [:], out: [(x0: Int, y0: Int, x1: Int, y1: Int, dots: Int)] = []
        for i in runs.indices {
            let r = runs[i], n = r.to - r.from + 1
            if let p = place[root(i)] {
                out[p] = (min(out[p].x0, r.from), min(out[p].y0, r.row), max(out[p].x1, r.to), max(out[p].y1, r.row), out[p].dots + n)
            } else { place[root(i)] = out.count; out.append((r.from, r.row, r.to, r.row, n)) }
        }
        return out.map { (CGRect(x: $0.x0, y: $0.y0, width: $0.x1 - $0.x0 + 1, height: $0.y1 - $0.y0 + 1), $0.dots) }
    }

    /// Letters that stand next to each other are one piece, across the space between two words, too. Upright text goes the other way.
    private static func words(_ letters: [CGRect], long: CGFloat) -> [CGRect] {
        var parent = Array(letters.indices)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        func join(_ order: [Int], _ near: (CGRect, CGRect) -> Bool?) {
            for (n, i) in order.enumerated() {
                for j in order[(n + 1)...] {
                    guard let yes = near(letters[i], letters[j]) else { break }
                    if yes { parent[root(j)] = root(i) }
                }
            }
        }
        let most = 0.6 * 0.05 * long + 1
        join(letters.indices.sorted { letters[$0].minX < letters[$1].minX }) { a, b in
            let gap = b.minX - a.maxX
            if gap > most { return nil }
            return gap <= 0.6 * max(a.height, b.height) + 1 && min(a.maxY, b.maxY) - max(a.minY, b.minY) >= 0.4 * min(a.height, b.height)
        }
        join(letters.indices.sorted { letters[$0].minY < letters[$1].minY }) { a, b in
            let gap = b.minY - a.maxY
            if gap > most { return nil }
            return gap <= 0.3 * max(a.width, b.width) + 1 && min(a.maxX, b.maxX) - max(a.minX, b.minX) >= 0.6 * min(a.width, b.width)
        }
        var out: [Int: CGRect] = [:]
        for i in letters.indices { out[root(i), default: letters[i]] = out[root(i), default: letters[i]].union(letters[i]) }
        // A single small mark is a dot of a plot or a tick.
        return out.values.filter { max($0.width, $0.height) >= 0.012 * long && min($0.width, $0.height) >= 0.003 * long }.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    // MARK: Placing the frame

    /// The part `zoom` with sides that cut through as little as possible. Pieces that are mostly inside come in whole, the others stay out.
    func settled(_ zoom: [Double]) -> [Double] {
        guard zoom.count == 4 else { return zoom }
        var x = [min(zoom[0], zoom[2]), max(zoom[0], zoom[2])], y = [min(zoom[1], zoom[3]), max(zoom[1], zoom[3])]
        // A very small part is bare lines without a word.
        let small = (0.06 / max(1e-6, (x[1] - x[0]) * (y[1] - y[0]))).squareRoot()
        if small > 1 {
            func wider(_ v: [Double]) -> [Double] { let n = min(1, (v[1] - v[0]) * small), from = min(1 - n, max(0, (v[0] + v[1] - n) / 2)); return [from, from + n] }
            x = wider(x); y = wider(y)
        }
        let asked: [CGFloat] = [x[0] * size.width, y[0] * size.height, x[1] * size.width, y[1] * size.height]
        var side = asked
        let share = pieces.map { inside($0.rect, asked) }
        for _ in 0..<3 {
            let before = side
            for k in [0, 2, 1, 3] {
                let along = k % 2 == 0 ? size.width : size.height, outward: CGFloat = k < 2 ? -1 : 1, length = asked[k % 2 + 2] - asked[k % 2]
                let out = 0.14 * along, back = min(0.09 * along, 0.25 * length)
                var best = (cost: CGFloat.infinity, at: side[k])
                for step in stride(from: -back, through: out, by: 1.5) {
                    var s = side
                    s[k] = min(1.01 * along, max(-0.01 * along, asked[k] + outward * step))
                    let c = cost(s, asked, share)
                    if c < best.cost - 1e-9 { best = (c, s[k]) }
                }
                side[k] = best.at
            }
            if side == before { break }
        }
        return [side[0] / size.width, side[1] / size.height, side[2] / size.width, side[3] / size.height].map { (min(1.01, max(-0.01, Double($0))) * 10000).rounded() / 10000 }
    }

    /// How much of a piece lies in a frame [x0, y0, x1, y1], 0...1.
    private func inside(_ r: CGRect, _ s: [CGFloat]) -> CGFloat {
        max(0, min(r.maxX, s[2]) - max(r.minX, s[0])) * max(0, min(r.maxY, s[3]) - max(r.minY, s[1])) / (r.width * r.height)
    }

    private func cost(_ s: [CGFloat], _ asked: [CGFloat], _ share: [CGFloat]) -> CGFloat {
        var sum: CGFloat = 0
        for (k, along) in [size.width, size.height, size.width, size.height].enumerated() {
            let moved = (k < 2 ? asked[k] - s[k] : s[k] - asked[k]) / along
            sum += moved > 0 ? 2.2 * moved : -3.2 * moved
        }
        let air = 0.011 * long
        for (p, was) in zip(pieces, share) {
            let r = p.rect
            guard r.maxX > s[0] - air, r.minX < s[2] + air, r.maxY > s[1] - air, r.minY < s[3] + air else { sum += was * weight(p, s); continue }
            let now = inside(r.insetBy(dx: min(1.5, r.width / 4), dy: min(1.5, r.height / 4)), s)
            if now > 0.001, now < 0.999 { sum += weight(p, s); continue }
            // Something asked for that stays out, or something nobody asked for that comes in.
            sum += weight(p, s) * (now < 0.5 ? was : was > 0 ? 0.2 * (1 - was) : 0.06)
            let gap = now < 0.5 ? max(s[0] - r.maxX, r.minX - s[2], s[1] - r.maxY, r.minY - s[3]) : min(r.minX - s[0], s[2] - r.maxX, r.minY - s[1], s[3] - r.maxY)
            // Squared: in a narrow gap the middle is the best place.
            if gap < air { let close = 1 - max(0, gap) / air; sum += 0.45 * weight(p, s) * close * close }
        }
        return sum
    }

    /// Words are never cut if it can be helped. A part of a large plot or table has to cut its box.
    private func weight(_ p: Piece, _ s: [CGFloat]) -> CGFloat {
        let extent = max(p.rect.width / size.width, p.rect.height / size.height)
        func falling(_ from: CGFloat, _ to: CGFloat, _ high: CGFloat, _ low: CGFloat) -> CGFloat { high - (high - low) * min(1, max(0, (extent - from) / (to - from))) }
        return p.kind == .words ? falling(0.3, 0.8, 1, 0.3) : falling(0.25, 0.65, 0.9, 0.12)
    }
}

public extension Storyboard {
    /// The storyboard with frames that cut through nothing. `pictures`: the figures as the agent saw them.
    func framed(by pictures: [StoryboardPrompt.Picture]) -> Storyboard {
        var out = self, read: [String: FigureFrame] = [:]
        for (i, s) in scenes.enumerated() where s.kind == .figure {
            guard let id = s.figure, s.beats.contains(where: { $0.zoom != nil }) else { continue }
            if read[id] == nil { read[id] = pictures.first { $0.id == id }.flatMap { FigureFrame(contentsOf: $0.file) } }
            guard let figure = read[id] else { continue }
            for (k, b) in s.beats.enumerated() { if let z = b.zoom { out.scenes[i].beats[k].zoom = figure.settled(z) } }
        }
        return out
    }
}
