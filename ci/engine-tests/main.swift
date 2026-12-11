import Foundation

// Tests for the trip engine. Runs anywhere Swift runs (no Apple frameworks):
//   swiftc -swift-version 5 -o engine-tests ci/engine-tests/main.swift Mileway/Engine/*.swift && ./engine-tests

var failures = 0
var checks = 0

func check(_ ok: Bool, _ what: String, file: String = #file, line: Int = #line) {
    checks += 1
    if !ok {
        failures += 1
        print("FAIL line \(line): \(what)")
    }
}

func close(_ a: Double, _ b: Double, within tol: Double) -> Bool { abs(a - b) <= tol }

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!

func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
    utc.date(from: DateComponents(year: y, month: m, day: d, hour: 15))!
}

/// A straight leg between two stops at a fixed speed.
func leg(_ a: Coordinate, _ b: Coordinate, mph: Double = 60, points: Int = 50) -> Leg {
    let path = (0..<points).map { Geo.interpolate(a, b, Double($0) / Double(points - 1)) }
    let meters = Geo.length(path)
    return Leg(from: a, to: b, meters: meters, seconds: Geo.miles(meters) / mph * 3600, path: path)
}

func routed(_ trip: Trip, mph: Double = 60) -> Trip {
    var t = trip
    t.legs = []
    for i in t.stops.indices.dropFirst() {
        t.legs.append(leg(t.stops[i - 1].coordinate, t.stops[i].coordinate, mph: mph))
    }
    return t
}

let atlanta = Coordinate(lat: 33.7490, lon: -84.3880)
let nashville = Coordinate(lat: 36.1627, lon: -86.7816)
let louisville = Coordinate(lat: 38.2527, lon: -85.7585)
let chicago = Coordinate(lat: 41.8781, lon: -87.6298)
let quebec = Coordinate(lat: 46.8139, lon: -71.2080)

// MARK: Geo

check(close(Geo.miles(Geo.distance(atlanta, nashville)), 214, within: 4), "Atlanta-Nashville is about 214 mi in a straight line")
check(Geo.distance(atlanta, atlanta) == 0, "zero distance to self")
check(close(Geo.distance(atlanta, chicago), Geo.distance(chicago, atlanta), within: 0.001), "distance is symmetric")

do {
    let a = Coordinate(lat: 40, lon: -80), b = Coordinate(lat: 40, lon: -79)
    let mid = Coordinate(lat: 40.1, lon: -79.5)
    let r = Geo.distanceToSegment(mid, a, b)
    check(close(r.meters, 11_120, within: 150), "point 0.1 degree north of a segment is about 11.1 km away, got \(r.meters)")
    check(close(r.t, 0.5, within: 0.02), "projection lands mid-segment")
    let beyond = Geo.distanceToSegment(Coordinate(lat: 40, lon: -78), a, b)
    check(beyond.t == 1, "projection clamps to the segment end")
}

do {
    // A zig-zag with tiny wobble simplifies to its corners.
    var path: [Coordinate] = []
    for i in 0...100 { path.append(Coordinate(lat: 35 + Double(i) * 0.01, lon: -84 + (i % 2 == 0 ? 0.00001 : -0.00001))) }
    for i in 1...100 { path.append(Coordinate(lat: 36, lon: -84 + Double(i) * 0.01)) }
    let simple = Geo.simplify(path, toleranceMeters: 30)
    check(simple.count <= 4, "wobbly L-shape simplifies to a few points, got \(simple.count)")
    check(simple.first == path.first && simple.last == path.last, "simplify keeps both ends")
    check(close(Geo.length(simple), Geo.length(path), within: Geo.length(path) * 0.01), "simplify keeps the length within 1%")
    check(Geo.simplify(Array(path.prefix(2)), toleranceMeters: 30).count == 2, "two points pass through")
    let big = (0..<60_000).map { Coordinate(lat: 30 + Double($0) * 0.0001, lon: -90 + sin(Double($0) / 50) * 0.01) }
    check(Geo.simplify(big, toleranceMeters: 40).count < big.count / 4, "60k-point path simplifies without crashing")
    check(Geo.thin(path, maxPoints: 20).count == 20, "thin caps the point count")
    check(Geo.thin(path, maxPoints: 20).last == path.last, "thin keeps the last point")
}

// MARK: RouteLine

do {
    let l1 = leg(atlanta, nashville), l2 = leg(nashville, louisville)
    var trip = Trip(name: "t", startDate: date(2027, 3, 6))
    trip.stops = [Stop(name: "A", coordinate: atlanta), Stop(name: "N", coordinate: nashville), Stop(name: "L", coordinate: louisville)]
    trip.legs = [l2, l1] // out of order on purpose
    let line = RouteLine(trip: trip)
    check(close(line.totalMeters, l1.meters + l2.meters, within: 1), "route line length equals the legs' total")
    check(close(line.totalSeconds, l1.seconds + l2.seconds, within: 1), "route line time equals the legs' total")
    let atJoin = line.point(atMeters: l1.meters)!
    check(Geo.distance(atJoin, nashville) < 50, "the point at leg 1's length is Nashville")
    let half = line.point(atSeconds: l1.seconds / 2)!
    check(Geo.distance(half, Geo.interpolate(atlanta, nashville, 0.5)) < 3000, "half the time is half way at constant speed, off by \(Geo.distance(half, Geo.interpolate(atlanta, nashville, 0.5)))")
    check(close(line.meters(atSeconds: l1.seconds), l1.meters, within: 5), "meters(atSeconds:) matches at the join")
    check(line.point(atMeters: -5) == atlanta && Geo.distance(line.point(atMeters: 9e9)!, louisville) < 1, "clamps at both ends")
    let near = line.nearest(to: Coordinate(lat: nashville.lat, lon: nashville.lon - 0.06))!
    check(close(near.routeMeters, l1.meters, within: 6000), "nearest() finds Nashville's position along the route")
    check(close(near.offMeters, 5390, within: 600), "nearest() reports about 5.4 km off route, got \(near.offMeters)")
    let samples = line.samples(count: 8)
    check(samples.count == 8, "eight samples")
    check(zip(samples, samples.dropFirst()).allSatisfy { $0.routeMeters < $1.routeMeters }, "samples run in route order")
    check(RouteLine().isEmpty && RouteLine().samples(count: 4).isEmpty, "empty line is safe")

    // Leg whose routed distance is longer than its simplified path.
    var stretched = l1
    stretched.meters *= 1.2
    let sl = RouteLine(leg: stretched)
    check(close(sl.totalMeters, stretched.meters, within: 1), "line is scaled to the routed distance")
}

// MARK: Trip helpers

