import AppKit

/// Turns a rough hand-drawn stroke into the regular shape that fits it best.
enum Shape {
    case line(NSPoint, NSPoint)
    case rectangle(NSRect)
    case ellipse(NSRect)
    case triangle(NSPoint, NSPoint, NSPoint)
    case freehand([NSPoint])   // open and not straight: left as drawn

    static func recognize(_ raw: [NSPoint]) -> Shape {
        let length = zip(raw, raw.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        guard raw.count > 2, length > 4 else { return .freehand(raw) }
        let points = resample(raw, count: 64, length: length)
        let box = bounds(of: points)
        let diagonal = hypot(box.width, box.height)
        let first = points[0], last = points[points.count - 1]

        if distance(first, last) > 0.25 * diagonal {
            let off = points.map { distance($0, toSegment: first, last) }.max()!
            guard off < 0.1 * distance(first, last) else { return .freehand(raw) }
            // Nearly horizontal or vertical lines snap to it.
            var end = last
            let angle = abs(atan2(last.y - first.y, last.x - first.x)) * 180 / .pi
            if angle < 7 || angle > 173 { end.y = first.y }
            if abs(angle - 90) < 7 { end.x = first.x }
            return .line(first, end)
        }

        let r = box
        let rectangle = [NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.maxX, y: r.minY),
                         NSPoint(x: r.maxX, y: r.maxY), NSPoint(x: r.minX, y: r.maxY)]
        let ellipse = (0..<48).map { i -> NSPoint in
            let t = Double(i) / 48 * 2 * .pi
            return NSPoint(x: r.midX + r.width / 2 * cos(t), y: r.midY + r.height / 2 * sin(t))
        }
        let triangle = largestTriangle(points)
        // Compare in both directions, so an outline must also be covered by the stroke.
        func error(_ outline: [NSPoint]) -> Double {
            let edges = Array(zip(outline, outline.dropFirst() + [outline[0]]))
            let toOutline = points.map { p in edges.map { distance(p, toSegment: $0.0, $0.1) }.min()! }
            let perimeter = edges.reduce(0) { $0 + distance($1.0, $1.1) }
            let samples = resample(outline + [outline[0]], count: 64, length: perimeter)
            let toStroke = samples.map { p in zip(points, points.dropFirst() + [points[0]]).map { distance(p, toSegment: $0.0, $0.1) }.min()! }
            return (toOutline.reduce(0, +) / Double(toOutline.count) + toStroke.reduce(0, +) / Double(toStroke.count)) / 2
        }
        let errors = [error(rectangle), error(ellipse), error(triangle)]
        switch errors.indices.min(by: { errors[$0] < errors[$1] })! {
        case 0: return .rectangle(r)
        case 1:
            // Almost round becomes a true circle.
            if abs(r.width - r.height) < 0.18 * max(r.width, r.height) {
                let d = (r.width + r.height) / 2
                return .ellipse(NSRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d))
            }
            return .ellipse(r)
        default: return .triangle(triangle[0], triangle[1], triangle[2])
        }
    }

    private static func distance(_ a: NSPoint, _ b: NSPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    private static func distance(_ p: NSPoint, toSegment a: NSPoint, _ b: NSPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
        let t = len == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len))
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }

    private static func bounds(of p: [NSPoint]) -> NSRect {
        let xs = p.map(\.x), ys = p.map(\.y)
        return NSRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    private static func resample(_ p: [NSPoint], count: Int, length: Double) -> [NSPoint] {
        let step = length / Double(count - 1)
        var out = [p[0]], travelled = 0.0, previous = p[0]
        for next in p.dropFirst() {
            var d = distance(previous, next)
            while travelled + d >= step && d > 0 {
                let t = (step - travelled) / d
                previous = NSPoint(x: previous.x + t * (next.x - previous.x), y: previous.y + t * (next.y - previous.y))
                out.append(previous)
                d = distance(previous, next)
                travelled = 0
            }
            travelled += d
            previous = next
        }
        if out.count < count { out.append(p[p.count - 1]) }
        return out
    }

    private static func largestTriangle(_ p: [NSPoint]) -> [NSPoint] {
        var best = [p[0], p[1], p[2]], area = 0.0
        for i in 0..<p.count { for j in (i + 1)..<max(i + 1, p.count) { for k in (j + 1)..<max(j + 1, p.count) {
            let a = abs((p[j].x - p[i].x) * (p[k].y - p[i].y) - (p[k].x - p[i].x) * (p[j].y - p[i].y))
            if a > area { area = a; best = [p[i], p[j], p[k]] }
        } } }
        return best
    }
}
