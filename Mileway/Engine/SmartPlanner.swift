import Foundation

enum SuggestionKind: String, Sendable {
    case overnight, lunch, dinner, fuel, stretch
}

/// A point on the route where a stop would make the day better, before a
/// real place has been chosen for it.
struct Suggestion: Identifiable, Sendable {
    var id = UUID()
    var kind: SuggestionKind
    var coordinate: Coordinate
    var routeMeters: Double
    var day: Int
    var clockMinutes: Int
    var title: String
    var reason: String
    /// Kinds of place to look for, best first.
    var searchKinds: [StopKind]
    var dwellMinutes: Int
    var nights: Int
}

/// Drives the trip in five-minute steps and notes where people will be
/// hungry, tired, low on fuel, or done for the day.
enum SmartPlanner {
    static let lunchWindow = 12.0 * 60 ..< 14.5 * 60
    static let dinnerWindow = 18.0 * 60 ..< 20.5 * 60

    static func suggestions(for trip: Trip, limit: Int = 40, calendar: Calendar = .current) -> [Suggestion] {
        let n = trip.stops.count
        guard n >= 2 else { return [] }
        let s = trip.settings
        // The itinerary knows the real nights and leave times, including fixed ones.
        let rows = ItineraryBuilder.build(trip, calendar: calendar).rows
        func nightsAt(_ i: Int) -> Int { i < rows.count ? rows[i].nights : trip.stops[i].nights }
        func leaveMinutes(_ i: Int) -> Double? {
            guard trip.stops[i].departAt != nil, i < rows.count, let d = rows[i].depart else { return nil }
            let c = calendar.dateComponents([.hour, .minute], from: d)
            return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
        }
        let step = 300.0
        let maxDrive = max(1, s.maxDriveHoursPerDay) * 3600
        let breakEvery = max(0.5, s.breakEveryHours) * 3600
        let fuelAt = max(50, s.tankRangeMiles) * 0.8
        let fuelTopUp = max(50, s.tankRangeMiles) * 0.6

        // legSeconds[i] is the drive into stop i.
        var legSeconds = [Double](repeating: 0, count: n)
        for i in 1..<n { legSeconds[i] = trip.legInto(i)?.seconds ?? 0 }

        /// Driving left until the next overnight stop (or the end), from `elapsed` seconds into leg `i`.
        func remainingToday(_ i: Int, _ elapsed: Double) -> Double {
            var r = legSeconds[i] - elapsed
            var j = i
            while j < n - 1 && nightsAt(j) == 0 {
                j += 1
                r += legSeconds[j]
            }
            return r
        }

        /// Driving time until the next food stop reached today, if there is one.
        func driveToNextFood(_ i: Int, _ elapsed: Double) -> Double? {
            var r = legSeconds[i] - elapsed
            var j = i
            while true {
                if trip.stops[j].kind == .food { return r }
                if nightsAt(j) > 0 || j >= n - 1 { return nil }
                j += 1
                r += legSeconds[j]
            }
        }

        var out: [Suggestion] = []
        var day = 1
        var clock = leaveMinutes(0) ?? Double(s.departMinutes)
        var driveToday = 0.0
        var sinceBreak = 0.0
        var milesSinceFuel = 0.0
        var hadLunch = false
        var hadDinner = false
        var metersBefore = 0.0

        func timeOfDay() -> Double { clock.truncatingRemainder(dividingBy: 1440) }

        func fuelSuggestion(_ at: Coordinate, _ rm: Double, topUp: Bool) -> Suggestion {
            Suggestion(kind: .fuel, coordinate: at, routeMeters: rm, day: day, clockMinutes: Int(timeOfDay()),
                       title: topUp ? "Top up the tank" : "Fuel stop",
                       reason: topUp
                        ? "You're stopping anyway and have driven \(Int(milesSinceFuel)) mi on this tank"
                        : "About \(Int(milesSinceFuel)) mi since the last fill, near the comfortable limit of your \(Int(s.tankRangeMiles)) mi range",
                       searchKinds: [.fuel], dwellMinutes: 10, nights: 0)
        }

        for i in 1..<n {
            if let leg = trip.legInto(i) {
                let line = RouteLine(leg: leg)
                var e = 0.0
                var lastMeters = 0.0
                while e + step < leg.seconds {
                    e += step
                    let m = line.meters(atSeconds: e)
                    clock += step / 60
                    driveToday += step
                    sinceBreak += step
                    milesSinceFuel += Geo.miles(m - lastMeters)
                    lastMeters = m
                    if out.count >= limit { continue }
                    guard let here = line.point(atSeconds: e) else { continue }
                    let rm = metersBefore + m
                    let leftInLeg = leg.seconds - e
                    let leftToday = remainingToday(i, e)
                    let next = trip.stops[i]
                    let tod = timeOfDay()

                    if driveToday >= maxDrive && leftToday > 45 * 60 {
                        out.append(Suggestion(kind: .overnight, coordinate: here, routeMeters: rm, day: day,
                                              clockMinutes: Int(tod), title: "Stop for the night",
                                              reason: "\(Fmt.duration(driveToday)) of driving by \(Fmt.clock(Int(tod))), with \(Fmt.duration(leftToday)) still to go",
                                              searchKinds: [.lodging], dwellMinutes: 0, nights: 1))
                        day += 1
                        clock = Double(s.departMinutes)
                        driveToday = 0
                        sinceBreak = 0
                        hadLunch = false
                        hadDinner = false
                        continue
                    }

                    // A meal the traveler already planned within the next 75 minutes counts.
                    let foodNext = (driveToNextFood(i, e) ?? .greatestFiniteMagnitude) < 75 * 60
                    var stopped = false
                    if !hadLunch && lunchWindow.contains(tod) && !foodNext && leftToday > 30 * 60 {
                        out.append(Suggestion(kind: .lunch, coordinate: here, routeMeters: rm, day: day,
                                              clockMinutes: Int(tod), title: "Lunch stop",
                                              reason: "You'll be here around \(Fmt.clock(Int(tod))), \(Fmt.duration(driveToday)) into the day's drive",
                                              searchKinds: [.food], dwellMinutes: 45, nights: 0))
                        hadLunch = true
                        clock += 45
                        stopped = true
                    } else if !hadDinner && dinnerWindow.contains(tod) && !foodNext && leftToday > 30 * 60 {
                        out.append(Suggestion(kind: .dinner, coordinate: here, routeMeters: rm, day: day,
                                              clockMinutes: Int(tod), title: "Dinner stop",
                                              reason: "You'll be here around \(Fmt.clock(Int(tod))) with \(Fmt.duration(leftToday)) left to drive",
                                              searchKinds: [.food], dwellMinutes: 60, nights: 0))
                        hadDinner = true
                        clock += 60
                        stopped = true
                    } else if milesSinceFuel >= fuelAt && !(next.kind == .fuel && leftInLeg < 20 * 60) {
                        out.append(fuelSuggestion(here, rm, topUp: false))
                        milesSinceFuel = 0
                        clock += 10
                        sinceBreak = 0
                    } else if sinceBreak >= breakEvery && leftInLeg > 25 * 60 {
                        let withKids = s.kids > 0
                        out.append(Suggestion(kind: .stretch, coordinate: here, routeMeters: rm, day: day,
                                              clockMinutes: Int(tod),
                                              title: withKids ? "Stretch and play break" : "Stretch break",
                                              reason: "\(Fmt.duration(sinceBreak)) behind the wheel without a stop",
                                              searchKinds: withKids ? [.playground, .park, .rest] : [.rest, .park, .coffee],
                                              dwellMinutes: 20, nights: 0))
                        clock += 20
                        stopped = true
                    }
                    if stopped {
                        sinceBreak = 0
                        if milesSinceFuel >= fuelTopUp {
                            out.append(fuelSuggestion(here, rm, topUp: true))
                            milesSinceFuel = 0
                        }
                    }
                }
                // Finish the leg.
                let tail = max(0, leg.seconds - e)
                clock += tail / 60
                driveToday += tail
                sinceBreak += tail
                milesSinceFuel += Geo.miles(max(0, leg.meters - lastMeters))
                metersBefore += leg.meters
            }

            // Arrive at stop i.
            let stop = trip.stops[i]
            let tod = timeOfDay()
            if stop.kind == .fuel { milesSinceFuel = 0 }
            if stop.kind == .food {
                if (10.5 * 60 ..< 14.5 * 60).contains(tod) { hadLunch = true }
                if (16.5 * 60 ..< 20.5 * 60).contains(tod) { hadDinner = true }
            }
            if nightsAt(i) > 0 {
                day += nightsAt(i)
                clock = leaveMinutes(i) ?? Double(s.departMinutes)
                driveToday = 0
                sinceBreak = 0
                hadLunch = false
                hadDinner = false
            } else if let leave = leaveMinutes(i), i < n - 1 {
                // Same-day fixed leave time: a real pause if it is later than arrival.
                if leave - timeOfDay() >= 10 { sinceBreak = 0 }
                clock = max(clock, clock - timeOfDay() + leave)
            } else {
                clock += Double(max(0, stop.dwellMinutes))
                if stop.dwellMinutes >= 10 { sinceBreak = 0 }
            }
        }
        return out
    }
}