do {
    var trip = Trip(name: "t", startDate: date(2027, 3, 6))
    trip.stops = [Stop(name: "A", coordinate: atlanta), Stop(name: "N", coordinate: nashville),
                  Stop(name: "G", coordinate: louisville, kind: .fuel), Stop(name: "C", coordinate: chicago)]
    trip.normalizeKinds()
    check(trip.stops.map(\.kind) == [.start, .waypoint, .fuel, .destination], "kinds follow position, named kinds stay")
    trip.stops.swapAt(0, 3)
    trip.normalizeKinds()
    check(trip.stops.map(\.kind) == [.start, .waypoint, .fuel, .destination], "kinds re-normalize after a reorder")

    trip = routed(trip)
    check(trip.legs.count == 3, "three legs routed")
    trip.stops.remove(at: 1)
    trip.pruneLegs()
    check(trip.legs.count == 1, "pruning keeps only legs that still connect neighbours, got \(trip.legs.count)")
    check(trip.legInto(0) == nil && trip.legInto(99) == nil, "legInto is safe out of range")

    // Saved trips survive a round trip through JSON, including leg matching.
    let full = routed(SampleTrips.blueRidge(startDate: date(2027, 3, 6)))
    let data = try! JSONEncoder().encode([full])
    let back = try! JSONDecoder().decode([Trip].self, from: data)
    check(back[0].stops == full.stops, "stops survive JSON")
    check((1..<back[0].stops.count).allSatisfy { back[0].legInto($0) != nil }, "legs still match stops after JSON")
}

// MARK: Long drives and arrive-by

do {
    // The trip from the bug report: Grayson to Quebec City and back, about 20 hours each way.
    func leg(_ a: Coordinate, _ b: Coordinate, hours: Double, miles: Double) -> Leg {
        Leg(from: a, to: b, meters: miles * 1609.344, seconds: hours * 3600, path: [a, b])
    }
    func day(_ d: Date) -> String { "\(utc.component(.month, from: d))/\(utc.component(.day, from: d))" }
    var trip = Trip(name: "Quebec and back", startDate: utc.date(from: DateComponents(year: 2026, month: 12, day: 24))!)
    trip.settings.departMinutes = 8 * 60
    trip.settings.maxDriveHoursPerDay = 7
    trip.settings.rooms = 1
    trip.settings.lodgingPerNight = 100
    trip.stops = [
        Stop(name: "Home", coordinate: atlanta, kind: .start),
        Stop(name: "Quebec City", coordinate: quebec, kind: .waypoint, dwellMinutes: 60),
        Stop(name: "Home", coordinate: atlanta, kind: .destination),
    ]
    trip.legs = [leg(atlanta, quebec, hours: 20 + 16.0 / 60, miles: 1349), leg(quebec, atlanta, hours: 20 + 38.0 / 60, miles: 1350)]

    var it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].roadNights == 2 && it.rows[1].day == 3, "20 h at 7 h a day takes three days: nights \(it.rows[1].roadNights), day \(it.rows[1].day)")
    check(day(it.rows[1].arrive!) == "12/26" && Fmt.time(it.rows[1].arrive!, calendar: utc) == "2:16 PM", "arrives Dec 26 at 2:16 PM, got \(day(it.rows[1].arrive!)) \(Fmt.time(it.rows[1].arrive!, calendar: utc))")
    check(it.longDays.isEmpty, "no day is over the limit once the drive is split")
    check(close(it.day(1)!.driveSeconds, 7 * 3600, within: 1) && close(it.day(2)!.driveSeconds, 7 * 3600, within: 1) && close(it.day(3)!.driveSeconds, 6 * 3600 + 16 * 60, within: 1), "driving per day: 7, 7, 6 h 16")
    check(close(it.days.reduce(0) { $0 + $1.meters }, it.totalMeters, within: 1) && close(it.totalSeconds, (40 + 54.0 / 60) * 3600, within: 1), "split days add up to the whole trip")
    check(it.rows[2].roadNights == 3 && day(it.rows[2].arrive!) == "12/29", "the way back sleeps first, then two more nights: \(it.rows[2].roadNights), \(day(it.rows[2].arrive!))")
    check(it.roadNights == 5 && it.nights == 5 && it.dayCount == 6, "five nights on the road, six days: \(it.roadNights), \(it.dayCount)")
    check(CostBreakdown.compute(trip, itinerary: it).lodging == 500, "nights on the road are in the budget")
    check(it.rows.map(\.startsDay) == [true, true, true], "each stop is on its own day")

    // Arrive home by Jan 2, 10:50 PM: the spare days are spent in Quebec City.
    trip.stops[2].arriveBy = utc.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 22, minute: 50))!
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].nights == 5 && it.rows[1].heldNights == 5 && it.rows[1].heldFor == 2, "five nights in Quebec City, got \(it.rows[1].nights)")
    check(day(it.rows[1].arrive!) == "12/26" && day(it.rows[1].depart!) == "12/31" && Fmt.time(it.rows[1].depart!, calendar: utc) == "8:00 AM", "leaves Quebec City Dec 31 at 8:00")
    check(day(it.rows[2].arrive!) == "1/2" && Fmt.time(it.rows[2].arrive!, calendar: utc) == "2:38 PM", "home Jan 2 at 2:38 PM, got \(day(it.rows[2].arrive!)) \(Fmt.time(it.rows[2].arrive!, calendar: utc))")
    check(it.rows[2].lateBy == 0 && close(it.rows[2].earlyBy, (8 * 60 + 12) * 60, within: 1), "8 h 12 min to spare")
    check(it.rows[2].roadNights == 2 && it.nights == 9 && it.dayCount == 10, "nine nights, ten days: \(it.nights), \(it.dayCount)")
    check(trip.stops[1].nights == 0, "the trip itself is not changed")

    // A tighter target: four nights would get home late, so three.
    trip.stops[2].arriveBy = utc.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))!
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].nights == 3 && day(it.rows[2].arrive!) == "12/31" && it.rows[2].lateBy == 0, "never holds so long that you are late: nights \(it.rows[1].nights), home \(day(it.rows[2].arrive!))")

    // A target that cannot be met is reported, with nothing held.
    trip.stops[2].arriveBy = utc.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 12))!
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].heldNights == 0 && it.rows[2].lateBy > 86_400, "a missed target is late, not held")

    // Nights the traveler already planned are kept and added to.
    trip.stops[1].nights = 2
    trip.stops[2].arriveBy = utc.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 22, minute: 50))!
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].nights == 5 && it.rows[1].heldNights == 3 && day(it.rows[2].arrive!) == "1/2", "planned nights plus held nights: \(it.rows[1].nights) = 2 + \(it.rows[1].heldNights)")

    // A fixed leave time is the traveler's own decision; nothing is held.
    trip.stops[1].nights = 0
    trip.stops[1].departAt = utc.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9))!
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].heldNights == 0 && it.rows[1].nights == 2 && day(it.rows[2].arrive!) == "12/30" && it.rows[2].earlyBy > 86_400, "a fixed leave time wins over holding")
    trip.stops[1].departAt = nil

    // Spare days never go to a gas stop.
    trip.stops[1].kind = .fuel
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].heldNights == 0 && it.rows[2].earlyBy > 86_400, "no nights at a fuel stop")
    trip.stops[1].kind = .waypoint

    // With hotels placed on the way home, the spare days still go to Quebec City.
    var placed = trip
    let mid = Coordinate(lat: 40.0, lon: -77.0)
    placed.stops.insert(Stop(name: "Hotel A", coordinate: mid, kind: .lodging, nights: 1), at: 2)
    placed.stops.insert(Stop(name: "Hotel B", coordinate: mid, kind: .lodging, nights: 1), at: 3)
    placed.legs = [trip.legs[0], leg(quebec, mid, hours: 7, miles: 450), leg(mid, mid, hours: 7, miles: 450), leg(mid, atlanta, hours: 6 + 38.0 / 60, miles: 450)]
    it = ItineraryBuilder.build(placed, calendar: utc)
    check(it.rows[1].heldNights == 5 && it.rows[2].heldNights == 0 && it.rows[3].heldNights == 0 && day(it.rows[4].arrive!) == "1/2" && it.roadNights == 2,
          "spare days go to the place, not the roadside hotel: QC \(it.rows[1].heldNights), home \(day(it.rows[4].arrive!))")

    // A modest overrun is a warning, not a night.
    var short = trip
    short.stops[2].arriveBy = nil
    short.legs = [leg(atlanta, quebec, hours: 8.5, miles: 500), leg(quebec, atlanta, hours: 1, miles: 60)]
    short.stops[1].nights = 1
    it = ItineraryBuilder.build(short, calendar: utc)
    check(it.rows[1].roadNights == 0 && it.rows[1].day == 1 && it.longDays.count == 1, "8.5 h on a 7 h limit is one long day")
    short.legs[0] = leg(atlanta, quebec, hours: 9.5, miles: 560)
    it = ItineraryBuilder.build(short, calendar: utc)
    check(it.rows[1].roadNights == 1 && it.rows[1].day == 2 && it.longDays.isEmpty, "9.5 h is split")

    // Driving past midnight lands on the next date.
    var late = short
    late.settings.maxDriveHoursPerDay = 14
    late.stops[0].departAt = utc.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 18))!
    late.legs[0] = leg(atlanta, quebec, hours: 8, miles: 480)
    it = ItineraryBuilder.build(late, calendar: utc)
    check(it.rows[1].day == 2 && day(it.day(2)!.date) == "12/25" && it.rows[1].startsDay, "a 2 AM arrival is on the next day")

    // Smart plan still finds the places to sleep.
    let nights = SmartPlanner.suggestions(for: trip, calendar: utc).filter { $0.kind == .overnight }
    check(nights.count == 4, "smart plan suggests the four road nights, got \(nights.count)")
}

