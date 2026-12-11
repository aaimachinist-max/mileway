import Foundation

/// One day's forecast at a place.
struct DayWeather: Codable, Hashable, Sendable {
    /// Local calendar day at the place, "2026-12-25".
    var date: String
    /// WMO weather code.
    var code: Int
    var high: Double
    var low: Double
    /// Chance of rain or snow, percent. Nil when the forecast does not give one.
    var rainChance: Int?
    /// Strongest wind of the day, mph.
    var wind: Double
}

/// An official warning in force at a place (US National Weather Service).
struct WeatherAlert: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var event: String
    var severity: String
    var headline: String
    var area: String
    var instruction: String
    var ends: String

    var isSerious: Bool { severity == "Severe" || severity == "Extreme" }
}

struct PlaceWeather: Codable, Hashable, Sendable {
    var days: [DayWeather] = []
    var alerts: [WeatherAlert] = []
    var fetchedAt: Date = Date()
}

enum Weather {
    /// How far ahead the forecast reaches.
    static let forecastDays = 16

    static func forecastURL(_ c: Coordinate) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "api.open-meteo.com"
        comps.path = "/v1/forecast"
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", c.lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", c.lon)),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,wind_speed_10m_max"),
            URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
            URLQueryItem(name: "wind_speed_unit", value: "mph"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: String(forecastDays)),
        ]
        return comps.url
    }

    static func alertsURL(_ c: Coordinate) -> URL? {
        URL(string: "https://api.weather.gov/alerts/active?point=\(String(format: "%.4f", c.lat)),\(String(format: "%.4f", c.lon))")
    }

    // MARK: Reading the answers

    private struct ForecastBody: Decodable {
        struct Daily: Decodable {
            var time: [String]
            var weather_code: [Int?]?
            var temperature_2m_max: [Double?]?
            var temperature_2m_min: [Double?]?
            var precipitation_probability_max: [Double?]?
            var wind_speed_10m_max: [Double?]?
        }
        var daily: Daily
    }

    static func parseForecast(_ data: Data) -> [DayWeather] {
        guard let body = try? JSONDecoder().decode(ForecastBody.self, from: data) else { return [] }
        let d = body.daily
        var out: [DayWeather] = []
        for (i, day) in d.time.enumerated() {
            func value(_ list: [Double?]?) -> Double? {
                guard let list, i < list.count else { return nil }
                return list[i]
            }
            // A day without temperatures is not a usable forecast.
            guard let high = value(d.temperature_2m_max), let low = value(d.temperature_2m_min) else { continue }
            var code = 0
            if let codes = d.weather_code, i < codes.count, let c = codes[i] { code = c }
            out.append(DayWeather(date: day, code: code, high: high, low: low,
                                  rainChance: value(d.precipitation_probability_max).map { Int($0.rounded()) },
                                  wind: value(d.wind_speed_10m_max) ?? 0))
        }
        return out
    }

    private struct AlertsBody: Decodable {
        struct Feature: Decodable {
            struct Props: Decodable {
                var id: String?
                var event: String?
                var severity: String?
                var headline: String?
                var areaDesc: String?
                var instruction: String?
                var ends: String?
                var expires: String?
                var status: String?
                var messageType: String?
            }
            var properties: Props
        }
        var features: [Feature]
    }

    static func parseAlerts(_ data: Data) -> [WeatherAlert] {
        guard let body = try? JSONDecoder().decode(AlertsBody.self, from: data) else { return [] }
        var seen = Set<String>()
        var out: [WeatherAlert] = []
        for feature in body.features {
            let p = feature.properties
            guard let event = p.event, !event.isEmpty else { continue }
            // Skip test messages and cancellations.
            if let status = p.status, status != "Actual" { continue }
            if p.messageType == "Cancel" { continue }
            guard !seen.contains(event) else { continue }
            seen.insert(event)
            out.append(WeatherAlert(id: p.id ?? event, event: event, severity: p.severity ?? "Unknown",
                                    headline: p.headline ?? event, area: p.areaDesc ?? "",
                                    instruction: (p.instruction ?? "").replacingOccurrences(of: "\n", with: " "),
                                    ends: p.ends ?? p.expires ?? ""))
        }
        // Most serious first.
        let rank = ["Extreme": 0, "Severe": 1, "Moderate": 2, "Minor": 3]
        return out.sorted { (rank[$0.severity] ?? 4) < (rank[$1.severity] ?? 4) }
    }

    // MARK: Describing a day

    /// Plain words and an SF Symbol for a WMO weather code.
    static func describe(_ code: Int) -> (label: String, symbol: String) {
        switch code {
        case 0: return ("Clear", "sun.max.fill")
        case 1: return ("Mostly clear", "sun.max.fill")
        case 2: return ("Partly cloudy", "cloud.sun.fill")
        case 3: return ("Cloudy", "cloud.fill")
        case 45, 48: return ("Fog", "cloud.fog.fill")
        case 51, 53, 55: return ("Drizzle", "cloud.drizzle.fill")
        case 56, 57, 66, 67: return ("Freezing rain", "cloud.sleet.fill")
        case 61, 63: return ("Rain", "cloud.rain.fill")
        case 65: return ("Heavy rain", "cloud.heavyrain.fill")
        case 71, 73, 77: return ("Snow", "cloud.snow.fill")
        case 75: return ("Heavy snow", "cloud.snow.fill")
        case 80, 81: return ("Showers", "cloud.rain.fill")
        case 82: return ("Heavy showers", "cloud.heavyrain.fill")
        case 85, 86: return ("Snow showers", "cloud.snow.fill")
        case 95, 96, 99: return ("Thunderstorms", "cloud.bolt.rain.fill")
        default: return ("Mixed", "cloud.fill")
        }
    }

    static func isWintry(_ code: Int) -> Bool { [56, 57, 66, 67, 71, 73, 75, 77, 85, 86].contains(code) }
    static func isStormy(_ code: Int) -> Bool { [95, 96, 99].contains(code) }
    static func isWet(_ code: Int) -> Bool { (51...67).contains(code) || (80...82).contains(code) || isStormy(code) }

    /// The calendar day of `date` as the forecast spells it.
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func day(_ date: Date, in days: [DayWeather], calendar: Calendar = .current) -> DayWeather? {
        let key = dayKey(date, calendar: calendar)
        return days.first { $0.date == key }
    }

    /// "72° / 55°"
    static func temps(_ day: DayWeather) -> String {
        "\(Int(day.high.rounded()))° / \(Int(day.low.rounded()))°"
    }

    /// What a traveler should know about this day at this kind of stop, most
    /// important first. Empty when the day is unremarkable.
    static func notes(_ day: DayWeather, kind: StopKind) -> [String] {
        var out: [String] = []
        let outdoors: Set<StopKind> = [.park, .playground, .scenic, .attraction, .rest]
        let rain = day.rainChance ?? 0
        if isStormy(day.code) {
            out.append("Thunderstorms expected")
        } else if isWintry(day.code) {
            out.append(day.code == 75 ? "Heavy snow: check roads before you go" : "Snow or ice: allow extra drive time")
        } else if day.code == 65 || day.code == 82 {
            out.append("Heavy rain: slower driving")
        } else if day.code == 45 || day.code == 48 {
            out.append("Fog: slower driving")
        }
        if outdoors.contains(kind) {
            if rain >= 60 && !isWintry(day.code) {
                out.append("\(rain)% chance of rain: have an indoor backup")
            } else if rain <= 20 && day.high >= 60 && day.high <= 88 && !isWet(day.code) {
                out.append("Good day to be outside")
            }
            if day.high >= 95 { out.append("Very hot: go early and bring water") }
            if day.high <= 40 { out.append("Cold for outdoor time: \(Int(day.high.rounded()))° at best") }
        }
        if day.wind >= 30 { out.append("Windy, up to \(Int(day.wind.rounded())) mph") }
        if day.low <= 32 && !isWintry(day.code) && !outdoors.contains(kind) { out.append("Below freezing overnight") }
        return out
    }

    /// Stops close together share one forecast. This is their shared key.
    static func cacheKey(_ c: Coordinate) -> String {
        String(format: "%.1f,%.1f", c.lat, c.lon)
    }
}
