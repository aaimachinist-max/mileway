import SwiftUI
import UniformTypeIdentifiers

struct TripListView: View {
    @Environment(TripStore.self) private var store
    @State private var path: [UUID] = []
    @State private var showNewTrip = false
    @State private var showDefaults = false
    @State private var deleteCandidate: Trip?
    @State private var showImporter = false
    @State private var importMessage: String?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(spacing: 18) {
                    if store.trips.isEmpty {
                        emptyState
                    } else {
                        ForEach(store.sortedTrips) { trip in
                            Button {
                                path.append(trip.id)
                            } label: {
                                TripCard(trip: trip, routing: store.isRouting(trip.id))
                            }
                            .buttonStyle(CardPressStyle())
                            .contextMenu {
                                Button {
                                    store.duplicate(trip.id)
                                } label: {
                                    Label("Duplicate", systemImage: "plus.square.on.square")
                                }
                                Button(role: .destructive) {
                                    deleteCandidate = trip
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 110)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Mileway")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .accessibilityLabel("Open a trip someone sent you")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showDefaults = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("My defaults")
                }
            }
            // A .mileway file opened from Messages, Mail, AirDrop or Files lands here.
            .onOpenURL { url in
                importTrip(at: url)
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType(filenameExtension: TripEnvelope.fileExtension) ?? .data, .json, .data]) { result in
                if case .success(let url) = result { importTrip(at: url) }
            }
            .alert("Shared trip", isPresented: importAlertBinding) {
                Button("OK", role: .cancel) { importMessage = nil }
            } message: {
                Text(importMessage ?? "")
            }
            .overlay(alignment: .bottom) {
                if !store.trips.isEmpty {
                    Button {
                        showNewTrip = true
                    } label: {
                        Label("Plan a trip", systemImage: "plus")
                            .font(.headline)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 15)
                            .foregroundStyle(.white)
                            .background(Theme.gradient(0), in: Capsule())
                            .shadow(color: Theme.accent.opacity(0.45), radius: 14, y: 6)
                    }
                    .padding(.bottom, 18)
                }
            }
            .navigationDestination(for: UUID.self) { id in
                TripView(tripID: id)
            }
            .sheet(isPresented: $showNewTrip) {
                NewTripSheet { trip in
                    store.add(trip)
                    path = [trip.id]
                }
            }
            .sheet(isPresented: $showDefaults) {
                DefaultsSheet()
            }
            .confirmationDialog("Delete this trip?", isPresented: deleteBinding, titleVisibility: .visible) {
                Button("Delete \(deleteCandidate?.name ?? "trip")", role: .destructive) {
                    if let trip = deleteCandidate { store.delete(trip.id) }
                    deleteCandidate = nil
                }
                Button("Cancel", role: .cancel) { deleteCandidate = nil }
            }
        }
    }

    private var importAlertBinding: Binding<Bool> {
        Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })
    }

    private func importTrip(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let id = store.importTrip(from: data) else {
            importMessage = "That file isn't a Mileway trip, or it couldn't be read."
            return
        }
        path = [id]
        importMessage = "\(store.trip(id)?.name ?? "The trip") was added to your trips. It's your own copy: changes you make aren't sent back."
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } })
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(Theme.gradient(0))
                    .frame(height: 230)
                RouteSparkline(path: EmptyArt.path, stops: EmptyArt.stops)
                    .padding(26)
                    .frame(height: 230)
            }
            .shadow(color: Theme.accent.opacity(0.3), radius: 20, y: 10)

            VStack(spacing: 8) {
                Text("Where to next?")
                    .font(Theme.title(30))
                Text("Unlimited stops. Smart suggestions for meals, fuel, breaks and nights. A budget that adds itself up. All saved on your iPhone.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 8)

            Button {
                showNewTrip = true
            } label: {
                Label("Plan a trip", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .foregroundStyle(.white)
                    .background(Theme.gradient(0), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            Button {
                let trip = SampleTrips.blueRidge(startDate: Date().addingTimeInterval(14 * 86_400), settings: store.defaults)
                store.add(trip)
                path = [trip.id]
            } label: {
                Text("Open a sample trip")
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(.top, 24)
    }
}

private enum EmptyArt {
    static let stops: [Coordinate] = [
        Coordinate(lat: 0.0, lon: 0.0), Coordinate(lat: 0.9, lon: 1.2),
        Coordinate(lat: 0.5, lon: 2.6), Coordinate(lat: 1.6, lon: 4.0),
    ]
    /// A gentle winding road through the four dots.
    static let path: [Coordinate] = {
        var out: [Coordinate] = []
        for i in 0..<(stops.count - 1) {
            let a = stops[i], b = stops[i + 1]
            for step in 0..<24 {
                let t = Double(step) / 24
                let wobble = sin(t * .pi) * (i % 2 == 0 ? 0.28 : -0.28)
                out.append(Coordinate(lat: a.lat + (b.lat - a.lat) * t + wobble, lon: a.lon + (b.lon - a.lon) * t))
            }
        }
        out.append(stops[stops.count - 1])
        return out
    }()
}

struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct TripCard: View {
    let trip: Trip
    let routing: Bool

    var body: some View {
        let itinerary = ItineraryBuilder.build(trip)
        let cost = CostBreakdown.compute(trip, itinerary: itinerary)

        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                RouteSparkline(path: trip.previewPath, stops: trip.stops.map(\.coordinate))
                    .opacity(0.9)
                    .padding(.leading, 120)
                    .padding(.vertical, 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Fmt.shortDate(trip.startDate).uppercased())
                        .font(.caption.weight(.bold))
                        .opacity(0.85)
                    Text(trip.name)
                        .font(Theme.title(24))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(trip.routeSummary)
                        .font(.subheadline.weight(.medium))
                        .opacity(0.9)
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            }
            .frame(height: 118, alignment: .top)

            HStack(spacing: 6) {
                if routing {
                    ProgressView().tint(.white).scaleEffect(0.8)
                }
                StatPill(symbol: "road.lanes", text: Fmt.miles(itinerary.totalMeters), onDark: true)
                StatPill(symbol: "clock.fill", text: Fmt.shortDuration(itinerary.totalSeconds), onDark: true)
                StatPill(symbol: "sun.max.fill", text: Fmt.plural(itinerary.dayCount, "day"), onDark: true)
                StatPill(symbol: "dollarsign.circle.fill", text: Fmt.money(cost.total), onDark: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.gradient(trip.theme), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: Theme.shadow(trip.theme).opacity(0.35), radius: 14, y: 8)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