// MARK: Message for people without the app

do {
    var trip = SampleTrips.blueRidge(startDate: date(2027, 3, 6))
    trip.stops[2].phone = "(540) 555-0100"
    trip.stops.insert(Stop(name: "Via I-81", coordinate: Coordinate(lat: 36.5, lon: -81.0), kind: .via), at: 2)
    trip = routed(trip)
    let both = Export.message(trip, calendar: utc)
    check(both.hasPrefix("Blue Ridge to DC\n") && both.contains("DAY 1 · ") && both.contains("1. Atlanta · leave 8:00 AM"), "message starts with the trip and day one")
    check(both.contains("Big Meadows, Skyline Drive, VA") && both.contains("(540) 555-0100"), "addresses and phone numbers are in the message")
    check(both.contains("Apple Maps: https://maps.apple.com/?ll=35.59510,-82.55150&q=Asheville"), "Apple Maps pin for a stop")
    check(both.contains("Google Maps: https://www.google.com/maps/search/?api=1&query=35.59510,-82.55150"), "Google Maps pin for a stop")
    check(!both.contains("Via I-81") && both.contains("5. Washington, DC"), "shaping points are not listed and numbering skips them")
    check(both.contains("Whole route in Google Maps:\nhttps://www.google.com/maps/dir/?api=1&origin=33.74900,-84.38800&destination=38.90720,-77.03690&travelmode=driving&waypoints=") && both.contains("36.50000,-81.00000"), "the route link still goes through the shaping point")
    check(!both.contains("Budget"), "no budget unless asked")
    let apple = Export.message(trip, links: .apple, includeBudget: true, calendar: utc)
    check(!apple.contains("google.com") && apple.contains("https://maps.apple.com/") && !apple.contains("Apple Maps: ") && apple.contains("Budget: about $"), "Apple-only message, with budget")
    let google = Export.message(trip, links: .google, calendar: utc)
    check(!google.contains("maps.apple.com") && google.contains("maps/search/") && google.contains("Whole route"), "Google-only message")
    check(both.split(separator: "\n").filter { $0.contains("https://") }.allSatisfy { !$0.contains(" https") || $0.contains(": https") }, "every link is on a line a phone can tap")

    // A name with spaces and symbols still makes a valid link.
    let odd = Stop(name: "Café & Bar #2", coordinate: atlanta, kind: .food)
    let link = Export.appleMapsURL(odd)!.absoluteString
    check(!link.contains(" ") && !link.contains("#") && URL(string: link) != nil, "odd names are escaped: \(link)")

    // Long trips: every stop is in some route link, in order, none dropped.
    var long = Trip(name: "Long", startDate: date(2027, 3, 6))
    long.stops = (0..<25).map { Stop(name: "S\($0)", coordinate: Coordinate(lat: 30 + Double($0) * 0.5, lon: -84), kind: .waypoint) }
    let parts = Export.googleRouteURLs(long).map(\.absoluteString)
    check(parts.count == 3, "25 stops need three links, got \(parts.count)")
    check((0..<25).allSatisfy { i in parts.contains { $0.contains(String(format: "%.5f,-84.00000", 30 + Double(i) * 0.5)) } }, "no stop is left out of the route links")
    check(parts[0].contains("destination=35.00000") && parts[1].contains("origin=35.00000") && parts[1].contains("destination=40.00000") && parts[2].contains("origin=40.00000"), "each link starts where the last ended")
    check(parts.allSatisfy { ($0.components(separatedBy: "%7C").count - 1) <= 8 }, "at most nine stops between the ends of a link")
    check(Export.message(long, calendar: utc).contains("Route part 1 of 3 in Google Maps:"), "long trips name their parts")
    check(Export.googleRouteURLs(Trip(name: "One", startDate: date(2027, 3, 6))).isEmpty, "no route link without two stops")
}

// MARK: Itinerary

