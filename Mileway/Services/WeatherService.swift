import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Forecasts (Open-Meteo) and current US alerts (National Weather Service)
/// for the places on a trip. Free services, no account or key. The last
/// answers are kept on the phone so they still show without a connection.
@MainActor
@Observable
final class WeatherStore {
    private(set) var places: [String: PlaceWeather] = [:]
    private(set) var loading = false
    @ObservationIgnored private let fileURL: URL

    init() {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("weather.json")
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([String: PlaceWeather].self, from: data) {
            places = saved
        }
    }

    func weather(at c: Coordinate) -> PlaceWeather? {
        places[Weather.cacheKey(c)]
    }

    /// Fetch weather for each place not checked in the last hour (`force` checks all).
    func refresh(_ coordinates: [Coordinate], force: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        var seen = Set<String>()
        var changed = false
        for c in coordinates.prefix(60) {
            let key = Weather.cacheKey(c)
            guard seen.insert(key).inserted else { continue }
            if !force, let existing = places[key], Date().timeIntervalSince(existing.fetchedAt) < 3600 { continue }
            if Task.isCancelled { break }

            var fresh = PlaceWeather()
            if let url = Weather.forecastURL(c), let (data, _) = try? await URLSession.shared.data(from: url) {
                fresh.days = Weather.parseForecast(data)
            }
            // Offline or the service is down: keep what we had.
            if fresh.days.isEmpty { continue }
            if let url = Weather.alertsURL(c) {
                var request = URLRequest(url: url)
                // The Weather Service asks every app to identify itself.
                request.setValue("Mileway/1.0 (personal trip planner)", forHTTPHeaderField: "User-Agent")
                request.setValue("application/geo+json", forHTTPHeaderField: "Accept")
                if let (data, _) = try? await URLSession.shared.data(for: request) {
                    fresh.alerts = Weather.parseAlerts(data)
                }
            }
            places[key] = fresh
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(places) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
