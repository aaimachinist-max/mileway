import Foundation

struct ItineraryRow: Identifiable, Sendable {
    /// Same as the stop's id.
    var id: UUID
    var index: Int
    /// 1-based day on which this stop is reached.
    var day: Int
    var arrive: Date?
    var depart: Date?
    /// Drive from the previous stop.
    var driveSeconds: Double
    var driveMeters: Double
    /// False while the leg into this stop has not been routed yet.
    var routed: Bool
    var estimated: Bool
    /// True for the first stop listed under a day header.
    var startsDay: Bool
    /// Nights actually spent here: the stop's own count, or what a fixed leave time implies.
    var nights: Int = 0
    /// Seconds past the traveler's arrive-by time, when it will be missed.
    var lateBy: Double = 0
    /// True when the fixed leave time is earlier than the plan can get there.
    var leavesBeforeArrival: Bool = false
    /// Nights on the road during the drive into this stop that have no place yet.
    var roadNights: Int = 0
    /// Nights added here so a later arrive-by time is met on its day, and the stop they are for.
    var heldNights: Int = 0
    var heldFor: Int? = nil
    /// Seconds ahead of the traveler's arrive-by time.
    var earlyBy: Double = 0
}

struct DaySummary: Identifiable, Sendable {
    var id: Int { day }
    var day: Int
    var date: Date
    var driveSeconds: Double
    var meters: Double
    var overLimit: Bool
}

struct Itinerary: Sendable {
    var rows: [ItineraryRow] = []
    var days: [DaySummary] = []
    var totalMeters: Double = 0
    var totalSeconds: Double = 0
    /// All nights away, including those on the road with no place picked.
    var nights: Int = 0
    var roadNights: Int = 0
    var dayCount: Int = 1
    var missingLegs: Int = 0
    var hasEstimates: Bool = false
    var endDate: Date?

    func day(_ number: Int) -> DaySummary? { days.first { $0.day == number } }
    var longDays: [DaySummary] { days.filter(\.overLimit) }
}

enum ItineraryBuilder {
    /// A day may run this far past the daily driving limit before the plan
    /// assumes a night on the road. Shorter overruns only get a warning.
    static let overrunSeconds = 2.0 * 3600

    /// Places you travel to, where spare days are well spent.
    private static func isPlace(_ kind: StopKind) -> Bool {
        switch kind {
        case .waypoint, .attraction, .park, .scenic, .destination: return true
        default: return false
        }
    }

    static func build(_ trip: Trip, calendar: Calendar = .current) -> Itinerary {
        var holds: [Int: (nights: Int, target: Int)] = [:]
        var it = pass(trip, holds: holds, calendar: calendar)
        guard trip.stops.count > 2 else { return it }

        // An arrive-by time that the plan beats by a day or more: spend the
        // spare days at the last place you visit before it.
        for i in 2..<trip.stops.count {
            guard let target = trip.stops[i].arriveBy, it.rows[i].routed, let arrive = it.rows[i].arrive,
                  target.timeIntervalSince(arrive) >= 86_400 else { continue }
            // A fixed leave time locks everything up to it, and an earlier
            // arrive-by time must not be pushed back.
            let locked = (1..<i).last { trip.stops[$0].departAt != nil } ?? 0
            let earlier = (1..<i).last { trip.stops[$0].arriveBy != nil } ?? 1
            let open = (1..<i).filter { $0 > locked && $0 >= earlier }
            // A place you are visiting first; a hotel on the way only if there is nothing else.
            guard let holder = open.last(where: { isPlace(trip.stops[$0].kind) })
                    ?? open.last(where: { trip.stops[$0].kind == .lodging }) else { continue }

            var k = Int(target.timeIntervalSince(arrive) / 86_400) + 1
            var best: Itinerary?
            while k > 0 {
                var trial = holds
                trial[holder] = (k + (holds[holder]?.nights ?? 0), i)
                let candidate = pass(trip, holds: trial, calendar: calendar)
                if let a = candidate.rows[i].arrive, a <= target.addingTimeInterval(60) {
                    holds = trial
                    best = candidate
                    break
                }
                k -= 1
            }
            if let best { it = best }
        }
        return it
    }

