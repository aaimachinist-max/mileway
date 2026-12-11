import Foundation

/// What the assistant did with one request.
struct AssistantReply {
    var text: String
    var success: Bool = true
    /// Set when a stop was added, so it can be undone.
    var addedStopID: UUID? = nil
    var openSmartPlan: Bool = false
}

/// Carries out a request against a trip: reads it (on-device model first,
/// keywords otherwise), finds the place, and changes the trip.
@MainActor
enum Assistant {
    static let examples = [
        "Find the nearest gas station ahead",
        "Add a coffee stop halfway",
        "Find a hotel near Roanoke",
        "Add a playground around mile 150",
        "Stay 2 nights in Asheville",
        "Shorten my stop order",
    ]

    static func handle(_ text: String, tripID: UUID, store: TripStore, locator: LocationService) async -> AssistantReply {
        guard let trip = store.trip(tripID) else { return AssistantReply(text: "This trip no longer exists.", success: false) }
        let names = trip.stops.map(\.name)
        var command = CommandParser.parse(text, stopNames: names)
        if let fromModel = await TripAI.parse(text, stopNames: names, fallback: command) {
            command = fromModel
        }
        return await run(command, tripID: tripID, store: store, locator: locator)
    }

    static func run(_ command: TripCommand, tripID: UUID, store: TripStore, locator: LocationService) async -> AssistantReply {
        guard let trip = store.trip(tripID) else { return AssistantReply(text: "This trip no longer exists.", success: false) }

        switch command.action {
        case .unknown:
            return AssistantReply(text: "I didn't catch something I can do. Try \"find the nearest gas station ahead\", \"add a hotel near Roanoke\" or \"remove Roanoke\".", success: false)

        case .smartPlan:
            return AssistantReply(text: "Opening Smart plan.", openSmartPlan: true)

        case .optimize:
            guard trip.stops.count > 3 else {
                return AssistantReply(text: "There need to be at least two stops between the start and the end to reorder.", success: false)
            }
            let better = Optimizer.optimized(trip.stops)
            if better.map(\.id) == trip.stops.map(\.id) {
                return AssistantReply(text: "Your stops are already in a short order.")
            }
            let saved = Optimizer.pathLength(trip.stops) - Optimizer.pathLength(better)
            store.update(tripID) { $0.stops = better }
            store.route(tripID)
            return AssistantReply(text: "Reordered your stops. Roughly \(Fmt.miles(saved)) shorter.")

        case .reverse:
            guard trip.stops.count > 1 else { return AssistantReply(text: "There is no route to reverse yet.", success: false) }
            store.update(tripID) { $0.stops.reverse() }
            store.route(tripID)
            return AssistantReply(text: "Reversed the route. It now starts at \(trip.stops.last?.name ?? "the old destination").")

        case .removeStop:
            guard let i = command.stopIndex, trip.stops.indices.contains(i) else {
                return AssistantReply(text: "I couldn't tell which stop you meant. Use its name as it appears in the plan.", success: false)
            }
            let stop = trip.stops[i]
            store.update(tripID) { t in t.stops.removeAll { $0.id == stop.id } }
            store.route(tripID)
            return AssistantReply(text: "Removed \(stop.name).")

        case .setNights:
            guard let i = command.stopIndex, trip.stops.indices.contains(i) else {
                return AssistantReply(text: "I couldn't tell which stop you meant. Use its name as it appears in the plan.", success: false)
            }
            guard i > 0 else {
                return AssistantReply(text: "The trip starts at \(trip.stops[i].name), so there is no night to add there.", success: false)
            }
            let stop = trip.stops[i]
            store.update(tripID) { t in
                if let j = t.stops.firstIndex(where: { $0.id == stop.id }) { t.stops[j].nights = command.nights }
            }
            return AssistantReply(text: "Staying \(Fmt.plural(command.nights, "night")) at \(stop.name).")

        case .addCategory, .addPlace:
            return await add(command, trip: trip, store: store, locator: locator)
        }
    }

    // MARK: Adding a place

