import Foundation

enum Geo {
    static let metersPerMile = 1609.344
    static let earthRadius = 6_371_000.0

    static func miles(_ meters: Double) -> Double { meters / metersPerMile }

    /// Great-circle distance in meters.
    static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let p1 = a.lat * .pi / 180, p2 = b.lat * .pi / 180
        let dLat = p2 - p1
        let dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(p1) * cos(p2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    static func length(_ path: [Coordinate]) -> Double {
        guard path.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<path.count { total += distance(path[i - 1], path[i]) }
        return total
    }

    static func interpolate(_ a: Coordinate, _ b: Coordinate, _ t: Double) -> Coordinate {
        Coordinate(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }

    /// Local flat projection (meters) around a reference latitude. Good enough
    /// for the short distances used in simplifying and nearest-point checks.
    private static func project(_ c: Coordinate, refLat: Double) -> (x: Double, y: Double) {
        let k = earthRadius * .pi / 180
        return (c.lon * k * cos(refLat * .pi / 180), c.lat * k)
    }

    /// Distance in meters from `p` to segment `a`-`b`, and how far along the segment (0...1).
    static func distanceToSegment(_ p: Coordinate, _ a: Coordinate, _ b: Coordinate) -> (meters: Double, t: Double) {
        let ref = p.lat
        let pp = project(p, refLat: ref), pa = project(a, refLat: ref), pb = project(b, refLat: ref)
        let dx = pb.x - pa.x, dy = pb.y - pa.y
        let len2 = dx * dx + dy * dy
        var t = 0.0
        if len2 > 0 { t = max(0, min(1, ((pp.x - pa.x) * dx + (pp.y - pa.y) * dy) / len2)) }
        let cx = pa.x + dx * t, cy = pa.y + dy * t
        let ex = pp.x - cx, ey = pp.y - cy
        return (sqrt(ex * ex + ey * ey), t)
    }

    /// Douglas-Peucker line simplification. Iterative, so long routes cannot overflow the stack.
    static func simplify(_ path: [Coordinate], toleranceMeters: Double) -> [Coordinate] {
        guard path.count > 2, toleranceMeters > 0 else { return path }
        var keep = [Bool](repeating: false, count: path.count)
        keep[0] = true
        keep[path.count - 1] = true
        var stack: [(Int, Int)] = [(0, path.count - 1)]
        while let (first, last) = stack.popLast() {
            guard last > first + 1 else { continue }
            var maxDist = 0.0
            var index = first
            for i in (first + 1)..<last {
                let d = distanceToSegment(path[i], path[first], path[last]).meters
                if d > maxDist { maxDist = d; index = i }
            }
            if maxDist > toleranceMeters {
                keep[index] = true
                stack.append((first, index))
                stack.append((index, last))
            }
        }
        var out: [Coordinate] = []
        out.reserveCapacity(path.count / 4)
        for i in path.indices where keep[i] { out.append(path[i]) }
        return out
    }

    /// Evenly thin a path to at most `maxPoints` points (keeps both ends).
    static func thin(_ path: [Coordinate], maxPoints: Int) -> [Coordinate] {
        guard path.count > maxPoints, maxPoints >= 2 else { return path }
        let step = Double(path.count - 1) / Double(maxPoints - 1)
        return (0..<maxPoints).map { path[min(path.count - 1, Int((Double($0) * step).rounded()))] }
    }
}

/// The whole trip as one line, with running distance and drive time at each point.
struct RouteLine: Sendable {
    private(set) var points: [Coordinate] = []
    private(set) var cumMeters: [Double] = []
    private(set) var cumSeconds: [Double] = []

    var totalMeters: Double { cumMeters.last ?? 0 }
    var totalSeconds: Double { cumSeconds.last ?? 0 }
    var isEmpty: Bool { points.count < 2 }

    init() {}

    /// Join the routed legs of a trip in stop order. Unrouted gaps are skipped.
    init(trip: Trip) {
        for i in trip.stops.indices.dropFirst() {
            if let leg = trip.legInto(i) { append(leg) }
        }
    }

    init(leg: Leg) { append(leg) }

    mutating func append(_ leg: Leg) {
        let path = leg.path.count >= 2 ? leg.path : [leg.from, leg.to]
        let pathLength = max(Geo.length(path), 0.001)
        // Scale so the line's length matches the routed distance exactly.
        let scale = leg.meters > 0 ? leg.meters / pathLength : 1
        var m = totalMeters
        var s = totalSeconds
        let m0 = m, s0 = s
        if points.isEmpty {
            points.append(path[0]); cumMeters.append(0); cumSeconds.append(0)
        }
        for i in 1..<path.count {
            m += Geo.distance(path[i - 1], path[i]) * scale
            let frac = leg.meters > 0 ? (m - m0) / leg.meters : Double(i) / Double(path.count - 1)
            s = s0 + leg.seconds * min(1, frac)
            points.append(path[i]); cumMeters.append(m); cumSeconds.append(s)
        }
    }

    private func locate(_ value: Double, in cum: [Double]) -> Coordinate? {
        guard points.count >= 2, let last = cum.last else { return points.first }
        if value <= 0 { return points.first }
        if value >= last { return points.last }
        // Binary search for the first point at or past `value`.
        var lo = 0, hi = cum.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if cum[mid] < value { lo = mid + 1 } else { hi = mid }
        }
        let i = max(1, lo)
        let span = cum[i] - cum[i - 1]
        let t = span > 0 ? (value - cum[i - 1]) / span : 0
        return Geo.interpolate(points[i - 1], points[i], t)
    }

    func point(atMeters m: Double) -> Coordinate? { locate(m, in: cumMeters) }
    func point(atSeconds s: Double) -> Coordinate? { locate(s, in: cumSeconds) }

    func meters(atSeconds s: Double) -> Double {
        guard points.count >= 2 else { return 0 }
        if s <= 0 { return 0 }
        if s >= totalSeconds { return totalMeters }
        var lo = 0, hi = cumSeconds.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if cumSeconds[mid] < s { lo = mid + 1 } else { hi = mid }
        }
        let i = max(1, lo)
        let span = cumSeconds[i] - cumSeconds[i - 1]
        let t = span > 0 ? (s - cumSeconds[i - 1]) / span : 0
        return cumMeters[i - 1] + (cumMeters[i] - cumMeters[i - 1]) * t
    }

    /// Closest point on the line to `c`: how far along the route it is, and how far off it.
    func nearest(to c: Coordinate) -> (routeMeters: Double, offMeters: Double)? {
        guard points.count >= 2 else { return nil }
        var best = (routeMeters: 0.0, offMeters: Double.greatestFiniteMagnitude)
        for i in 1..<points.count {
            let r = Geo.distanceToSegment(c, points[i - 1], points[i])
            if r.meters < best.offMeters {
                best = (cumMeters[i - 1] + (cumMeters[i] - cumMeters[i - 1]) * r.t, r.meters)
            }
        }
        return best
    }

    /// Points spaced evenly along the route, for searching "along the way".
    func samples(count: Int) -> [(coordinate: Coordinate, routeMeters: Double)] {
        guard !isEmpty, count > 0 else { return [] }
        return (0..<count).compactMap { i in
            let m = totalMeters * (Double(i) + 0.5) / Double(count)
            guard let p = point(atMeters: m) else { return nil }
            return (p, m)
        }
    }
}
