import SwiftUI
import Charts

// MARK: - Budget tab

struct BudgetSlice: Identifiable {
    let id: String
    let amount: Double
    let color: Color
    let symbol: String
    let detail: String
}

struct BudgetTab: View {
    let trip: Trip
    let itinerary: Itinerary
    let cost: CostBreakdown
    let onSettings: () -> Void
    let onAddExtra: (String, Double) -> Void
    let onDeleteExtra: (UUID) -> Void

    @State private var showAdd = false
    @State private var newLabel = ""
    @State private var newAmount = ""

    private var slices: [BudgetSlice] {
        let s = trip.settings
        let gallons = (cost.gallons * 10).rounded() / 10
        return [
            BudgetSlice(id: "Gas", amount: cost.fuel, color: Theme.color(for: .fuel), symbol: "fuelpump.fill",
                        detail: "\(gallons) gal at $\(String(format: "%.2f", s.gasPrice)), \(Int(s.mpg)) mpg"),
            BudgetSlice(id: "Lodging", amount: cost.lodging, color: Theme.color(for: .lodging), symbol: "bed.double.fill",
                        detail: cost.nights == 0 ? "No overnight stops yet" : "\(Fmt.plural(cost.nights, "night")), \(Fmt.plural(max(1, s.rooms), "room"))"),
            BudgetSlice(id: "Food", amount: cost.food, color: Theme.color(for: .food), symbol: "fork.knife",
                        detail: "\(Fmt.plural(cost.people, "traveler")) × \(Fmt.plural(cost.days, "day")) × \(Fmt.money(s.foodPerPersonPerDay))"),
            BudgetSlice(id: "Stops", amount: cost.stops, color: Theme.color(for: .attraction), symbol: "ticket.fill",
                        detail: "Costs you typed on stops"),
            BudgetSlice(id: "Other", amount: cost.extras, color: Theme.color(for: .rest), symbol: "creditcard.fill",
                        detail: trip.extras.isEmpty ? "Parking, tolls, souvenirs…" : Fmt.plural(trip.extras.count, "expense")),
        ]
    }

    var body: some View {
        let all = slices
        let charted = all.filter { $0.amount > 0 }

        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 18) {
                    ZStack {
                        if charted.isEmpty {
                            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 18).padding(9)
                        } else {
                            Chart(charted) { slice in
                                SectorMark(angle: .value("Cost", slice.amount), innerRadius: .ratio(0.66), angularInset: 2)
                                    .cornerRadius(4)
                                    .foregroundStyle(slice.color)
                            }
                            .chartLegend(.hidden)
                        }
                        VStack(spacing: 0) {
                            Text(Fmt.money(cost.total))
                                .font(Theme.title(20))
                                .minimumScaleFactor(0.6)
                                .lineLimit(1)
                            Text("total").font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 26)
                    }
                    .frame(width: 136, height: 136)

