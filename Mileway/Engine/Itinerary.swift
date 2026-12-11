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
    var nights: Int = 0
    var dayCount: Int = 1
    var missingLegs: Int = 0
    var hasEstimates: Bool = false
    var endDate: Date?

    func day(_ number: Int) -> DaySummary? { days.first { $0.day == number } }
    var longDays: [DaySummary] { days.filter(\.overLimit) }
}

enum ItineraryBuilder {
    static func build(_ trip: Trip, calendar: Calendar = .current) -> Itinerary {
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

        var day = 1
        var clock = trip.stops[0].departAt ?? departure(1)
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
                    clock = clock.addingTimeInterval(leg.seconds)
                    var d = perDay[day] ?? (0, 0)
                    d.seconds += leg.seconds
                    d.meters += leg.meters
                    perDay[day] = d
                    it.totalSeconds += leg.seconds
                    it.totalMeters += leg.meters
                } else {
                    row.routed = false
                    it.missingLegs += 1
                }
                row.arrive = clock
            }
            row.startsDay = i == 0 || it.rows[i - 1].day != day

            if i > 0, let target = stop.arriveBy, row.routed, clock > target.addingTimeInterval(60) {
                row.lateBy = clock.timeIntervalSince(target)
            }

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
                }
            } else if stop.nights > 0 {
                row.nights = stop.nights
                it.nights += stop.nights
                day += stop.nights
                clock = max(clock, departure(day))
            } else if i > 0 {
                clock = clock.addingTimeInterval(Double(max(0, stop.dwellMinutes)) * 60)
            }
            if i < lastIndex { row.depart = clock }
            it.rows.append(row)
        }

        it.dayCount = day
        it.endDate = it.rows.last?.arrive
        let limit = s.maxDriveHoursPerDay * 3600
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
        c.extras = trip.extras.reduce(0) { $0 + $1.amount }
        return c
    }
}