do {
    var trip = Trip(name: "North", startDate: date(2027, 3, 6))
    trip.settings.departMinutes = 8 * 60
    trip.settings.maxDriveHoursPerDay = 5
    trip.stops = [
        Stop(name: "Atlanta", coordinate: atlanta, kind: .start),
        Stop(name: "Nashville", coordinate: nashville, kind: .waypoint, dwellMinutes: 60),
        Stop(name: "Louisville", coordinate: louisville, kind: .lodging, nights: 1),
        Stop(name: "Chicago", coordinate: chicago, kind: .destination, nights: 2),
    ]
    trip = routed(trip)
    let it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows.count == 4, "one row per stop")
    check(it.rows.map(\.day) == [1, 1, 1, 2], "days: \(it.rows.map(\.day))")
    check(it.rows.map(\.startsDay) == [true, false, false, true], "day headers: \(it.rows.map(\.startsDay))")
    check(it.dayCount == 4, "1 night en route + 2 at the end = 4 days, got \(it.dayCount)")
    check(it.nights == 3, "three nights")
    check(Fmt.time(it.rows[0].depart!, calendar: utc) == "8:00 AM", "leaves at 8:00, got \(Fmt.time(it.rows[0].depart!, calendar: utc))")
    let l1 = trip.legInto(1)!.seconds
    check(close(it.rows[1].arrive!.timeIntervalSince(it.rows[0].depart!), l1, within: 1), "arrival = departure + drive")
    check(close(it.rows[1].depart!.timeIntervalSince(it.rows[1].arrive!), 3600, within: 1), "one hour stop")
    check(Fmt.time(it.rows[2].depart!, calendar: utc) == "8:00 AM", "leaves the hotel at 8:00 next morning")
    check(utc.component(.day, from: it.rows[2].depart!) == 7, "next morning is the 7th")
    check(it.rows[3].depart == nil && it.rows[0].arrive == nil, "no arrival at the start, no departure from the end")
    check(close(it.totalMeters, trip.legs.reduce(0) { $0 + $1.meters }, within: 1), "total distance")
    check(it.days.count == 4 && it.days[0].overLimit && !it.days[1].overLimit, "day 1 (6.1 h) is over the 5 h limit, day 2 (4.5 h) is not")
    check(it.days[2].driveSeconds == 0, "a rest day has no driving")
    check(it.missingLegs == 0 && !it.hasEstimates, "fully routed")

    var partial = trip
    partial.legs.removeLast()
    partial.legs[0].estimated = true
    let pit = ItineraryBuilder.build(partial, calendar: utc)
    check(pit.missingLegs == 1 && !pit.rows[3].routed && pit.hasEstimates, "missing and estimated legs are reported")

    check(ItineraryBuilder.build(Trip(name: "e", startDate: date(2027, 1, 1)), calendar: utc).rows.isEmpty, "empty trip is safe")
    var one = Trip(name: "o", startDate: date(2027, 1, 1))
    one.stops = [Stop(name: "A", coordinate: atlanta)]
    check(ItineraryBuilder.build(one, calendar: utc).dayCount == 1, "one-stop trip is one day")

    // MARK: Cost
    var costTrip = trip
    costTrip.settings.mpg = 25
    costTrip.settings.gasPrice = 3
    costTrip.settings.adults = 2
    costTrip.settings.kids = 3
    costTrip.settings.rooms = 2
    costTrip.settings.lodgingPerNight = 100
    costTrip.settings.foodPerPersonPerDay = 30
    costTrip.stops[1].cost = 50
    costTrip.stops[3].cost = 333 // explicit price for the 2-night stay
    costTrip.extras = [ExtraCost(label: "Parking", amount: 40)]
    let c = CostBreakdown.compute(costTrip, itinerary: it)
    let miles = Geo.miles(it.totalMeters)
    check(close(c.fuel, miles / 25 * 3, within: 0.01), "fuel = miles / mpg x price")
    check(c.lodging == 1 * 2 * 100 + 333, "lodging: nightly rate x rooms, or the typed price; got \(c.lodging)")
    check(c.food == 5 * 4 * 30, "food: 5 people x 4 days x $30")
    check(c.stops == 50 && c.extras == 40, "stop costs and extras")
    check(close(c.total, c.fuel + 533 + 600 + 50 + 40, within: 0.01), "total adds up")
    check(close(c.perPerson, c.total / 5, within: 0.01) && close(c.perDay, c.total / 4, within: 0.01), "per person and per day")
    var noMpg = costTrip
    noMpg.settings.mpg = 0
    check(CostBreakdown.compute(noMpg, itinerary: it).fuel == 0, "zero mpg does not divide by zero")
}

// MARK: Smart planner

do {
    // Atlanta to Quebec City in one go: about 1,060 straight-line miles, 17.7 h at 60 mph.
    var trip = Trip(name: "Long haul", startDate: date(2027, 3, 6))
    trip.settings.maxDriveHoursPerDay = 7
    trip.settings.breakEveryHours = 2.5
    trip.settings.tankRangeMiles = 380
    trip.settings.departMinutes = 8 * 60
    trip.settings.kids = 3
    trip.stops = [Stop(name: "Atlanta", coordinate: atlanta, kind: .start), Stop(name: "Quebec", coordinate: quebec, kind: .destination)]
    trip = routed(trip)
    let line = RouteLine(trip: trip)
    let sug = SmartPlanner.suggestions(for: trip)
    let kinds = sug.map(\.kind)
    let nights = sug.filter { $0.kind == .overnight }
    check(nights.count == 2, "17.7 h at 7 h/day needs two overnight stops, got \(nights.count)")
    check(kinds.filter { $0 == .lunch }.count == 3, "lunch on each of three days, got \(kinds.filter { $0 == .lunch }.count)")
    check(kinds.contains(.stretch), "has stretch breaks")
    check(sug.first { $0.kind == .stretch }?.searchKinds.first == .playground, "with kids, breaks look for playgrounds first")
    check(kinds.contains(.fuel), "has a fuel stop")
    check(zip(sug, sug.dropFirst()).allSatisfy { $0.routeMeters <= $1.routeMeters }, "suggestions run in route order")
    check(sug.allSatisfy { (line.nearest(to: $0.coordinate)?.offMeters ?? 9e9) < 200 }, "every suggestion sits on the route")
    check(sug.map(\.day).max() == 3, "three driving days")
    if let first = nights.first {
        let hours = line.totalSeconds * (first.routeMeters / line.totalMeters) / 3600
        check(close(hours, 7, within: 0.2), "first night falls after about 7 h of driving, got \(hours)")
    }
    if let lunch = sug.first(where: { $0.kind == .lunch }) {
        check((12 * 60..<12 * 60 + 10).contains(lunch.clockMinutes), "first lunch is right at noon, got \(Fmt.clock(lunch.clockMinutes))")
    }
    // No tank ever runs past its range.
    var lastFuel = 0.0
    var maxGap = 0.0
    for f in sug where f.kind == .fuel { maxGap = max(maxGap, Geo.miles(f.routeMeters - lastFuel)); lastFuel = f.routeMeters }
    maxGap = max(maxGap, Geo.miles(line.totalMeters - lastFuel))
    check(maxGap <= 380, "longest stretch between fills is within range, got \(maxGap) mi")

    // Once the suggested nights are added as stops, no more nights are suggested.
    var planned = trip
    for n in nights {
        let stop = Stop(name: "Hotel", coordinate: n.coordinate, kind: .lodging, nights: 1)
        planned.stops.insert(stop, at: Optimizer.insertionIndex(in: planned.stops, for: n.coordinate))
    }
    planned = routed(planned)
    check(planned.stops.map(\.name) == ["Atlanta", "Hotel", "Hotel", "Quebec"], "hotels insert in route order")
    let again = SmartPlanner.suggestions(for: planned)
    check(!again.contains { $0.kind == .overnight }, "no overnight suggestions once nights are planned")
    let pit = ItineraryBuilder.build(planned, calendar: utc)
    check(pit.dayCount == 3 && pit.longDays.isEmpty, "the planned trip is 3 days with no over-long day")

    // A short hop needs nothing.
    var short = Trip(name: "Short", startDate: date(2027, 3, 6))
    short.stops = [Stop(name: "A", coordinate: atlanta), Stop(name: "B", coordinate: Coordinate(lat: 34.2, lon: -84.4))]
    short = routed(short)
    check(SmartPlanner.suggestions(for: short).isEmpty, "a 30-mile hop gets no suggestions")

    // A food stop at lunchtime counts as lunch.
    var fed = Trip(name: "Fed", startDate: date(2027, 3, 6))
    fed.settings.departMinutes = 9 * 60
    fed.stops = [Stop(name: "A", coordinate: atlanta), Stop(name: "Lunch", coordinate: nashville, kind: .food, dwellMinutes: 45),
                 Stop(name: "L", coordinate: louisville)]
    fed = routed(fed)
    check(!SmartPlanner.suggestions(for: fed).contains { $0.kind == .lunch }, "no lunch suggested when a food stop lands at 12:30")
    fed.stops[1].kind = .waypoint
    check(SmartPlanner.suggestions(for: fed).contains { $0.kind == .lunch }, "lunch is suggested when that stop is not a food stop")

    // Unrouted trips do not crash.
    var bare = trip
    bare.legs = []
    check(SmartPlanner.suggestions(for: bare).isEmpty, "no legs, no suggestions")
    check(SmartPlanner.suggestions(for: trip, limit: 3).count == 3, "limit is respected")
}

