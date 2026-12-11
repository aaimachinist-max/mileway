import Foundation

enum Export {
    /// The whole trip as plain text, for Messages, Mail or Notes.
    static func text(_ trip: Trip, calendar: Calendar = .current) -> String {
        let it = ItineraryBuilder.build(trip, calendar: calendar)
        let cost = CostBreakdown.compute(trip, itinerary: it)
        var lines: [String] = []
        lines.append(trip.name)
        lines.append("\(Fmt.miles(it.totalMeters)) · \(Fmt.duration(it.totalSeconds)) driving · \(Fmt.plural(it.dayCount, "day")) · about \(Fmt.money(cost.total))")

        for row in it.rows {
            let stop = trip.stops[row.index]
            if row.startsDay, let day = it.day(row.day) {
                lines.append("")
                var header = "DAY \(day.day) · \(Fmt.dayDate(day.date, calendar: calendar))"
                if day.driveSeconds > 0 { header += " · \(Fmt.duration(day.driveSeconds)), \(Fmt.miles(day.meters))" }
                lines.append(header)
            }
            if row.index > 0 {
                if row.routed {
                    lines.append("   ↓ \(row.estimated ? "about " : "")\(Fmt.duration(row.driveSeconds)) · \(Fmt.miles(row.driveMeters))\(row.roadNights > 0 ? " · \(Fmt.plural(row.roadNights, "night")) on the way, place not picked" : "")")
                } else {
                    lines.append("   ↓ route not loaded yet")
                }
            }
            var line = "• "
            if let arrive = row.arrive, row.routed { line += "\(Fmt.time(arrive, calendar: calendar))  " }
            else if row.index == 0, let depart = row.depart { line += "\(Fmt.time(depart, calendar: calendar))  " }
            line += stop.name
            if row.nights > 0 { line += " (\(Fmt.plural(row.nights, "night")))" }
            else if stop.dwellMinutes > 0 && row.index > 0 { line += " (\(Fmt.duration(Double(stop.dwellMinutes) * 60)))" }
            lines.append(line)
            if !stop.address.isEmpty { lines.append("    \(stop.address)") }
            if !stop.notes.isEmpty { lines.append("    Note: \(stop.notes)") }
        }

        lines.append("")
        lines.append("BUDGET · \(Fmt.money(cost.total)) total, \(Fmt.money(cost.perPerson)) per person")
        lines.append("Gas \(Fmt.money(cost.fuel)) · Lodging \(Fmt.money(cost.lodging)) · Food \(Fmt.money(cost.food)) · Stops \(Fmt.money(cost.stops)) · Other \(Fmt.money(cost.extras))")
        return lines.joined(separator: "\n")
    }

    /// Google Maps directions through every stop. Google accepts at most 9
    /// stops between the start and the end, so longer trips are thinned evenly.
    static func googleMapsURL(_ trip: Trip) -> URL? {
        guard trip.stops.count >= 2, let first = trip.stops.first, let last = trip.stops.last else { return nil }
        func pair(_ c: Coordinate) -> String { "\(c.lat),\(c.lon)" }
        var middle = Array(trip.stops.dropFirst().dropLast())
        if middle.count > 9 {
            let step = Double(middle.count - 1) / 8.0
            middle = (0..<9).map { middle[Int((Double($0) * step).rounded())] }
        }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "www.google.com"
        comps.path = "/maps/dir/"
        var items = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "origin", value: pair(first.coordinate)),
            URLQueryItem(name: "destination", value: pair(last.coordinate)),
            URLQueryItem(name: "travelmode", value: "driving"),
        ]
        if !middle.isEmpty {
            items.append(URLQueryItem(name: "waypoints", value: middle.map { pair($0.coordinate) }.joined(separator: "|")))
        }
        comps.queryItems = items
        return comps.url
    }
}

enum SampleTrips {
    /// A ready-made trip so the app has something to show on first launch.
    static func blueRidge(startDate: Date, settings: TripSettings = TripSettings()) -> Trip {
        var trip = Trip(name: "Blue Ridge to DC", startDate: startDate)
        trip.settings = settings
        trip.theme = 1
        trip.stops = [
            Stop(name: "Atlanta", address: "Atlanta, GA", coordinate: Coordinate(lat: 33.7490, lon: -84.3880), kind: .start),
            Stop(name: "Asheville", address: "Asheville, NC", coordinate: Coordinate(lat: 35.5951, lon: -82.5515), kind: .waypoint, dwellMinutes: 0, nights: 1),
            Stop(name: "Roanoke", address: "Roanoke, VA", coordinate: Coordinate(lat: 37.2710, lon: -79.9414), kind: .waypoint, dwellMinutes: 60),
            Stop(name: "Shenandoah National Park", address: "Big Meadows, Skyline Drive, VA", coordinate: Coordinate(lat: 38.5180, lon: -78.4370), kind: .park, dwellMinutes: 120, nights: 1, cost: 30),
            Stop(name: "Washington, DC", address: "Washington, DC", coordinate: Coordinate(lat: 38.9072, lon: -77.0369), kind: .destination, nights: 2),
        ]
        return trip
    }
}
