import Foundation

// Everything in Engine/ uses Foundation only, so it can be compiled and
// tested on any machine (see ci/engine-tests).

struct Coordinate: Codable, Hashable, Sendable {
    var lat: Double
    var lon: Double

    /// Same place to within about 10 cm. Used to match saved legs to stops.
    func isSame(_ other: Coordinate) -> Bool {
        abs(lat - other.lat) < 1e-6 && abs(lon - other.lon) < 1e-6
    }
}

enum StopKind: String, Codable, CaseIterable, Sendable {
    case start, waypoint, destination
    case fuel, food, coffee, lodging, attraction, park, playground, rest, charging, scenic
    /// A point the route is pulled through, with no stop made there.
    case via

    /// Kinds whose label follows the stop's position in the trip.
    var isPositional: Bool { self == .start || self == .waypoint || self == .destination }

    var label: String {
        switch self {
        case .start: return "Start"
        case .waypoint: return "Stop"
        case .destination: return "Destination"
        case .fuel: return "Gas"
        case .food: return "Food"
        case .coffee: return "Coffee"
        case .lodging: return "Hotel"
        case .attraction: return "Attraction"
        case .park: return "Park"
        case .playground: return "Playground"
        case .rest: return "Rest area"
        case .charging: return "EV charging"
        case .scenic: return "Scenic view"
        case .via: return "Route through"
        }
    }

    /// SF Symbol name.
    var symbol: String {
        switch self {
        case .start: return "flag.fill"
        case .waypoint: return "mappin"
        case .destination: return "flag.checkered"
        case .fuel: return "fuelpump.fill"
        case .food: return "fork.knife"
        case .coffee: return "cup.and.saucer.fill"
        case .lodging: return "bed.double.fill"
        case .attraction: return "star.fill"
        case .park: return "tree.fill"
        case .playground: return "figure.play"
        case .rest: return "figure.walk"
        case .charging: return "bolt.car.fill"
        case .scenic: return "binoculars.fill"
        case .via: return "arrow.triangle.turn.up.right.diamond.fill"
        }
    }

    /// What to type into a map search to find this kind of place.
    var searchQuery: String {
        switch self {
        case .start, .waypoint, .destination, .via: return "point of interest"
        case .fuel: return "gas station"
        case .food: return "restaurant"
        case .coffee: return "coffee shop"
        case .lodging: return "hotel"
        case .attraction: return "tourist attraction"
        case .park: return "park"
        case .playground: return "playground"
        case .rest: return "rest area"
        case .charging: return "EV charging station"
        case .scenic: return "scenic viewpoint"
        }
    }

    var defaultDwellMinutes: Int {
        switch self {
        case .start, .destination, .via: return 0
        case .waypoint: return 30
        case .fuel: return 10
        case .food: return 45
        case .coffee: return 15
        case .lodging: return 0
        case .attraction: return 90
        case .park: return 45
        case .playground: return 25
        case .rest: return 15
        case .charging: return 30
        case .scenic: return 20
        }
    }

    /// Kinds offered in the Explore tab, in display order.
    static let explorable: [StopKind] = [.fuel, .food, .coffee, .attraction, .park, .playground, .scenic, .rest, .lodging, .charging]
}

struct Stop: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var address: String = ""
    var coordinate: Coordinate
    var kind: StopKind = .waypoint
    /// Minutes spent here before driving on (ignored when staying overnight).
    var dwellMinutes: Int = 0
    /// Nights slept here. 0 means a pass-through stop.
    var nights: Int = 0
    /// Money spent at this stop: tickets, a known hotel rate, and so on.
    var cost: Double = 0
    var notes: String = ""
    var phone: String = ""
    var website: String = ""
    /// A fixed date and time to leave this stop. When set, it replaces the
    /// stop length and nights, which then follow from it.
    var departAt: Date? = nil
    /// A date and time the traveler wants to have arrived by. The plan warns when it will be missed.
    var arriveBy: Date? = nil
}