// MARK: Optimizer

do {
    let a = Stop(name: "Atlanta", coordinate: atlanta), n = Stop(name: "Nashville", coordinate: nashville)
    let l = Stop(name: "Louisville", coordinate: louisville), c = Stop(name: "Chicago", coordinate: chicago)
    check(Optimizer.insertionIndex(in: [a, c], for: nashville) == 1, "insert between two stops")
    check(Optimizer.insertionIndex(in: [a, n, c], for: louisville) == 2, "Louisville goes after Nashville")
    check(Optimizer.insertionIndex(in: [a, l, c], for: nashville) == 1, "Nashville goes before Louisville")
    check(Optimizer.insertionIndex(in: [a], for: nashville) == 1, "second stop appends")
    check(Optimizer.insertionIndex(in: [], for: nashville) == 0, "first stop")
    check(Optimizer.insertionIndex(in: [a, n], for: quebec) == 1, "the destination stays last even for a far-off stop")

    let scrambled = [a, l, n, c]
    let opt = Optimizer.optimized(scrambled)
    check(opt.map(\.name) == ["Atlanta", "Nashville", "Louisville", "Chicago"], "optimizer untangles the order: \(opt.map(\.name))")
    check(Optimizer.optimized([a, n, l, c]).map(\.name) == ["Atlanta", "Nashville", "Louisville", "Chicago"], "an already good order is unchanged")
    check(Optimizer.optimized([a, n, c]).count == 3, "three stops pass through")

    // Ten stops scattered along a line, shuffled: the result is never longer, and the ends stay put.
    var many: [Stop] = (0..<10).map { Stop(name: "S\($0)", coordinate: Geo.interpolate(atlanta, quebec, Double($0) / 9)) }
    let ordered = many
    let middle = [many[5], many[2], many[8], many[1], many[6], many[3], many[7], many[4]]
    many = [many[0]] + middle + [many[9]]
    let fixed = Optimizer.optimized(many)
    check(fixed.first?.name == "S0" && fixed.last?.name == "S9", "ends stay fixed")
    check(fixed.map(\.name) == ordered.map(\.name), "ten shuffled stops come back in line: \(fixed.map(\.name))")
}

// MARK: Formatting and export

check(Fmt.duration(0) == "0 min" && Fmt.duration(59 * 60) == "59 min" && Fmt.duration(3600) == "1 h" && Fmt.duration(7500) == "2 h 5 min", "durations")
check(Fmt.shortDuration(7500) == "2h 05m" && Fmt.shortDuration(1800) == "30m", "short durations")
check(Fmt.miles(1609.344 * 128.4) == "128 mi" && Fmt.miles(1609.344 * 2.5) == "2.5 mi" && Fmt.miles(1609.344 * 3) == "3 mi", "miles: \(Fmt.miles(1609.344 * 2.5))")
check(Fmt.miles(1609.344 * 1234) == "1,234 mi", "miles with thousands")
check(Fmt.money(1239.6) == "$1,240" && Fmt.money(0) == "$0" && Fmt.money(1_000_000) == "$1,000,000" && Fmt.money(-25) == "-$25", "money")
check(Fmt.clock(0) == "12:00 AM" && Fmt.clock(725) == "12:05 PM" && Fmt.clock(1439) == "11:59 PM" && Fmt.clock(1500) == "1:00 AM", "clock")
check(Fmt.dayDate(date(2026, 12, 26), calendar: utc) == "Sat, Dec 26", "day and date: \(Fmt.dayDate(date(2026, 12, 26), calendar: utc))")
check(Fmt.plural(1, "night") == "1 night" && Fmt.plural(2, "night") == "2 nights", "plural")

do {
    let trip = routed(SampleTrips.blueRidge(startDate: date(2027, 3, 6)))
    let text = Export.text(trip, calendar: utc)
    check(text.hasPrefix("Blue Ridge to DC\n"), "export starts with the trip name")
    check(text.contains("DAY 1 · Sat, Mar 6") && text.contains("DAY 2 · Sun, Mar 7") && text.contains("DAY 3 · Mon, Mar 8"), "export has day headers")
    check(text.contains("Washington, DC (2 nights)") && text.contains("BUDGET"), "export has nights and budget")
    check(trip.routeSummary == "Atlanta → Washington, DC", "route summary")

    let url = Export.googleMapsURL(trip)!.absoluteString
    check(url.hasPrefix("https://www.google.com/maps/dir/?api=1&origin=33.749,-84.388&destination=38.9072,-77.0369"), "google url: \(url)")
    check(url.contains("waypoints=35.5951,-82.5515%7C37.271,-79.9414%7C38.518,-78.437"), "google waypoints are pipe-separated: \(url)")
    var long = trip
    long.stops = (0..<30).map { Stop(name: "S\($0)", coordinate: Geo.interpolate(atlanta, quebec, Double($0) / 29)) }
    let longURL = Export.googleMapsURL(long)!.absoluteString
    check(longURL.components(separatedBy: "%7C").count == 9, "google url is capped at 9 waypoints")
    var single = trip
    single.stops = [trip.stops[0]]
    check(Export.googleMapsURL(single) == nil, "no url for a one-stop trip")
    print(text)
}

