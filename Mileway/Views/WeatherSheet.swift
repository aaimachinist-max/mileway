import SwiftUI

/// Small "icon and high temperature" chip for a stop row.
struct WeatherChip: View {
    let day: DayWeather?
    let alerts: Int

    var body: some View {
        HStack(spacing: 4) {
            if alerts > 0 {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
            if let day {
                Image(systemName: Weather.describe(day.code).symbol)
                    .font(.caption)
                    .symbolRenderingMode(.multicolor)
                Text("\(Int(day.high.rounded()))°")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The forecast for every stop on the day you will be there, with any
/// official alerts in force now.
struct WeatherSheet: View {
    let tripID: UUID
    let weather: WeatherStore

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let trip = store.trip(tripID) {
                    let itinerary = ItineraryBuilder.build(trip)
                    let alerts = allAlerts(trip)

                    if !alerts.isEmpty {
                        Section("Alerts in force now") {
                            ForEach(alerts, id: \.key) { entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(entry.alert.event, systemImage: "exclamationmark.triangle.fill")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(entry.alert.isSerious ? Color.red : Color.orange)
                                    Text("At \(entry.stops)")
                                        .font(.caption.weight(.semibold))
                                    Text(entry.alert.headline)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if !entry.alert.instruction.isEmpty {
                                        Text(entry.alert.instruction)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(4)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }

                    Section {
                        ForEach(itinerary.rows) { row in
                            stopRow(trip.stops[row.index], row)
                        }
                    } header: {
                        Text("Forecast for when you're there")
                    } footer: {
                        Text("Forecasts reach \(Weather.forecastDays) days ahead and get more reliable closer to the day. Alerts are current US National Weather Service warnings, not predictions for your travel dates. Weather data by Open-Meteo.com.")
                    }
                }
            }
            .overlay {
                if weather.loading && weather.places.isEmpty {
                    ProgressView("Getting the forecast…")
                }
            }
            .navigationTitle("Weather")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        refresh(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(weather.loading)
                    .accessibilityLabel("Refresh the forecast")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear { refresh(force: false) }
        }
    }

    private func refresh(force: Bool) {
        guard let trip = store.trip(tripID) else { return }
        let coordinates = trip.stops.filter { $0.kind != .via }.map(\.coordinate)
        Task { await weather.refresh(coordinates, force: force) }
    }

    private struct AlertEntry {
        let key: String
        let alert: WeatherAlert
        let stops: String
    }

    /// Each distinct alert once, with the stops it covers.
    private func allAlerts(_ trip: Trip) -> [AlertEntry] {
        var order: [String] = []
        var byEvent: [String: (WeatherAlert, [String])] = [:]
        for stop in trip.stops where stop.kind != .via {
            for alert in weather.weather(at: stop.coordinate)?.alerts ?? [] {
                if var existing = byEvent[alert.event] {
                    if !existing.1.contains(stop.name) { existing.1.append(stop.name) }
                    byEvent[alert.event] = existing
                } else {
                    byEvent[alert.event] = (alert, [stop.name])
                    order.append(alert.event)
                }
            }
        }
        return order.compactMap { event in
            guard let entry = byEvent[event] else { return nil }
            return AlertEntry(key: event, alert: entry.0, stops: entry.1.joined(separator: ", "))
        }
    }

    @ViewBuilder
    private func stopRow(_ stop: Stop, _ row: ItineraryRow) -> some View {
        if stop.kind != .via {
            let when = row.arrive ?? row.depart
            let place = weather.weather(at: stop.coordinate)
            let day = when.flatMap { d in place.flatMap { Weather.day(d, in: $0.days) } }

            HStack(alignment: .top, spacing: 12) {
                KindBadge(kind: stop.kind, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(stop.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let when {
                        Text(Fmt.dayDate(when)).font(.caption).foregroundStyle(.secondary)
                    }
                    if let day {
                        ForEach(Weather.notes(day, kind: stop.kind), id: \.self) { note in
                            Text(note)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(note.hasPrefix("Good") ? Color.green : Color.orange)
                        }
                    } else if place == nil {
                        Text(weather.loading ? "Loading…" : "No forecast yet. Check your connection.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Beyond the \(Weather.forecastDays)-day forecast. Check back closer to the day.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 6)
                if let day {
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: Weather.describe(day.code).symbol)
                                .symbolRenderingMode(.multicolor)
                            Text(Weather.temps(day))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        Text(Weather.describe(day.code).label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let rain = day.rainChance {
                            Text("\(rain)% rain · \(Int(day.wind.rounded())) mph")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .padding(.vertical, 3)
        }
    }
}