                    VStack(alignment: .leading, spacing: 10) {
                        figure("Per person", Fmt.money(cost.perPerson))
                        figure("Per day", Fmt.money(cost.perDay))
                        figure("Distance", Fmt.miles(itinerary.totalMeters))
                    }
                    Spacer(minLength: 0)
                }

                VStack(spacing: 0) {
                    ForEach(all) { slice in
                        HStack(spacing: 12) {
                            Image(systemName: slice.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(slice.color.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(slice.id).font(.subheadline.weight(.semibold))
                                Text(slice.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Text(Fmt.money(slice.amount))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        .padding(.vertical, 9)
                        if slice.id != "Other" { Divider().padding(.leading, 42) }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if !trip.extras.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(trip.extras) { extra in
                            HStack {
                                Text(extra.label).font(.subheadline)
                                Spacer()
                                Text(Fmt.money(extra.amount)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                                Button {
                                    onDeleteExtra(extra.id)
                                } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(Color.red.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 8)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                HStack(spacing: 10) {
                    Button {
                        newLabel = ""
                        newAmount = ""
                        showAdd = true
                    } label: {
                        Label("Add expense", systemImage: "plus")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(.white)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(CardPressStyle())
                    Button(action: onSettings) {
                        Label("Assumptions", systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(Theme.accent)
                            .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(CardPressStyle())
                }

                Text("Estimates only. Gas uses your mpg and price per gallon; hotels use your nightly rate unless a stop has its own price.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 30)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
        }
        .alert("Add an expense", isPresented: $showAdd) {
            TextField("What for (parking, tolls…)", text: $newLabel)
            TextField("Amount", text: $newAmount)
                .keyboardType(.decimalPad)
            Button("Add") {
                let amount = Double(newAmount.replacingOccurrences(of: ",", with: ".")) ?? 0
                let label = newLabel.trimmingCharacters(in: .whitespaces)
                if amount > 0 { onAddExtra(label.isEmpty ? "Expense" : label, amount) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
    }
}

// MARK: - Smart plan

/// Suggests where to eat, refuel, stretch and sleep, then offers real places for each.
struct SmartPlanSheet: View {
    let tripID: UUID

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var suggestions: [Suggestion] = []
    @State private var options: [UUID: [Place]] = [:]
    @State private var loaded: Set<UUID> = []
    @State private var chosen: [UUID: UUID] = [:]
    @State private var computed = false
    @State private var haptic = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    intro
                    ForEach(suggestions) { suggestion in
                        if isFirstOfDay(suggestion) {
                            Text("DAY \(suggestion.day)")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Theme.dayColor(suggestion.day), in: Capsule())
                                .padding(.top, 6)
                        }
                        card(suggestion)
                            .task { await load(suggestion) }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Smart plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .sensoryFeedback(.success, trigger: haptic)
            .onAppear {
                guard !computed, let trip = store.trip(tripID) else { return }
                computed = true
                suggestions = SmartPlanner.suggestions(for: trip)
            }
        }
    }

    @ViewBuilder
    private var intro: some View {
        let settings = store.trip(tripID)?.settings ?? TripSettings()
        VStack(alignment: .leading, spacing: 6) {
            if suggestions.isEmpty {
                Label(computed ? "This trip already looks comfortable" : "Working it out…", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                Text("No extra meal, fuel, break or overnight stops are needed with your current pace. If the route is still loading, close this and try again in a moment.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Label("\(Fmt.plural(suggestions.count, "suggestion")) for this trip", systemImage: "sparkles")
                    .font(.headline)
                Text("Based on leaving at \(Fmt.clock(settings.departMinutes)), up to \(Fmt.duration(settings.maxDriveHoursPerDay * 3600)) of driving a day, a break every \(Fmt.duration(settings.breakEveryHours * 3600)) and a \(Int(settings.tankRangeMiles)) mi tank. Change these in Trip settings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func isFirstOfDay(_ s: Suggestion) -> Bool {
        guard let i = suggestions.firstIndex(where: { $0.id == s.id }) else { return false }
        return i == 0 || suggestions[i - 1].day != s.day
    }

    private func badgeKind(_ s: Suggestion) -> StopKind {
        switch s.kind {
        case .overnight: return .lodging
        case .lunch, .dinner: return .food
        case .fuel: return .fuel
        case .stretch: return s.searchKinds.first ?? .rest
        }
    }

    private func card(_ s: Suggestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                KindBadge(kind: badgeKind(s), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.headline)
                    Text("\(Fmt.clock(s.clockMinutes)) · mile \(Int(Geo.miles(s.routeMeters)))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
            }
            Text(s.reason)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if !loaded.contains(s.id) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Finding places nearby…").font(.caption).foregroundStyle(.secondary)
                }
            } else if (options[s.id] ?? []).isEmpty {
                Text("No places found near this point. You can still add a stop here by hand from the Plan tab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(options[s.id] ?? []) { place in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(place.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(optionDetail(place)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if chosen[s.id] == place.id {
                                Label("Added", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.green)
                            } else if chosen[s.id] == nil {
                                Button {
                                    add(place, for: s)
                                } label: {
                                    Text("Add")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .foregroundStyle(.white)
                                        .background(Theme.accent, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 7)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func optionDetail(_ place: Place) -> String {
        var parts: [String] = []
        if !place.locality.isEmpty { parts.append(place.locality) }
        parts.append(place.offMeters < 400 ? "on your route" : "\(Fmt.miles(place.offMeters)) off your route")
        return parts.joined(separator: " · ")
    }

    private func load(_ s: Suggestion) async {
        guard !loaded.contains(s.id), options[s.id] == nil else { return }
        options[s.id] = []
        let radius = s.kind == .overnight ? 25_000.0 : 10_000.0
        var found: [Place] = []
        for kind in s.searchKinds {
            found = await PlaceSearch.nearby(kind: kind, center: s.coordinate, radiusMeters: radius, limit: 4)
            if !found.isEmpty { break }
        }
        options[s.id] = found
        loaded.insert(s.id)
    }

    private func add(_ place: Place, for s: Suggestion) {
        var stop = place.asStop()
        stop.dwellMinutes = s.dwellMinutes
        stop.nights = s.nights
        store.addStop(stop, to: tripID)
        chosen[s.id] = place.id
        haptic += 1
    }
}