// MARK: Commands

do {
    let stops = ["Atlanta", "Asheville", "Roanoke", "Shenandoah National Park", "Washington, DC"]
    func p(_ s: String) -> TripCommand { CommandParser.parse(s, stopNames: stops) }

    var c = p("Find me the nearest gas station that is along the highway and add it to the trip")
    check(c.action == .addCategory && c.kind == .fuel && c.anchor == .nearMe, "nearest gas along the highway: \(c)")
    c = p("add a coffee stop near Roanoke")
    check(c.action == .addCategory && c.kind == .coffee && c.anchor == .nearStop(2), "coffee near Roanoke: \(c)")
    c = p("I need a hotel around mile 300")
    check(c.action == .addCategory && c.kind == .lodging && c.anchor == .mile(300), "hotel at mile 300: \(c)")
    c = p("find lunch halfway")
    check(c.action == .addCategory && c.kind == .food && c.anchor == .halfway, "lunch halfway: \(c)")
    c = p("Add a playground")
    check(c.action == .addCategory && c.kind == .playground && c.anchor == .best, "a playground, anywhere: \(c)")
    c = p("where's the next rest area?")
    check(c.action == .addCategory && c.kind == .rest && c.anchor == .nearMe, "next rest area: \(c)")
    c = p("find an EV charger near me")
    check(c.kind == .charging && c.anchor == .nearMe, "EV charger is charging, not gas: \(c)")
    c = p("find parking")
    check(c.kind != .park, "parking is not a park: \(c)")
    c = p("find a hotel for the night near Shenandoah")
    check(c.action == .addCategory && c.kind == .lodging && c.anchor == .nearStop(3), "hotel for the night is a search, not a nights change: \(c)")

    c = p("find halal Indian restaurants near Roanoke")
    check(c.action == .addCategory && c.kind == .food && c.search == "halal indian restaurants" && c.anchor == .nearStop(2), "describing words are kept: \(c)")
    c = p("find a Shell gas station ahead")
    check(c.kind == .fuel && c.search == "shell gas", "brand with a category: '\(c.search)'")
    c = p("nearest vegan cafe")
    check(c.kind == .coffee && c.search == "vegan cafe" && c.anchor == .nearMe, "vegan cafe: \(c)")
    c = p("add a pet friendly hotel around mile 200")
    check(c.kind == .lodging && c.search == "pet friendly hotel" && c.anchor == .mile(200), "pet friendly hotel: \(c)")
    for plain in ["Find me the nearest gas station that is along the highway and add it to the trip", "add a coffee stop near Roanoke",
                  "I need a hotel around mile 300", "find lunch halfway", "where's the next rest area?", "find an EV charger near me",
                  "find a hotel for the night near Shenandoah", "Add a playground", "find a good place to eat"] {
        check(p(plain).search == "", "a plain category request has no extra search words: '\(plain)' gave '\(p(plain).search)'")
    }
    c = p("add Nashville")
    check(c.action == .addPlace && c.search == "nashville" && c.anchor == .best, "add a city: \(c)")
    c = p("Add Buc-ee's near Roanoke")
    check(c.action == .addPlace && c.search == "buc-ee's" && c.anchor == .nearStop(2), "brand near a stop: \(c)")
    c = p("stop at Natural Bridge and add it to the trip")
    check(c.action == .addPlace && c.search == "natural bridge", "strips filler: '\(c.search)'")
    c = p("find the closest Chick-fil-A")
    check(c.action == .addPlace && c.search == "chick-fil-a" && c.anchor == .nearMe, "closest brand: \(c)")

    c = p("remove Roanoke")
    check(c.action == .removeStop && c.stopIndex == 2, "remove by name: \(c)")
    c = p("delete the shenandoah stop")
    check(c.action == .removeStop && c.stopIndex == 3, "remove by a distinctive word: \(c)")
    c = p("stay two nights in Asheville")
    check(c.action == .setNights && c.stopIndex == 1 && c.nights == 2, "two nights: \(c)")
    c = p("make Roanoke an overnight stop")
    check(c.action == .setNights && c.stopIndex == 2 && c.nights == 1, "overnight: \(c)")
    c = p("stay 3 nights in washington")
    check(c.action == .setNights && c.stopIndex == 4 && c.nights == 3, "3 nights in DC: \(c)")

    check(p("optimize my stops").action == .optimize && p("reverse the route").action == .reverse && p("smart plan").action == .smartPlan, "whole-trip commands")
    check(p("").action == .unknown && p("??").action == .unknown, "nothing to do")
    c = p("remove Paris")
    check(c.action == .removeStop && c.stopIndex == nil, "removing a stop that is not on the trip names no stop: \(c)")
    check(p("what's the weather").action == .unknown && p("how far is it").action == .unknown, "questions are not turned into stops")
    check(p("Nashville").action == .unknown, "a bare name with no verb does nothing")
    check(CommandParser.matchStop(CommandParser.normalize("the park"), stopNames: stops) == nil, "generic words do not match a stop")

    // Model answers are checked and repaired against the keyword reading.
    let fb = p("find gas near me")
    var b = CommandParser.build(action: "add_category", kind: "fuel", search: "Shell", anchor: "near_me", stopName: "", number: "", stopNames: stops, fallback: fb)
    check(b.action == .addCategory && b.kind == .fuel && b.search == "Shell" && b.anchor == .nearMe, "model answer accepted: \(b)")
    b = CommandParser.build(action: "banana", kind: "", search: "", anchor: "", stopName: "", number: "", stopNames: stops, fallback: fb)
    check(b == fb, "nonsense action falls back")
    b = CommandParser.build(action: "add_category", kind: "", search: "", anchor: "best", stopName: "", number: "", stopNames: stops, fallback: fb)
    check(b.kind == .fuel, "missing kind is filled from the keyword reading")
    b = CommandParser.build(action: "set_nights", kind: "", search: "", anchor: "", stopName: "Asheville", number: "2", stopNames: stops, fallback: TripCommand())
    check(b.action == .setNights && b.stopIndex == 1 && b.nights == 2, "model nights: \(b)")
    b = CommandParser.build(action: "remove_stop", kind: "", search: "", anchor: "", stopName: "Paris", number: "", stopNames: stops, fallback: TripCommand())
    check(b.action == .unknown, "a stop that is not on the trip is not removed")
    b = CommandParser.build(action: "add_category", kind: "food", search: "", anchor: "mile", stopName: "", number: "120", stopNames: stops, fallback: TripCommand())
    check(b.anchor == .mile(120), "model mile: \(b)")
}