    private static func pass(_ trip: Trip, holds: [Int: (nights: Int, target: Int)], calendar: Calendar) -> Itinerary {
        var it = Itinerary()
        guard !trip.stops.isEmpty else { return it }
        let s = trip.settings
        // A fixed leave time on the first stop is when the trip starts.
        let tripStart = trip.stops[0].departAt ?? trip.startDate
        let dayZero = calendar.startOfDay(for: tripStart)

        func dayStart(_ day: Int) -> Date {
            calendar.date(byAdding: .day, value: day - 1, to: dayZero) ?? dayZero.addingTimeInterval(Double(day - 1) * 86_400)
        }
        func departure(_ day: Int) -> Date {
            dayStart(day).addingTimeInterval(Double(s.departMinutes) * 60)
        }
        func dayNumber(_ date: Date) -> Int {
            (calendar.dateComponents([.day], from: dayZero, to: calendar.startOfDay(for: date)).day ?? 0) + 1
        }

        let limit = max(1, s.maxDriveHoursPerDay) * 3600
        var day = 1
        var clock = trip.stops[0].departAt ?? departure(1)
        /// Driving since the last night's sleep.
        var drivenToday = 0.0
        var perDay: [Int: (seconds: Double, meters: Double)] = [:]
        let lastIndex = trip.stops.count - 1

        for (i, stop) in trip.stops.enumerated() {
            var row = ItineraryRow(id: stop.id, index: i, day: day, arrive: nil, depart: nil,
                                   driveSeconds: 0, driveMeters: 0, routed: true, estimated: false,
                                   startsDay: false)
            if i > 0 {
                if let leg = trip.legInto(i) {
                    row.driveSeconds = leg.seconds
                    row.driveMeters = leg.meters
                    row.estimated = leg.estimated
                    if leg.estimated { it.hasEstimates = true }
                    it.totalSeconds += leg.seconds
                    it.totalMeters += leg.meters

                    let metersPerSecond = leg.seconds > 0 ? leg.meters / leg.seconds : 0
                    func drive(_ seconds: Double) {
                        guard seconds > 0 else { return }
                        clock = clock.addingTimeInterval(seconds)
                        drivenToday += seconds
                        var d = perDay[day] ?? (0, 0)
                        d.seconds += seconds
                        d.meters += seconds * metersPerSecond
                        perDay[day] = d
                    }
                    // Nobody drives twenty hours in a day: once the day would run
                    // well past the limit, sleep on the way and carry on tomorrow.
                    var remaining = leg.seconds
                    while drivenToday + remaining > limit + overrunSeconds {
                        // With under an hour left in the day, sleep where you are.
                        let left = max(0, limit - drivenToday)
                        let chunk = left < 3600 && drivenToday > 0 ? 0 : min(remaining, left)
                        drive(chunk)
                        remaining -= chunk
                        row.roadNights += 1
                        day = max(day, dayNumber(clock)) + 1
                        clock = departure(day)
                        drivenToday = 0
                    }
                    drive(remaining)
                } else {
                    row.routed = false
                    it.missingLegs += 1
                }
                row.arrive = clock
                // Driving past midnight lands on the next calendar day.
                day = max(day, dayNumber(clock))
                row.day = day
            }
            row.startsDay = i == 0 || it.rows[i - 1].day != day
            it.roadNights += row.roadNights
            it.nights += row.roadNights

            if i > 0, let target = stop.arriveBy, row.routed {
                if clock > target.addingTimeInterval(60) {
                    row.lateBy = clock.timeIntervalSince(target)
                } else {
                    row.earlyBy = max(0, target.timeIntervalSince(clock))
                }
            }

            let held = holds[i]?.nights ?? 0
            if i > 0, i < lastIndex, let leave = stop.departAt {
                // Fixed leave time: stay until then, however long that is.
                if leave < clock.addingTimeInterval(-60) {
                    row.leavesBeforeArrival = true
                } else {
                    let nightsHere = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: clock), to: calendar.startOfDay(for: leave)).day ?? 0)
                    row.nights = nightsHere
                    it.nights += nightsHere
                    day += nightsHere
                    clock = leave
                    if nightsHere > 0 { drivenToday = 0 }
                }
            } else if stop.nights + held > 0 {
                row.nights = stop.nights + held
                row.heldNights = held
                row.heldFor = holds[i]?.target
                it.nights += row.nights
                day += row.nights
                clock = max(clock, departure(day))
                drivenToday = 0
            } else if i > 0 {
                clock = clock.addingTimeInterval(Double(max(0, stop.dwellMinutes)) * 60)
            }
            if i < lastIndex { row.depart = clock }
            it.rows.append(row)
        }

        it.dayCount = day
        it.endDate = it.rows.last?.arrive
        for d in 1...day {
            let v = perDay[d] ?? (0, 0)
            // A quarter-hour of slack so a 7 h 05 min day is not flagged.
            it.days.append(DaySummary(day: d, date: dayStart(d), driveSeconds: v.seconds, meters: v.meters,
                                      overLimit: v.seconds > limit + 900))
        }
        return it
    }
}

struct CostBreakdown: Sendable {
    var fuel: Double = 0
    var lodging: Double = 0
    var food: Double = 0
    var stops: Double = 0
    var extras: Double = 0
    var gallons: Double = 0
    var nights: Int = 0
    var days: Int = 1
    var people: Int = 1

    var total: Double { fuel + lodging + food + stops + extras }
    var perPerson: Double { total / Double(max(1, people)) }
    var perDay: Double { total / Double(max(1, days)) }

    static func compute(_ trip: Trip, itinerary: Itinerary) -> CostBreakdown {
        let s = trip.settings
        var c = CostBreakdown()
        c.people = s.people
        c.days = max(1, itinerary.dayCount)
        c.nights = itinerary.nights
        c.gallons = s.mpg > 0 ? Geo.miles(itinerary.totalMeters) / s.mpg : 0
        c.fuel = c.gallons * s.gasPrice
        c.food = Double(c.people * c.days) * s.foodPerPersonPerDay
        for (i, stop) in trip.stops.enumerated() {
            let nights = i < itinerary.rows.count ? itinerary.rows[i].nights : stop.nights
            if nights > 0 {
                // A price typed on the stop is the whole stay; otherwise use the nightly rate.
                c.lodging += stop.cost > 0 ? stop.cost : Double(nights * max(1, s.rooms)) * s.lodgingPerNight
            } else {
                c.stops += stop.cost
            }
        }
        // Nights on the road still need a bed, even before a place is picked.
        c.lodging += Double(itinerary.roadNights * max(1, s.rooms)) * s.lodgingPerNight
        c.extras = trip.extras.reduce(0) { $0 + $1.amount }
        return c
    }
}