extension Stop {
    // Decoded by hand so trips saved by earlier versions still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        coordinate = try c.decode(Coordinate.self, forKey: .coordinate)
        kind = try c.decodeIfPresent(StopKind.self, forKey: .kind) ?? .waypoint
        dwellMinutes = try c.decodeIfPresent(Int.self, forKey: .dwellMinutes) ?? 0
        nights = try c.decodeIfPresent(Int.self, forKey: .nights) ?? 0
        cost = try c.decodeIfPresent(Double.self, forKey: .cost) ?? 0
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
        website = try c.decodeIfPresent(String.self, forKey: .website) ?? ""
        departAt = try c.decodeIfPresent(Date.self, forKey: .departAt)
        arriveBy = try c.decodeIfPresent(Date.self, forKey: .arriveBy)
    }
}

/// One driven segment between two consecutive stops.
struct Leg: Codable, Hashable, Sendable {
    var from: Coordinate
    var to: Coordinate
    var meters: Double
    var seconds: Double
    var path: [Coordinate]
    /// True when no real route was available (offline) and this is a straight-line guess.
    var estimated: Bool = false
    /// The road name Apple gives the route, such as "I-75 N".
    var name: String = ""
    /// True when the traveler chose this route over the default one.
    var picked: Bool = false
}

extension Leg {
    // Decoded by hand so trips saved by earlier versions (without the newer
    // fields) still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = try c.decode(Coordinate.self, forKey: .from)
        to = try c.decode(Coordinate.self, forKey: .to)
        meters = try c.decode(Double.self, forKey: .meters)
        seconds = try c.decode(Double.self, forKey: .seconds)
        path = try c.decode([Coordinate].self, forKey: .path)
        estimated = try c.decodeIfPresent(Bool.self, forKey: .estimated) ?? false
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        picked = try c.decodeIfPresent(Bool.self, forKey: .picked) ?? false
    }
}

struct TripSettings: Codable, Hashable, Sendable {
    var mpg: Double = 24
    var gasPrice: Double = 3.10
    var tankRangeMiles: Double = 380
    var adults: Int = 2
    var kids: Int = 0
    var rooms: Int = 1
    var maxDriveHoursPerDay: Double = 7
    var breakEveryHours: Double = 2.5
    /// Minutes after midnight that each driving day starts.
    var departMinutes: Int = 8 * 60
    var lodgingPerNight: Double = 140
    var foodPerPersonPerDay: Double = 35
    var avoidTolls: Bool = false
    var avoidHighways: Bool = false

    var people: Int { max(1, adults + kids) }
}

struct ExtraCost: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var label: String
    var amount: Double
}

struct Trip: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var startDate: Date
    var stops: [Stop] = []
    /// Cache of routed segments, matched to stops by coordinates.
    var legs: [Leg] = []
    var settings = TripSettings()
    var extras: [ExtraCost] = []
    var theme: Int = 0
    var createdAt = Date()
    var updatedAt = Date()

    func leg(from: Coordinate, to: Coordinate) -> Leg? {
        legs.first { $0.from.isSame(from) && $0.to.isSame(to) }
    }

    /// The leg arriving at stop `index`, if it has been routed.
    func legInto(_ index: Int) -> Leg? {
        guard index > 0, index < stops.count else { return nil }
        return leg(from: stops[index - 1].coordinate, to: stops[index].coordinate)
    }

    /// Drop cached legs that no longer connect two consecutive stops.
    mutating func pruneLegs() {
        var keep: [Leg] = []
        for i in stops.indices.dropFirst() {
            if let l = legInto(i), !keep.contains(where: { $0.from.isSame(l.from) && $0.to.isSame(l.to) }) {
                keep.append(l)
            }
        }
        legs = keep
    }

    /// First stop is the start, last is the destination, anything positional
    /// in between is a plain stop. Named kinds (gas, hotel...) are left alone.
    mutating func normalizeKinds() {
        for i in stops.indices where stops[i].kind.isPositional {
            if i == 0 { stops[i].kind = .start }
            else if i == stops.count - 1 { stops[i].kind = .destination }
            else { stops[i].kind = .waypoint }
        }
    }

    var routeSummary: String {
        guard let first = stops.first else { return "No stops yet" }
        guard stops.count > 1, let last = stops.last else { return first.name }
        return "\(first.name) → \(last.name)"
    }
}