// MARK: Fixed leave and arrive-by times

do {
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour, minute: minute))!
    }
    var trip = Trip(name: "Timed", startDate: date(2027, 3, 6))
    trip.settings.departMinutes = 8 * 60
    trip.settings.rooms = 1
    trip.settings.lodgingPerNight = 100
    // These checks are about fixed times, so keep the whole drive in one day.
    trip.settings.maxDriveHoursPerDay = 14
    trip.stops = [
        Stop(name: "Atlanta", coordinate: atlanta, kind: .start),
        Stop(name: "Nashville", coordinate: nashville, kind: .waypoint, dwellMinutes: 30),
        Stop(name: "Louisville", coordinate: louisville, kind: .waypoint, dwellMinutes: 30),
        Stop(name: "Chicago", coordinate: chicago, kind: .destination),
    ]
    trip = routed(trip)
    let base = ItineraryBuilder.build(trip, calendar: utc)

    // Leave home at 6:15 instead of the default 8:00.
    trip.stops[0].departAt = at(6, 6, 15)
    var it = ItineraryBuilder.build(trip, calendar: utc)
    check(Fmt.time(it.rows[0].depart!, calendar: utc) == "6:15 AM", "the start's leave time starts the trip")
    check(close(it.rows[1].arrive!.timeIntervalSince(base.rows[1].arrive!), -105 * 60, within: 1), "everything after moves 1 h 45 min earlier")

    // A start on a different date moves the whole trip to that date.
    trip.stops[0].departAt = at(9, 7)
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(utc.component(.day, from: it.days[0].date) == 9 && it.dayCount == 1, "a start date on the first stop becomes day 1")
    trip.stops[0].departAt = at(6, 8)

    // Leave Nashville at a fixed time later the same day: a longer stop, no night.
    trip.stops[1].departAt = at(6, 14)
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(Fmt.time(it.rows[1].depart!, calendar: utc) == "2:00 PM" && it.rows[1].nights == 0 && it.rows[2].day == 1, "same-day leave time holds you there, no overnight")

    // Leave Nashville two mornings later: two nights, counted in days and lodging.
    trip.stops[1].departAt = at(8, 9, 30)
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].nights == 2 && it.nights == 2 && it.rows[2].day == 3 && it.dayCount == 3, "a leave time two days on means two nights: nights \(it.rows[1].nights), days \(it.dayCount)")
    check(Fmt.time(it.rows[1].depart!, calendar: utc) == "9:30 AM" && utc.component(.day, from: it.rows[1].depart!) == 8, "leaves at the fixed time")
    check(it.rows[2].startsDay, "the next stop starts a new day")
    check(CostBreakdown.compute(trip, itinerary: it).lodging == 200, "lodging counts the implied nights")
    check(!SmartPlanner.suggestions(for: trip, calendar: utc).contains { $0.kind == .lunch && $0.day == 1 && $0.clockMinutes > 13 * 60 }, "smart plan follows the fixed times")

    // A leave time before you can get there is flagged, not obeyed.
    trip.stops[1].departAt = at(6, 9)
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[1].leavesBeforeArrival && it.rows[1].depart! >= it.rows[1].arrive!, "impossible leave time is flagged")

    // Arrive-by: met or missed.
    trip.stops[1].departAt = nil
    trip.stops[3].arriveBy = at(6, 23)
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[3].lateBy == 0, "arriving before the target is fine")
    trip.stops[3].arriveBy = at(6, 12)
    it = ItineraryBuilder.build(trip, calendar: utc)
    check(it.rows[3].lateBy > 3600, "arriving after the target reports how late: \(Fmt.duration(it.rows[3].lateBy))")

    // Old saved stops (no time fields) still open; new ones round-trip.
    let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Roanoke","address":"Roanoke, VA","coordinate":{"lat":37.271,"lon":-79.9414},"kind":"waypoint","dwellMinutes":60,"nights":0,"cost":0,"notes":"","phone":"","website":""}"#
    let stop = try? JSONDecoder().decode(Stop.self, from: Data(old.utf8))
    check(stop != nil && stop?.departAt == nil && stop?.arriveBy == nil && stop?.dwellMinutes == 60, "stops saved by earlier builds still open")
    let back = try! JSONDecoder().decode(Stop.self, from: try! JSONEncoder().encode(trip.stops[3]))
    check(back == trip.stops[3], "fixed times are saved")
}

// MARK: Weather