enum Optimizer {
    /// Where to put a new stop so it adds the least extra distance.
    /// The first and last stops stay where they are.
    static func insertionIndex(in stops: [Stop], for c: Coordinate) -> Int {
        guard stops.count >= 2 else { return stops.count }
        var best = stops.count - 1
        var bestAdded = Double.greatestFiniteMagnitude
        for i in 1..<stops.count {
            let a = stops[i - 1].coordinate, b = stops[i].coordinate
            let added = Geo.distance(a, c) + Geo.distance(c, b) - Geo.distance(a, b)
            if added < bestAdded { bestAdded = added; best = i }
        }
        return best
    }

    static func pathLength(_ stops: [Stop]) -> Double {
        Geo.length(stops.map(\.coordinate))
    }

    /// Reorder the middle stops to shorten the trip. Start and end are fixed.
    /// Uses straight-line distance: nearest neighbour, then 2-opt.
    static func optimized(_ stops: [Stop]) -> [Stop] {
        guard stops.count > 3 else { return stops }
        var remaining = Array(stops[1..<(stops.count - 1)])
        var order: [Stop] = [stops[0]]
        while !remaining.isEmpty {
            let from = order[order.count - 1].coordinate
            var bi = 0
            var bd = Double.greatestFiniteMagnitude
            for (i, s) in remaining.enumerated() {
                let d = Geo.distance(from, s.coordinate)
                if d < bd { bd = d; bi = i }
            }
            order.append(remaining.remove(at: bi))
        }
        order.append(stops[stops.count - 1])

        var improved = true
        var passes = 0
        while improved && passes < 50 {
            improved = false
            passes += 1
            for i in 1..<(order.count - 2) {
                for j in (i + 1)..<(order.count - 1) {
                    let a = order[i - 1].coordinate, b = order[i].coordinate
                    let c = order[j].coordinate, d = order[j + 1].coordinate
                    let before = Geo.distance(a, b) + Geo.distance(c, d)
                    let after = Geo.distance(a, c) + Geo.distance(b, d)
                    if after + 1 < before {
                        order[i...j].reverse()
                        improved = true
                    }
                }
            }
        }
        // Only worth changing the user's order for a real saving.
        return pathLength(order) < pathLength(stops) * 0.99 ? order : stops
    }
}
