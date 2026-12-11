import Foundation

/// A trip packed into a file that another copy of Mileway can open.
struct TripEnvelope: Codable {
    static let formatName = "mileway.trip"
    static let fileExtension = "mileway"

    var format: String = TripEnvelope.formatName
    var version: Int = 1
    var exportedAt: Date = Date()
    var trip: Trip
}

enum TripShare {
    static func encode(_ trip: Trip) -> Data? {
        try? JSONEncoder().encode(TripEnvelope(trip: trip))
    }

    /// Read a shared trip. The copy gets fresh ids, so importing never
    /// overwrites a trip already on the phone, and the route comes with it.
    static func decode(_ data: Data) -> Trip? {
        guard let envelope = try? JSONDecoder().decode(TripEnvelope.self, from: data),
              envelope.format == TripEnvelope.formatName else { return nil }
        var trip = envelope.trip
        trip.id = UUID()
        trip.stops = trip.stops.map { stop in
            var s = stop
            s.id = UUID()
            return s
        }
        trip.extras = trip.extras.map { extra in
            var e = extra
            e.id = UUID()
            return e
        }
        trip.createdAt = Date()
        trip.updatedAt = Date()
        trip.normalizeKinds()
        return trip
    }

    /// A safe file name such as "Blue Ridge to DC.mileway".
    static func fileName(for trip: Trip) -> String {
        var base = ""
        for ch in trip.name where ch.isLetter || ch.isNumber || ch == " " || ch == "-" || ch == "_" {
            base.append(ch)
        }
        base = base.trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Trip" }
        return String(base.prefix(60)) + "." + TripEnvelope.fileExtension
    }
}
