import SwiftUI

enum Theme {
    static let accent = Color(red: 1.0, green: 0.42, blue: 0.29)
    static let ink = Color(red: 0.06, green: 0.10, blue: 0.20)

    /// Card backgrounds, picked by `trip.theme`.
    static let palettes: [[Color]] = [
        [Color(red: 0.99, green: 0.45, blue: 0.30), Color(red: 0.93, green: 0.22, blue: 0.47)], // sunset
        [Color(red: 0.11, green: 0.60, blue: 0.62), Color(red: 0.10, green: 0.30, blue: 0.58)], // ridge
        [Color(red: 0.40, green: 0.33, blue: 0.87), Color(red: 0.16, green: 0.15, blue: 0.45)], // dusk
        [Color(red: 0.98, green: 0.66, blue: 0.20), Color(red: 0.95, green: 0.36, blue: 0.22)], // desert
        [Color(red: 0.22, green: 0.66, blue: 0.42), Color(red: 0.07, green: 0.38, blue: 0.36)], // forest
        [Color(red: 0.24, green: 0.56, blue: 0.96), Color(red: 0.30, green: 0.28, blue: 0.80)], // coast
    ]

    static func gradient(_ index: Int) -> LinearGradient {
        let colors = palettes[((index % palettes.count) + palettes.count) % palettes.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Route color for each day of the trip.
    static let dayColors: [Color] = [
        Color(red: 1.00, green: 0.42, blue: 0.29),
        Color(red: 0.16, green: 0.50, blue: 0.96),
        Color(red: 0.13, green: 0.68, blue: 0.50),
        Color(red: 0.60, green: 0.36, blue: 0.92),
        Color(red: 0.96, green: 0.62, blue: 0.12),
        Color(red: 0.90, green: 0.26, blue: 0.52),
    ]

    static func dayColor(_ day: Int) -> Color {
        dayColors[((day - 1) % dayColors.count + dayColors.count) % dayColors.count]
    }

    static func color(for kind: StopKind) -> Color {
        switch kind {
        case .start: return Color(red: 0.13, green: 0.68, blue: 0.50)
        case .destination: return accent
        case .waypoint: return Color(red: 0.16, green: 0.50, blue: 0.96)
        case .fuel: return Color(red: 0.36, green: 0.42, blue: 0.52)
        case .food: return Color(red: 0.96, green: 0.56, blue: 0.12)
        case .coffee: return Color(red: 0.60, green: 0.40, blue: 0.26)
        case .lodging: return Color(red: 0.42, green: 0.34, blue: 0.86)
        case .attraction: return Color(red: 0.90, green: 0.26, blue: 0.52)
        case .park: return Color(red: 0.20, green: 0.62, blue: 0.34)
        case .playground: return Color(red: 0.10, green: 0.66, blue: 0.72)
        case .rest: return Color(red: 0.30, green: 0.52, blue: 0.70)
        case .charging: return Color(red: 0.14, green: 0.70, blue: 0.40)
        case .scenic: return Color(red: 0.56, green: 0.36, blue: 0.80)
        case .via: return Color(red: 0.36, green: 0.42, blue: 0.52)
        }
    }

    static func shadow(_ index: Int) -> Color {
        palettes[((index % palettes.count) + palettes.count) % palettes.count][1]
    }

    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }
}

/// Round colored icon for a kind of stop.
struct KindBadge: View {
    let kind: StopKind
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Theme.color(for: kind).gradient, in: Circle())
    }
}

/// Map pin for a stop on the trip: a numbered teardrop.
struct StopPin: View {
    let kind: StopKind
    let number: Int

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(.white).frame(width: 34, height: 34)
                Circle().fill(Theme.color(for: kind).gradient).frame(width: 28, height: 28)
                if kind == .waypoint {
                    Text("\(number)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            Triangle()
                .fill(.white)
                .frame(width: 12, height: 7)
                .offset(y: -1)
        }
        .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
    }
}

/// Small map marker for a place found in Explore.
struct PlaceDot: View {
    let kind: StopKind
    var selected: Bool = false

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: selected ? 13 : 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: selected ? 30 : 22, height: selected ? 30 : 22)
            .background(Theme.color(for: kind), in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
    }
}

struct Triangle: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// One figure with a small icon: "412 mi".
struct StatPill: View {
    let symbol: String
    let text: String
    var onDark: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.caption2.weight(.bold))
            Text(text).font(.footnote.weight(.semibold)).monospacedDigit()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .foregroundStyle(onDark ? Color.white : Color.primary)
        .background(onDark ? AnyShapeStyle(Color.white.opacity(0.22)) : AnyShapeStyle(Color.primary.opacity(0.07)), in: Capsule())
    }
}

/// The trip's shape drawn as a white line with dots at the stops.
struct RouteSparkline: View {
    let path: [Coordinate]
    let stops: [Coordinate]

    var body: some View {
        Canvas { context, size in
            let all = path.isEmpty ? stops : path
            guard all.count >= 2 else { return }
            let lats = all.map(\.lat), lons = all.map(\.lon)
            guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return }
            let midLat = (minLat + maxLat) / 2
            let squeeze = cos(midLat * .pi / 180)
            let w = max((maxLon - minLon) * squeeze, 0.0001)
            let h = max(maxLat - minLat, 0.0001)
            let inset = 10.0
            let width = Double(size.width), height = Double(size.height)
            let scale = min((width - inset * 2) / w, (height - inset * 2) / h)
            let ox = (width - w * scale) / 2
            let oy = (height - h * scale) / 2
            func point(_ c: Coordinate) -> CGPoint {
                let x: Double = ox + (c.lon - minLon) * squeeze * scale
                let y: Double = oy + (maxLat - c.lat) * scale
                return CGPoint(x: x, y: y)
            }
            var line = Path()
            line.move(to: point(all[0]))
            for c in all.dropFirst() { line.addLine(to: point(c)) }
            context.stroke(line, with: .color(.white.opacity(0.95)),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            for (i, s) in stops.enumerated() {
                let p = point(s)
                let r: CGFloat = (i == 0 || i == stops.count - 1) ? 5 : 3.5
                let dot = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: dot), with: .color(.white))
            }
        }
    }
}

extension Trip {
    /// A light version of the route for drawing small previews.
    var previewPath: [Coordinate] {
        var out: [Coordinate] = []
        for i in stops.indices.dropFirst() {
            if let leg = legInto(i) {
                out.append(contentsOf: Geo.thin(leg.path, maxPoints: 40))
            } else {
                out.append(stops[i - 1].coordinate)
                out.append(stops[i].coordinate)
            }
        }
        return out
    }
}

/// Number entry that updates its binding on every keystroke.
struct NumberField: View {
    let label: String
    @Binding var value: Double
    var prefix: String = ""
    var suffix: String = ""
    @State private var text: String = ""

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 3) {
                if !prefix.isEmpty { Text(prefix).foregroundStyle(.secondary) }
                TextField("0", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 90)
                if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary) }
            }
        }
        .onAppear { text = NumberField.string(value) }
        .onChange(of: text) { _, new in
            value = max(0, Double(new.replacingOccurrences(of: ",", with: ".")) ?? 0)
        }
    }

    static func string(_ v: Double) -> String {
        if v == 0 { return "" }
        return v == v.rounded() ? String(Int(v)) : String(v)
    }
}
