import Foundation

/// Plain string formatting with no locale surprises.
enum Fmt {
    static func duration(_ seconds: Double) -> String {
        let total = Int((max(0, seconds) / 60).rounded())
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m) min" }
        if m == 0 { return "\(h) h" }
        return "\(h) h \(m) min"
    }

    /// Short form for tight spaces: "2h 05m".
    static func shortDuration(_ seconds: Double) -> String {
        let total = Int((max(0, seconds) / 60).rounded())
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return m < 10 ? "\(h)h 0\(m)m" : "\(h)h \(m)m"
    }

    static func miles(_ meters: Double) -> String {
        let mi = Geo.miles(max(0, meters))
        if mi < 10 {
            let tenths = (mi * 10).rounded() / 10
            return tenths == tenths.rounded() ? "\(Int(tenths)) mi" : "\(tenths) mi"
        }
        return "\(grouped(Int(mi.rounded()))) mi"
    }

    static func grouped(_ n: Int) -> String {
        let digits = String(abs(n))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return n < 0 ? "-" + out : out
    }

    static func money(_ amount: Double) -> String {
        let rounded = Int(amount.rounded())
        return (rounded < 0 ? "-$" : "$") + grouped(abs(rounded))
    }

    /// "12:05 PM" from minutes after midnight (wraps past 24 h).
    static func clock(_ minutesOfDay: Int) -> String {
        let m = ((minutesOfDay % 1440) + 1440) % 1440
        let h24 = m / 60, min = m % 60
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        let mm = min < 10 ? "0\(min)" : "\(min)"
        return "\(h12):\(mm) \(h24 < 12 ? "AM" : "PM")"
    }

    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return clock((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "Sat, Dec 26"
    static func dayDate(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.weekday, .month, .day], from: date)
        let wd = weekdays[max(0, min(6, (c.weekday ?? 1) - 1))]
        let mo = months[max(0, min(11, (c.month ?? 1) - 1))]
        return "\(wd), \(mo) \(c.day ?? 1)"
    }

    /// "Dec 26"
    static func shortDate(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return "\(months[max(0, min(11, (c.month ?? 1) - 1))]) \(c.day ?? 1)"
    }

    static func plural(_ n: Int, _ word: String) -> String {
        n == 1 ? "1 \(word)" : "\(n) \(word)s"
    }
}