    private static func add(_ command: TripCommand, trip: Trip, store: TripStore, locator: LocationService) async -> AssistantReply {
        let kind = command.kind ?? .waypoint
        let query = command.search
        let what = query.isEmpty ? kind.searchQuery : query
        let line = RouteLine(trip: trip)
        var found: Place?
        var where_ = ""

        switch command.anchor {
        case .nearMe:
            guard let me = await locator.current() else {
                return AssistantReply(text: "I couldn't get your location. Allow location for Mileway in Settings, or say where, like \"near \(trip.stops.last?.name ?? "Roanoke")\".", success: false)
            }
            if let here = line.nearest(to: me), here.offMeters < 40_000 {
                found = await firstAhead(kind: kind, query: query, line: line, fromMeters: here.routeMeters)
                if let p = found {
                    where_ = "\(Fmt.miles(max(0, p.routeMeters - here.routeMeters))) ahead"
                }
            }
            if found == nil {
                // Not on the route, or nothing close to it ahead: plain nearest.
                found = await PlaceSearch.nearby(kind: kind, center: me, radiusMeters: 25_000, limit: 5, query: query).first
                if let p = found { where_ = "\(Fmt.miles(p.offMeters)) from you" }
            }

        case .nearStop(let i):
            guard trip.stops.indices.contains(i) else { break }
            found = await PlaceSearch.nearby(kind: kind, center: trip.stops[i].coordinate, radiusMeters: 15_000, limit: 5, query: query).first
            where_ = "near \(trip.stops[i].name)"

        case .mile(let miles):
            guard !line.isEmpty, let center = line.point(atMeters: miles * Geo.metersPerMile) else { break }
            found = await closestToRoute(kind: kind, query: query, center: center, line: line)
            where_ = "around mile \(Int(miles))"

        case .halfway:
            guard !line.isEmpty, let center = line.point(atMeters: line.totalMeters / 2) else { break }
            found = await closestToRoute(kind: kind, query: query, center: center, line: line)
            where_ = "about halfway"

        case .best:
            if command.action == .addPlace {
                found = await PlaceSearch.lookup(query, around: trip.stops.map(\.coordinate))
            } else if let center = bestPoint(for: kind, trip: trip, line: line) {
                found = await closestToRoute(kind: kind, query: query, center: center.coordinate, line: line)
                where_ = center.label
            }
        }

        guard var place = found else {
            if line.isEmpty && command.anchor != .nearMe && command.action == .addCategory {
                return AssistantReply(text: "The route isn't loaded yet, so I can't search along it. Try again in a moment.", success: false)
            }
            return AssistantReply(text: "I couldn't find \(article(what)) \(what)\(where_.isEmpty ? "" : " " + where_). Try another place or wording.", success: false)
        }

        if let near = line.nearest(to: place.coordinate) {
            place.routeMeters = near.routeMeters
            place.offMeters = near.offMeters
        }
        if let existing = trip.stops.first(where: { Geo.distance($0.coordinate, place.coordinate) < 60 }) {
            return AssistantReply(text: "\(existing.name) is already on this trip.", success: false)
        }
        let stop = place.asStop()
        store.addStop(stop, to: trip.id)

        var text = "Added \(place.name)"
        if !where_.isEmpty { text += ", \(where_)" }
        if !line.isEmpty && command.action == .addCategory && place.offMeters < 25_000 {
            text += place.detourMinutes <= 1 ? ", right on your route." : ", about \(place.detourMinutes) min off your route."
        } else {
            text += "."
        }
        return AssistantReply(text: text, addedStopID: stop.id)
    }

    private static func article(_ word: String) -> String {
        guard let first = word.lowercased().first else { return "a" }
        return "aeiou".contains(first) ? "an" : "a"
    }

    /// The first matching place you would reach driving on from `fromMeters`,
    /// keeping to places close to the road.
    private static func firstAhead(kind: StopKind, query: String, line: RouteLine, fromMeters: Double) async -> Place? {
        var near: [Place] = []
        var loose: [Place] = []
        for aheadMiles in [2.0, 12, 28, 50, 80] {
            let m = fromMeters + aheadMiles * Geo.metersPerMile
            if m > line.totalMeters + 2_000 && aheadMiles > 2 { break }
            guard let center = line.point(atMeters: min(m, line.totalMeters)) else { break }
            let results = await PlaceSearch.nearby(kind: kind, center: center, radiusMeters: 14_000, limit: 10, query: query)
            for var p in results {
                guard let pos = line.nearest(to: p.coordinate), pos.routeMeters >= fromMeters - 800 else { continue }
                p.routeMeters = pos.routeMeters
                p.offMeters = pos.offMeters
                if pos.offMeters <= 3_500 { near.append(p) } else if pos.offMeters <= 10_000 { loose.append(p) }
            }
            if !near.isEmpty { break }
        }
        return near.min { $0.routeMeters < $1.routeMeters } ?? loose.min { $0.routeMeters < $1.routeMeters }
    }

    /// Of the places around `center`, the one that takes you least off the route.
    private static func closestToRoute(kind: StopKind, query: String, center: Coordinate, line: RouteLine) async -> Place? {
        let results = await PlaceSearch.nearby(kind: kind, center: center, radiusMeters: 15_000, limit: 10, query: query)
        var best: Place?
        for var p in results {
            guard let pos = line.nearest(to: p.coordinate) else { continue }
            p.routeMeters = pos.routeMeters
            p.offMeters = pos.offMeters
            if best == nil || p.offMeters < (best?.offMeters ?? 0) { best = p }
        }
        return best ?? results.first
    }

    /// With no position given, put the stop where Smart plan says one is due;
    /// failing that, halfway.
    private static func bestPoint(for kind: StopKind, trip: Trip, line: RouteLine) -> (coordinate: Coordinate, label: String)? {
        guard !line.isEmpty else {
            return trip.stops.last.map { ($0.coordinate, "near \($0.name)") }
        }
        let wanted: [SuggestionKind]
        switch kind {
        case .fuel, .charging: wanted = [.fuel]
        case .food: wanted = [.lunch, .dinner]
        case .lodging: wanted = [.overnight]
        case .rest, .park, .playground, .coffee: wanted = [.stretch]
        default: wanted = []
        }
        if let s = SmartPlanner.suggestions(for: trip).first(where: { wanted.contains($0.kind) }) {
            return (s.coordinate, "around mile \(Int(Geo.miles(s.routeMeters))), where one is due")
        }
        guard let mid = line.point(atMeters: line.totalMeters / 2) else { return nil }
        return (mid, "about halfway")
    }
}