do {
    // A real Open-Meteo answer (trimmed to three days), plus a null rain chance as far-out days have.
    let forecast = #"{"latitude":33.759865,"longitude":-84.39586,"utc_offset_seconds":-18000,"timezone":"America/New_York","daily_units":{"time":"iso8601","weather_code":"wmo code"},"daily":{"time":["2026-12-11","2026-12-12","2026-12-13","2026-12-14"],"weather_code":[3,3,51,95],"temperature_2m_max":[51.7,55.1,52.5,70.2],"temperature_2m_min":[39.0,35.1,47.2,50.0],"precipitation_probability_max":[4,1,85,null],"wind_speed_10m_max":[15.1,10.5,11.7,33.4]}}"#
    let days = Weather.parseForecast(Data(forecast.utf8))
    check(days.count == 4, "four forecast days, got \(days.count)")
    check(days[0].date == "2026-12-11" && days[0].code == 3 && days[0].high == 51.7 && days[0].low == 39.0 && days[0].rainChance == 4, "first day reads correctly: \(days.first.map { "\($0)" } ?? "")")
    check(days[3].rainChance == nil && days[3].wind == 33.4, "a missing rain chance stays unknown")
    check(Weather.parseForecast(Data("{}".utf8)).isEmpty && Weather.parseForecast(Data("nope".utf8)).isEmpty, "bad forecast data gives nothing")
    check(Weather.temps(days[0]) == "52° / 39°", "temps: \(Weather.temps(days[0]))")
    check(Weather.describe(3).label == "Cloudy" && Weather.describe(95).symbol == "cloud.bolt.rain.fill" && Weather.describe(1234).label == "Mixed", "codes become words")

    check(Weather.day(date(2026, 12, 13), in: days, calendar: utc)?.code == 51, "finds the forecast for the day you arrive")
    check(Weather.day(date(2027, 1, 20), in: days, calendar: utc) == nil, "no forecast beyond its range")
    check(Weather.dayKey(date(2026, 3, 6), calendar: utc) == "2026-03-06", "day keys are zero-padded")

    check(Weather.notes(days[2], kind: .park).contains { $0.contains("85% chance of rain") }, "rainy park day suggests a backup: \(Weather.notes(days[2], kind: .park))")
    check(Weather.notes(days[2], kind: .fuel).isEmpty, "drizzle does not matter at a gas stop")
    check(Weather.notes(days[3], kind: .lodging) == ["Thunderstorms expected", "Windy, up to 33 mph"], "storm and wind are flagged anywhere: \(Weather.notes(days[3], kind: .lodging))")
    let beach = DayWeather(date: "2027-06-01", code: 1, high: 82, low: 66, rainChance: 5, wind: 8)
    check(Weather.notes(beach, kind: .scenic) == ["Good day to be outside"], "a fine day says so: \(Weather.notes(beach, kind: .scenic))")
    let snow = DayWeather(date: "2026-12-26", code: 75, high: 28, low: 15, rainChance: 90, wind: 12)
    check(Weather.notes(snow, kind: .waypoint).first == "Heavy snow: check roads before you go", "heavy snow leads: \(Weather.notes(snow, kind: .waypoint))")
    let hot = DayWeather(date: "2027-07-04", code: 0, high: 99, low: 78, rainChance: 0, wind: 5)
    check(Weather.notes(hot, kind: .playground) == ["Very hot: go early and bring water"], "heat warning: \(Weather.notes(hot, kind: .playground))")

    // National Weather Service alerts.
    let alerts = #"{"type":"FeatureCollection","features":[{"id":"x1","type":"Feature","properties":{"id":"urn:1","areaDesc":"Fulton; DeKalb","status":"Actual","messageType":"Alert","severity":"Moderate","event":"Wind Advisory","headline":"Wind Advisory until 6 PM","instruction":"Secure outdoor objects.\nUse caution.","ends":"2026-12-11T18:00:00-05:00"}},{"id":"x2","type":"Feature","properties":{"id":"urn:2","areaDesc":"Fulton","status":"Actual","messageType":"Alert","severity":"Severe","event":"Winter Storm Warning","headline":"Winter Storm Warning","instruction":null,"ends":null,"expires":"2026-12-12T06:00:00-05:00"}},{"id":"x3","type":"Feature","properties":{"id":"urn:3","status":"Test","messageType":"Alert","severity":"Extreme","event":"Tornado Warning"}},{"id":"x4","type":"Feature","properties":{"id":"urn:4","status":"Actual","messageType":"Update","severity":"Moderate","event":"Wind Advisory","headline":"dup"}}],"title":"Current watches"}"#
    let list = Weather.parseAlerts(Data(alerts.utf8))
    check(list.map(\.event) == ["Winter Storm Warning", "Wind Advisory"], "alerts: serious first, tests and duplicates dropped: \(list.map(\.event))")
    check(list[0].isSerious && !list[1].isSerious && list[0].ends == "2026-12-12T06:00:00-05:00" && list[1].instruction == "Secure outdoor objects. Use caution.", "alert details read correctly")
    check(Weather.parseAlerts(Data(#"{"type":"FeatureCollection","features":[]}"#.utf8)).isEmpty && Weather.parseAlerts(Data("x".utf8)).isEmpty, "no alerts and bad data are both empty")

    let url = Weather.forecastURL(atlanta)!.absoluteString
    check(url.hasPrefix("https://api.open-meteo.com/v1/forecast?latitude=33.7490&longitude=-84.3880&daily=weather_code,temperature_2m_max") && url.contains("temperature_unit=fahrenheit") && url.contains("forecast_days=16"), "forecast url: \(url)")
    check(Weather.alertsURL(atlanta)!.absoluteString == "https://api.weather.gov/alerts/active?point=33.7490,-84.3880", "alerts url")
    check(Weather.cacheKey(atlanta) == Weather.cacheKey(Coordinate(lat: 33.71, lon: -84.42)) && Weather.cacheKey(atlanta) != Weather.cacheKey(nashville), "nearby stops share a forecast")
}

// MARK: Older saved data

do {
    // A leg exactly as build 1 saved it, before route names and picked routes existed.
    let old = #"{"from":{"lat":33.749,"lon":-84.388},"to":{"lat":36.1627,"lon":-86.7816},"meters":400000,"seconds":14000,"path":[{"lat":33.749,"lon":-84.388},{"lat":36.1627,"lon":-86.7816}],"estimated":false}"#
    let leg = try? JSONDecoder().decode(Leg.self, from: Data(old.utf8))
    check(leg != nil && leg?.name == "" && leg?.picked == false && leg?.meters == 400000, "legs saved by the first build still open")
    var newer = leg!
    newer.name = "I-75 N"
    newer.picked = true
    let back = try! JSONDecoder().decode(Leg.self, from: try! JSONEncoder().encode(newer))
    check(back == newer, "route name and choice are saved")
    check(StopKind.via.defaultDwellMinutes == 0 && !StopKind.via.isPositional && !StopKind.explorable.contains(.via), "a route-through point is not a real stop")
}

// MARK: Sharing a trip

do {
    var trip = routed(SampleTrips.blueRidge(startDate: date(2027, 3, 6)))
    trip.extras = [ExtraCost(label: "Parking", amount: 40)]
    trip.stops[2].notes = "Try the market"
    let data = TripShare.encode(trip)!
    let copy = TripShare.decode(data)!
    check(copy.id != trip.id, "an imported trip gets its own id")
    check(zip(copy.stops, trip.stops).allSatisfy { $0.id != $1.id && $0.name == $1.name && $0.coordinate == $1.coordinate && $0.nights == $1.nights },
          "stops arrive intact with fresh ids")
    check(copy.stops[2].notes == "Try the market" && copy.extras.first?.amount == 40 && copy.settings == trip.settings, "notes, costs and settings travel too")
    check((1..<copy.stops.count).allSatisfy { copy.legInto($0) != nil }, "the route comes with the file, so it opens without a connection")
    check(close(ItineraryBuilder.build(copy, calendar: utc).totalMeters, ItineraryBuilder.build(trip, calendar: utc).totalMeters, within: 1), "same distance on both phones")
    check(TripShare.decode(Data("hello".utf8)) == nil, "a random file is refused")
    check(TripShare.decode(try! JSONEncoder().encode([trip])) == nil, "a file in another shape is refused")
    var named = trip
    named.name = "Mom's / Dad's: trip?"
    check(TripShare.fileName(for: named) == "Moms  Dads trip.mileway", "file names are made safe: \(TripShare.fileName(for: named))")
    named.name = "///"
    check(TripShare.fileName(for: named) == "Trip.mileway", "empty names get a default")
}

// MARK: Timeout

let sem = DispatchSemaphore(value: 0)
Task {
    let fast: Int? = await withTimeout(seconds: 2) { 7 }
    check(fast == 7, "a fast operation returns its value")
    let started = Date()
    let slow: Int? = await withTimeout(seconds: 0.3) {
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        return 9
    }
    check(slow == nil && Date().timeIntervalSince(started) < 2, "a slow operation gives up after the timeout")
    sem.signal()
}
sem.wait()

print("\n\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)
