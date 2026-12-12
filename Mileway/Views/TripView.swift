import SwiftUI
import MapKit

// MARK: - Sliding panel

enum PanelDetent: Hashable {
    case peek, half, full

    func height(in total: CGFloat) -> CGFloat {
        switch self {
        // Just the handle and the trip's numbers, so the map has the screen.
        case .peek: return 78
        case .half: return max(300, total * 0.5)
        case .full: return max(320, total - 6)
        }
    }
}

/// A card that slides up over the map. Drag the top area to resize it.
///
/// The card is always laid out at its full height and only moved up and
/// down, so dragging never makes the list inside lay itself out again.
struct BottomPanel<Header: View, Content: View>: View {
    @Binding var detent: PanelDetent
    let total: CGFloat
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        let full = PanelDetent.full.height(in: total)
        let rest = detent.height(in: total)
        // A little give past either end, so the card does not stop dead.
        let visible = min(full + 12, max(PanelDetent.peek.height(in: total) - 12, rest - drag))

        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Capsule()
                    .fill(Color.primary.opacity(0.25))
                    .frame(width: 40, height: 5)
                    .padding(.top, 8)
                header()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                // Measured against the screen: the card moves under the finger,
                // so its own coordinates would feed the movement back into the drag.
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in
                        state = value.translation.height
                    }
                    .onEnded { value in
                        let target = rest - value.predictedEndTranslation.height
                        let options: [PanelDetent] = [.peek, .half, .full]
                        let nearest = options.min { a, b in
                            abs(a.height(in: total) - target) < abs(b.height(in: total) - target)
                        }
                        detent = nearest ?? .half
                    }
            )

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // The part of the card below the screen: lists keep their last rows reachable.
                .safeAreaPadding(.bottom, max(0, full - rest))
                .clipped()
        }
        .frame(height: full, alignment: .top)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.16), radius: 16, y: -3)
                .padding(.bottom, -400)
        }
        .offset(y: full - visible)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: detent)
        .animation(.spring(response: 0.28, dampingFraction: 0.9), value: drag == 0)
    }
}

enum PlannerTab: String, CaseIterable, Identifiable {
    case plan = "Plan"
    case explore = "Explore"
    case budget = "Budget"
    var id: String { rawValue }
}

struct LegLine: Identifiable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
    let color: Color
    let dashed: Bool
}

struct StopMark: Identifiable {
    let stop: Stop
    let number: Int
    var id: UUID { stop.id }
}

// MARK: - Trip planner

struct TripView: View {
    let tripID: UUID

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var camera: MapCameraPosition = .automatic
    @State private var detent: PanelDetent = .half
    /// Which way the header arrow steps the panel from the middle position.
    @State private var panelGoesUp = true
    @State private var tab: PlannerTab = .plan
    @State private var editingStop: Stop?
    @State private var showAddStop = false
    /// The stop a new one is being added in front of, from the + on the plan's rail.
    @State private var insertBefore: Stop?
    @State private var showSettings = false
    @State private var showSmartPlan = false
    @State private var showAssistant = false
    @State private var showMapSearch = false
    @State private var sharedFile: SharedTripFile?
    @State private var showShareItinerary = false
    @State private var routeChoice: RouteChoice?
    @State private var routeOptions: [Leg] = []
    @State private var routeOptionsLoading = false
    @State private var steering = false
    @State private var mapCenter: Coordinate?
    @State private var mapRadius: Double = 30_000
    @State private var searchTitle: String?
    @State private var weather = WeatherStore()
    @State private var showWeather = false
    @AppStorage("mapKind") private var mapKind = "standard"
    @AppStorage("mapTraffic") private var mapTraffic = false
    @State private var tappedFeature: MapFeature?
    @State private var detailItem: MKMapItem?
    @State private var selectedFromTap = false
    @State private var confirmDelete = false
    @State private var exploreKind: StopKind?
    @State private var exploreResults: [Place] = []
    @State private var exploring = false
    @State private var exploreTask: Task<Void, Never>?
    @State private var selectedPlace: Place?
    @State private var addedPlaceIDs: Set<UUID> = []
    @State private var notice: String?
    @State private var haptic = 0

    var body: some View {
        Group {
            if let trip = store.trip(tripID) {
                planner(trip)
            } else {
                ContentUnavailableView("This trip was deleted", systemImage: "trash")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func planner(_ trip: Trip) -> some View {
        let itinerary = ItineraryBuilder.build(trip)
        let cost = CostBreakdown.compute(trip, itinerary: itinerary)

        return GeometryReader { geo in
            let total = geo.size.height
            let panelHeight = detent.height(in: total)

            ZStack(alignment: .bottom) {
                mapLayer(trip, itinerary)
                    .safeAreaPadding(.bottom, min(panelHeight, total * 0.5))
                    .ignoresSafeArea()

                if detent != .full {
                    mapButtons
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, 14)
                        .padding(.bottom, panelHeight + 14)
                }

                if steering {
                    steerOverlay(visibleHeight: total - min(panelHeight, total * 0.5))
                }

                topOverlay
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)

                BottomPanel(detent: $detent, total: total) {
                    header(trip, itinerary, cost)
                } content: {
                    tabContent(trip, itinerary, cost)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .navigationTitle(trip.name)
        .toolbar { menu(trip) }
        .sensoryFeedback(.success, trigger: haptic)
        .onChange(of: tab) { _, _ in
            if detent == .peek { detent = .half }
        }
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { withAnimation { notice = nil } }
        }
        .onDisappear { exploreTask?.cancel() }
        .task(id: trip.stops.filter { $0.kind != .via }.map { Weather.cacheKey($0.coordinate) }.joined(separator: "|")) {
            await weather.refresh(trip.stops.filter { $0.kind != .via }.map(\.coordinate))
        }
        .sheet(isPresented: $showWeather) {
            WeatherSheet(tripID: tripID, weather: weather)
        }
        .mapItemDetailSheet(item: $detailItem)
        .sheet(item: $editingStop) { stop in
            let row = itinerary.rows.first { $0.id == stop.id }
            StopEditorSheet(tripID: tripID, stop: stop, plannedArrive: row?.arrive, plannedLeave: row?.depart, heldNights: row?.heldNights ?? 0)
        }
        .sheet(isPresented: $showAddStop) {
            PlaceSearchSheet(title: "Add a stop", near: trip.stops.last?.coordinate) { place in
                store.addStop(place.asStop(), to: tripID)
                haptic += 1
                withAnimation { camera = .automatic }
            }
        }
        .sheet(item: $insertBefore) { next in
            let index = trip.stops.firstIndex { $0.id == next.id } ?? trip.stops.count
            let previous = index > 0 ? trip.stops[index - 1] : nil
            PlaceSearchSheet(title: previous == nil ? "Add a stop before \(next.name)" : "Add between \(previous!.name) and \(next.name)",
                             near: previous?.coordinate ?? next.coordinate,
                             driveLine: index > 0 ? trip.legInto(index).map { RouteLine(leg: $0) } : nil) { place in
                store.update(tripID) { t in
                    // Exactly where the + was, not wherever the detour is shortest.
                    let at = t.stops.firstIndex { $0.id == next.id } ?? t.stops.count
                    t.stops.insert(place.asStop(), at: at)
                }
                store.route(tripID)
                haptic += 1
                withAnimation { camera = .automatic }
            }
        }
        .sheet(isPresented: $showMapSearch) {
            PlaceSearchSheet(title: "Search the map", near: mapCenter ?? trip.stops.last?.coordinate,
                             center: mapCenter ?? trip.stops.last?.coordinate, radiusMeters: mapRadius,
                             canSearchRoute: itinerary.totalMeters > 0,
                             onResults: { places, title in showResults(places, title: title) },
                             onRouteSearch: { words in exploreText(words) }) { place in
                show(place)
            }
        }
        .sheet(isPresented: $showSettings) {
            TripSettingsSheet(tripID: tripID)
        }
        .sheet(isPresented: $showShareItinerary) {
            if let trip = store.trip(tripID) { ShareItinerarySheet(trip: trip) }
        }
        .sheet(item: $sharedFile) { file in
            SendTripSheet(file: file)
        }
        .sheet(item: $routeChoice, onDismiss: { routeOptions = [] }) { choice in
            RouteOptionsSheet(choice: choice, options: routeOptions, loading: routeOptionsLoading,
                              current: store.trip(tripID)?.leg(from: choice.from.coordinate, to: choice.to.coordinate)) { leg in
                store.setLeg(tripID, leg: leg)
                haptic += 1
                routeChoice = nil
                withAnimation { camera = .automatic }
            }
            .presentationDetents([.fraction(0.42), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.42)))
        }
        .sheet(isPresented: $showSmartPlan) {
            SmartPlanSheet(tripID: tripID)
        }
        .sheet(isPresented: $showAssistant) {
            AssistantSheet(tripID: tripID) {
                // Let the assistant sheet finish closing before the next one opens.
                Task {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    showSmartPlan = true
                }
            }
        }
        .confirmationDialog("Delete this trip?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete \(trip.name)", role: .destructive) {
                store.delete(tripID)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Map

    private func legLines(_ trip: Trip, _ itinerary: Itinerary) -> [LegLine] {
        var lines: [LegLine] = []
        for i in trip.stops.indices.dropFirst() {
            let day = i < itinerary.rows.count ? itinerary.rows[i].day : 1
            if let leg = trip.legInto(i) {
                lines.append(LegLine(id: i, coordinates: leg.path.map(\.cl), color: Theme.dayColor(day), dashed: leg.estimated))
            } else {
                // Not routed yet: show a straight dashed link so the order is still visible.
                lines.append(LegLine(id: i, coordinates: [trip.stops[i - 1].coordinate.cl, trip.stops[i].coordinate.cl],
                                     color: Color.gray, dashed: true))
            }
        }
        return lines
    }

    private func mapLayer(_ trip: Trip, _ itinerary: Itinerary) -> some View {
        let lines = legLines(trip, itinerary)
        let marks = trip.stops.enumerated().map { StopMark(stop: $0.element, number: $0.offset + 1) }
        let solid = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
        let dashed = StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [2, 9])
        let casing = StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round)
        // A place found with the map search, shown until it is added or dismissed.
        var searched: [Place] = []
        if let p = selectedPlace, !selectedFromTap, !exploreResults.contains(where: { $0.id == p.id }), !addedPlaceIDs.contains(p.id) {
            searched = [p]
        }

        let options = routeOptions.enumerated().map {
            LegLine(id: 10_000 + $0.offset, coordinates: $0.element.path.map(\.cl), color: Color.gray, dashed: false)
        }
        let optionStyle = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)

        return Map(position: $camera, selection: featureBinding) {
            // Other routes on offer while the traveler is choosing one.
            ForEach(options) { line in
                MapPolyline(coordinates: line.coordinates)
                    .stroke(Color.gray.opacity(0.75), style: optionStyle)
            }
            ForEach(lines) { line in
                MapPolyline(coordinates: line.coordinates)
                    .stroke(line.dashed ? Color.clear : Color.white, style: casing)
                MapPolyline(coordinates: line.coordinates)
                    .stroke(line.color, style: line.dashed ? dashed : solid)
            }
            ForEach(exploreResults) { place in
                Annotation(place.name, coordinate: place.coordinate.cl) {
                    PlaceDot(kind: place.kind, selected: selectedPlace?.id == place.id)
                        .onTapGesture {
                            selectedFromTap = false
                            withAnimation { selectedPlace = place }
                        }
                }
                .annotationTitles(.hidden)
            }
            ForEach(searched) { place in
                Annotation(place.name, coordinate: place.coordinate.cl) {
                    PlaceDot(kind: place.kind, selected: true)
                }
            }
            ForEach(marks) { mark in
                Annotation(mark.stop.name, coordinate: mark.stop.coordinate.cl, anchor: .bottom) {
                    StopPin(kind: mark.stop.kind, number: mark.number)
                        .onTapGesture { editingStop = mark.stop }
                }
            }
            UserAnnotation()
        }
        .mapStyle(currentMapStyle)
        // Shops, restaurants, parks and other places on the map can be tapped, as in Apple Maps.
        .mapFeatureSelectionDisabled { feature in
            feature.kind != MapFeature.FeatureKind.pointOfInterest
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            mapCenter = Coordinate(context.region.center)
            // Half the visible height, in meters, kept within sensible search sizes.
            mapRadius = max(3_000, min(120_000, context.region.span.latitudeDelta * 111_000 / 2))
        }
        .mapControls {
            MapCompass()
            MapScaleView()
        }
    }

    /// Loads the place whenever a point of interest on the map is tapped.
    private var featureBinding: Binding<MapFeature?> {
        Binding(
            get: { tappedFeature },
            set: { feature in
                tappedFeature = feature
                guard let feature else { return }
                Task {
                    if let place = await PlaceSearch.place(for: feature) {
                        show(place, fromTap: true)
                    } else {
                        withAnimation { notice = "Couldn't load that place. Check your connection." }
                    }
                }
            }
        )
    }

    /// Standard, satellite or hybrid, as chosen with the layers button.
    private var currentMapStyle: MapStyle {
        switch mapKind {
        case "satellite":
            return .imagery(elevation: .realistic)
        case "hybrid":
            return .hybrid(elevation: .realistic, showsTraffic: mapTraffic)
        default:
            return .standard(elevation: .realistic, showsTraffic: mapTraffic)
        }
    }

    private var mapButtons: some View {
        VStack(spacing: 10) {
            Menu {
                Picker("Map type", selection: $mapKind) {
                    Label("Standard", systemImage: "map").tag("standard")
                    Label("Satellite", systemImage: "globe.americas.fill").tag("satellite")
                    Label("Hybrid", systemImage: "square.2.layers.3d").tag("hybrid")
                }
                Toggle(isOn: $mapTraffic) {
                    Label("Traffic", systemImage: "car.2.fill")
                }
                .disabled(mapKind == "satellite")
            } label: {
                Image(systemName: "square.2.layers.3d")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 42, height: 42)
                    .background(.regularMaterial, in: Circle())
                    .shadow(color: .black.opacity(0.15), radius: 5, y: 2)
            }
            .accessibilityLabel("Map type")
            Button {
                showAssistant = true
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Theme.gradient(0), in: Circle())
                    .shadow(color: Theme.accent.opacity(0.4), radius: 6, y: 3)
            }
            .accessibilityLabel("Ask Mileway")
            Button {
                withAnimation { steering.toggle() }
                if steering && detent == .full { detent = .half }
            } label: {
                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(steering ? Color.white : Theme.accent)
                    .frame(width: 42, height: 42)
                    .background(steering ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.regularMaterial), in: Circle())
                    .shadow(color: .black.opacity(0.15), radius: 5, y: 2)
            }
            .accessibilityLabel("Route through a point on the map")
            Button {
                withAnimation { camera = .automatic }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 42, height: 42)
                    .background(.regularMaterial, in: Circle())
                    .shadow(color: .black.opacity(0.15), radius: 5, y: 2)
            }
            .accessibilityLabel("Show the whole route")
        }
    }

    /// A crosshair over the middle of the visible map and a button that bends
    /// the route through the point under it.
    private func steerOverlay(visibleHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().stroke(Color.white, lineWidth: 5).frame(width: 30, height: 30)
                Circle().stroke(Theme.accent, lineWidth: 3).frame(width: 30, height: 30)
                Circle().fill(Theme.accent).frame(width: 7, height: 7)
            }
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .frame(height: visibleHeight)
            .allowsHitTesting(false)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                Text("Move the map so the circle sits on the road or town you want to go through")
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button {
                        withAnimation { steering = false }
                    } label: {
                        Text("Done")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    Button {
                        routeThroughCenter()
                    } label: {
                        Label("Route through here", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .foregroundStyle(.white)
                            .background(Theme.accent, in: Capsule())
                    }
                }
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
            .padding(.horizontal, 14)
            .padding(.top, 60)
        }
    }

    @ViewBuilder
    private var topOverlay: some View {
        VStack(spacing: 8) {
            Button {
                showMapSearch = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.subheadline.weight(.semibold))
                    Text("Search the map").font(.subheadline)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search the map")
            if let notice {
                Text(notice)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let place = selectedPlace {
                HStack(spacing: 12) {
                    KindBadge(kind: place.kind, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(placeDetail(place)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if let item = place.mapItem {
                        Button {
                            detailItem = item
                        } label: {
                            Image(systemName: "info.circle").font(.title2)
                        }
                        .accessibilityLabel("Place details")
                    }
                    if addedPlaceIDs.contains(place.id) {
                        Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
                    } else {
                        Button {
                            add(place)
                        } label: {
                            Text("Add")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .foregroundStyle(.white)
                                .background(Theme.accent, in: Capsule())
                        }
                    }
                    Button {
                        tappedFeature = nil
                        withAnimation { selectedPlace = nil }
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.tertiary)
                    }
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func placeDetail(_ place: Place) -> String {
        let detour = place.detourMinutes <= 1 ? "right on your route" : "about \(place.detourMinutes) min detour"
        if exploreResults.contains(where: { $0.id == place.id }) {
            return "Mile \(Int(Geo.miles(place.routeMeters))) · \(detour)"
        }
        // Found by searching: say where it is, and the detour when it is near the route.
        var parts: [String] = []
        if !place.address.isEmpty { parts.append(place.address) }
        if place.routeMeters > 0 || place.offMeters > 0, place.offMeters < 80_000 { parts.append(detour) }
        return parts.isEmpty ? "Tap Add to put it on your trip" : parts.joined(separator: " · ")
    }

    /// Show a searched place on the map with a card offering to add it.
    private func show(_ found: Place, fromTap: Bool = false) {
        var place = found
        if let trip = store.trip(tripID), let near = RouteLine(trip: trip).nearest(to: place.coordinate) {
            place.routeMeters = near.routeMeters
            place.offMeters = near.offMeters
        }
        if detent == .full { detent = .half }
        selectedFromTap = fromTap
        if !fromTap { tappedFeature = nil }
        withAnimation {
            selectedPlace = place
            // A tapped place is already on screen, so the map stays where it is.
            if !fromTap {
                camera = .region(MKCoordinateRegion(center: place.coordinate.cl, latitudinalMeters: 12_000, longitudinalMeters: 12_000))
            }
        }
    }

    // MARK: Panel

    private func header(_ trip: Trip, _ itinerary: Itinerary, _ cost: CostBreakdown) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                // Scrolls sideways on a long trip instead of cutting the numbers short.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        StatPill(symbol: "road.lanes", text: Fmt.miles(itinerary.totalMeters))
                        StatPill(symbol: "clock.fill", text: Fmt.shortDuration(itinerary.totalSeconds))
                        StatPill(symbol: "sun.max.fill", text: Fmt.plural(itinerary.dayCount, "day"))
                        StatPill(symbol: "dollarsign.circle.fill", text: Fmt.money(cost.total))
                        if store.isRouting(tripID) {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .fixedSize()
                }
                Button {
                    // One step at a time: down, part way, full. The arrow turns round at each end.
                    switch detent {
                    case .peek: detent = .half; panelGoesUp = true
                    case .full: detent = .half; panelGoesUp = false
                    case .half: detent = panelGoesUp ? .full : .peek
                    }
                } label: {
                    Image(systemName: detent == .full || (detent == .half && !panelGoesUp) ? "chevron.down" : "chevron.up")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
                .accessibilityLabel(detent == .full || (detent == .half && !panelGoesUp) ? "Lower the plan" : "Raise the plan")
            }
            Picker("View", selection: $tab) {
                ForEach(PlannerTab.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func tabContent(_ trip: Trip, _ itinerary: Itinerary, _ cost: CostBreakdown) -> some View {
        switch tab {
        case .plan:
            PlanTab(trip: trip, itinerary: itinerary, routing: store.isRouting(tripID), weather: weather.places,
                    onWeather: { showWeather = true },
                    onSelect: { editingStop = $0 },
                    onAdd: { showAddStop = true },
                    onSmart: { showSmartPlan = true },
                    onAsk: { showAssistant = true },
                    onLeg: { index in openRouteChoice(index) },
                    onInsert: { insertBefore = $0 },
                    onMove: { source, destination in
                        store.update(tripID) { $0.stops.move(fromOffsets: source, toOffset: destination) }
                        store.route(tripID)
                    },
                    onDelete: { offsets in
                        store.update(tripID) { $0.stops.remove(atOffsets: offsets) }
                        store.route(tripID)
                    },
                    onRefresh: { store.route(tripID, force: true) })
        case .explore:
            ExploreTab(selectedKind: exploreKind, searchTitle: searchTitle, results: exploreResults, searching: exploring,
                       added: addedPlaceIDs, selectedID: selectedPlace?.id,
                       hasRoute: itinerary.totalMeters > 0,
                       onKind: { explore($0) },
                       onSearch: { showMapSearch = true },
                       onClearSearch: {
                           exploreTask?.cancel()
                           searchTitle = nil
                           exploreResults = []
                           exploring = false
                           selectedPlace = nil
                       },
                       onAdd: { add($0) },
                       onFocus: { focus($0) })
        case .budget:
            BudgetTab(trip: trip, itinerary: itinerary, cost: cost,
                      onSettings: { showSettings = true },
                      onAddExtra: { label, amount in
                          store.update(tripID) { $0.extras.append(ExtraCost(label: label, amount: amount)) }
                      },
                      onDeleteExtra: { id in
                          store.update(tripID) { t in t.extras.removeAll { $0.id == id } }
                      })
        }
    }

    @ToolbarContentBuilder
    private func menu(_ trip: Trip) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    showSettings = true
                } label: {
                    Label("Trip settings", systemImage: "slider.horizontal.3")
                }
                Button {
                    showWeather = true
                } label: {
                    Label("Weather", systemImage: "cloud.sun.fill")
                }
                Button {
                    optimize()
                } label: {
                    Label("Shorten stop order", systemImage: "wand.and.stars")
                }
                .disabled(trip.stops.count < 4)
                Button {
                    store.update(tripID) { $0.stops.reverse() }
                    store.route(tripID)
                } label: {
                    Label("Reverse route", systemImage: "arrow.up.arrow.down")
                }
                .disabled(trip.stops.count < 2)
                Button {
                    store.route(tripID, force: true)
                } label: {
                    Label("Refresh route", systemImage: "arrow.clockwise")
                }
                Divider()
                Button {
                    if let url = store.exportFile(tripID) {
                        sharedFile = SharedTripFile(url: url, tripName: trip.name)
                    } else {
                        withAnimation { notice = "Couldn't prepare the trip file" }
                    }
                } label: {
                    Label("Send trip to someone with Mileway", systemImage: "person.2.fill")
                }
                Button {
                    showShareItinerary = true
                } label: {
                    Label("Share itinerary with map links", systemImage: "square.and.arrow.up")
                }
                .disabled(trip.stops.count < 2)
                if let url = Export.googleMapsURL(trip) {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Open in Google Maps", systemImage: "map")
                    }
                }
                Divider()
                Button {
                    store.duplicate(tripID)
                    notice = "Copy saved to your trips"
                } label: {
                    Label("Duplicate trip", systemImage: "plus.square.on.square")
                }
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Delete trip", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    // MARK: Actions

    private func add(_ place: Place) {
        store.addStop(place.asStop(), to: tripID)
        addedPlaceIDs.insert(place.id)
        haptic += 1
    }

    private func focus(_ place: Place) {
        if detent == .full { detent = .half }
        selectedFromTap = false
        tappedFeature = nil
        withAnimation {
            selectedPlace = place
            camera = .region(MKCoordinateRegion(center: place.coordinate.cl, latitudinalMeters: 9_000, longitudinalMeters: 9_000))
        }
    }

    /// Show several places found by a free-text search, on the map and in the Explore list.
    private func showResults(_ found: [Place], title: String) {
        exploreTask?.cancel()
        var places = found
        if let trip = store.trip(tripID) {
            let line = RouteLine(trip: trip)
            for i in places.indices {
                if let near = line.nearest(to: places[i].coordinate) {
                    places[i].routeMeters = near.routeMeters
                    places[i].offMeters = near.offMeters
                }
            }
        }
        exploreKind = nil
        exploring = false
        selectedPlace = nil
        selectedFromTap = false
        tappedFeature = nil
        searchTitle = title
        exploreResults = places
        tab = .explore
        if detent == .peek { detent = .half }
    }

    /// Search the whole route for typed words such as "halal Indian restaurants".
    private func exploreText(_ words: String) {
        exploreTask?.cancel()
        guard let trip = store.trip(tripID) else { return }
        let line = RouteLine(trip: trip)
        guard !line.isEmpty else {
            notice = "The route is still loading. Try again in a moment."
            return
        }
        selectedPlace = nil
        exploreResults = []
        exploreKind = nil
        searchTitle = words
        exploring = true
        tab = .explore
        if detent == .peek { detent = .half }
        exploreTask = Task {
            await PlaceSearch.alongRoute(kind: .waypoint, line: line, query: words) { places in
                exploreResults = places
            }
            if !Task.isCancelled { exploring = false }
        }
    }

    private func explore(_ kind: StopKind) {
        exploreTask?.cancel()
        selectedPlace = nil
        searchTitle = nil
        exploreResults = []
        if exploreKind == kind {
            // Tapping the active chip clears the search.
            exploreKind = nil
            exploring = false
            return
        }
        guard let trip = store.trip(tripID) else { return }
        let line = RouteLine(trip: trip)
        guard !line.isEmpty else {
            notice = "The route is still loading. Try again in a moment."
            return
        }
        exploreKind = kind
        exploring = true
        exploreTask = Task {
            await PlaceSearch.alongRoute(kind: kind, line: line) { places in
                exploreResults = places
            }
            if !Task.isCancelled { exploring = false }
        }
    }

    /// Show every route Apple Maps offers for the drive into stop `index`.
    private func openRouteChoice(_ index: Int) {
        guard let trip = store.trip(tripID), index > 0, index < trip.stops.count else { return }
        let from = trip.stops[index - 1], to = trip.stops[index]
        routeOptions = []
        routeOptionsLoading = true
        steering = false
        detent = .peek
        routeChoice = RouteChoice(from: from, to: to)
        // Frame the two ends of this drive.
        let midLat = (from.coordinate.lat + to.coordinate.lat) / 2
        let midLon = (from.coordinate.lon + to.coordinate.lon) / 2
        let span = max(8_000, Geo.distance(from.coordinate, to.coordinate) * 1.5)
        withAnimation {
            camera = .region(MKCoordinateRegion(center: Coordinate(lat: midLat, lon: midLon).cl, latitudinalMeters: span, longitudinalMeters: span))
        }
        Task {
            let found = await RouteService.alternatives(from: from.coordinate, to: to.coordinate, settings: trip.settings)
            routeOptionsLoading = false
            // Ignore the answer if the sheet was closed or another drive was opened meanwhile.
            if routeChoice?.to.id == to.id { routeOptions = found }
        }
    }

    /// Bend the route through the point under the crosshair.
    private func routeThroughCenter() {
        guard let center = mapCenter else {
            withAnimation { notice = "Move the map a little first, then try again" }
            return
        }
        Task {
            let described = await LocationService.describe(center)
            var stop = Stop(name: "Via point", coordinate: center, kind: .via)
            if described.name != "Current location" { stop.name = "Via \(described.name)" }
            store.addStop(stop, to: tripID)
            haptic += 1
            withAnimation { notice = "Route now goes through \(stop.name.replacingOccurrences(of: "Via ", with: ""))" }
        }
    }

    private func optimize() {
        guard let trip = store.trip(tripID) else { return }
        let better = Optimizer.optimized(trip.stops)
        if better.map(\.id) == trip.stops.map(\.id) {
            withAnimation { notice = "Your stops are already in a short order" }
            return
        }
        let saved = Optimizer.pathLength(trip.stops) - Optimizer.pathLength(better)
        store.update(tripID) { $0.stops = better }
        store.route(tripID)
        haptic += 1
        withAnimation { notice = "Reordered. Roughly \(Fmt.miles(saved)) shorter." }
    }
}

// MARK: - Plan tab

struct PlanTab: View {
    let trip: Trip
    let itinerary: Itinerary
    let routing: Bool
    var weather: [String: PlaceWeather] = [:]
    var onWeather: () -> Void = {}
    let onSelect: (Stop) -> Void
    let onAdd: () -> Void
    let onSmart: () -> Void
    let onAsk: () -> Void
    let onLeg: (Int) -> Void
    var onInsert: (Stop) -> Void = { _ in }
    let onMove: (IndexSet, Int) -> Void
    let onDelete: (IndexSet) -> Void
    let onRefresh: () -> Void

    private var alertStops: Int {
        trip.stops.filter { $0.kind != .via && !(weather[Weather.cacheKey($0.coordinate)]?.alerts.isEmpty ?? true) }.count
    }

    /// The forecast for the day this stop is reached.
    private func forecast(for row: ItineraryRow) -> DayWeather? {
        let stop = trip.stops[row.index]
        guard stop.kind != .via, let when = row.arrive ?? row.depart,
              let place = weather[Weather.cacheKey(stop.coordinate)] else { return nil }
        return Weather.day(when, in: place.days)
    }

    var body: some View {
        List {
            Button(action: onAsk) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                    Text("Ask: \"find the nearest gas station ahead\"")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "mic.fill").font(.footnote).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .plainRow(top: 2, bottom: 8)

            HStack(spacing: 10) {
                Button(action: onAdd) {
                    Label("Add stop", systemImage: "plus")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(.white)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(CardPressStyle())
                Button(action: onSmart) {
                    Label("Smart plan", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(Theme.accent)
                        .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(CardPressStyle())
            }
            .plainRow(top: 0, bottom: 8)

            if !routing && (itinerary.hasEstimates || itinerary.missingLegs > 0) {
                Button(action: onRefresh) {
                    HStack(spacing: 10) {
                        Image(systemName: "wifi.slash").foregroundStyle(.orange)
                        Text("Some drive times are estimates because the route couldn't be loaded. Tap to try again.")
                            .font(.footnote)
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .plainRow(top: 0, bottom: 8)
            }

            if alertStops > 0 {
                Button(action: onWeather) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        Text("Weather alerts are in force at \(Fmt.plural(alertStops, "stop")). Tap to read them.")
                            .font(.footnote)
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .plainRow(top: 0, bottom: 8)
            }

            if itinerary.roadNights > 0 {
                Button(action: onSmart) {
                    HStack(spacing: 10) {
                        Image(systemName: "moon.zzz.fill").foregroundStyle(.indigo)
                        Text("\(Fmt.plural(itinerary.roadNights, "night")) on the road \(itinerary.roadNights == 1 ? "has" : "have") no place to sleep yet. Smart plan can pick \(itinerary.roadNights == 1 ? "one" : "them").")
                            .font(.footnote)
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .plainRow(top: 0, bottom: 8)
            }

            ForEach(itinerary.longDays) { day in
                Button(action: onSmart) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        Text("Day \(day.day) has \(Fmt.duration(day.driveSeconds)) of driving. Smart plan can split it with an overnight stop.")
                            .font(.footnote)
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .plainRow(top: 0, bottom: 8)
            }

            ForEach(itinerary.rows) { row in
                StopRow(stop: trip.stops[row.index], row: row, day: itinerary.day(row.day),
                        isLast: row.index == trip.stops.count - 1, routing: routing,
                        legName: trip.legInto(row.index)?.name ?? "",
                        heldForName: row.heldFor.flatMap { $0 < trip.stops.count ? trip.stops[$0].name : nil } ?? "",
                        onSmart: onSmart,
                        forecast: forecast(for: row),
                        alertCount: weather[Weather.cacheKey(trip.stops[row.index].coordinate)]?.alerts.count ?? 0,
                        onWeather: onWeather,
                        onLeg: { onLeg(row.index) },
                        onInsert: { onInsert(trip.stops[row.index]) })
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(trip.stops[row.index]) }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 12))
            }
            .onMove(perform: onMove)
            .onDelete(perform: onDelete)

            Text(trip.stops.count > 1
                 ? "Press and hold a stop to drag it. Swipe left to remove it."
                 : "Add a destination to see your route.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .plainRow(top: 14, bottom: 30)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 8)
    }
}

private extension View {
    /// A list row with no separator, no background and tight insets.
    func plainRow(top: CGFloat, bottom: CGFloat) -> some View {
        self
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: top, leading: 16, bottom: bottom, trailing: 16))
    }
}

/// The picture for a stop, with the day's weather tucked into its corner.
struct StopPhoto: View {
    let stop: Stop
    var forecast: DayWeather? = nil
    var alertCount: Int = 0
    var size: CGFloat = 86
    var onWeather: () -> Void = {}

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let picture = PhotoStore.shared.image(for: stop.coordinate) {
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Rectangle().fill(Theme.color(for: stop.kind).gradient)
                        Image(systemName: stop.kind.symbol)
                            .font(.system(size: size * 0.3, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.9))
                    }
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            if forecast != nil || alertCount > 0 {
                WeatherChip(day: forecast, alerts: alertCount)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                    .padding(5)
                    .contentShape(Rectangle())
                    .onTapGesture { onWeather() }
            }
        }
        .task(id: PhotoStore.key(stop.coordinate)) {
            await PhotoStore.shared.load(stop.coordinate)
        }
    }
}

/// One stop in the plan: a day header when the day changes, the drive that
/// gets you here, then a card with the details on the left and the picture
/// on the right. A coloured line down the left ties the day together.
struct StopRow: View {
    let stop: Stop
    let row: ItineraryRow
    let day: DaySummary?
    let isLast: Bool
    let routing: Bool
    var legName: String = ""
    /// The stop whose arrive-by time the extra nights here are for.
    var heldForName: String = ""
    var onSmart: () -> Void = {}
    var forecast: DayWeather? = nil
    var alertCount: Int = 0
    var onWeather: () -> Void = {}
    var onLeg: () -> Void = {}
    /// Add a stop just before this one.
    var onInsert: () -> Void = {}

    private let rail: CGFloat = 30

    private var color: Color { Theme.dayColor(row.day) }

    /// A line worth the traveler's attention: a missed time, or what the weather means here.
    private var advisory: (text: String, good: Bool)? {
        if row.leavesBeforeArrival { return ("Your leave time is before you can get here", false) }
        if row.lateBy > 0, let target = stop.arriveBy {
            return ("\(Fmt.duration(row.lateBy)) later than your \(Fmt.time(target)) target", false)
        }
        if row.heldNights > 0 {
            let extra = row.heldNights == row.nights ? Fmt.plural(row.nights, "night") : "\(Fmt.plural(row.heldNights, "extra night"))"
            return ("\(extra) here so you reach \(heldForName.isEmpty ? "the next stop" : heldForName) on time", true)
        }
        if row.earlyBy >= 60, let target = stop.arriveBy {
            let sameDay = row.arrive.map { Calendar.current.isDate($0, inSameDayAs: target) } ?? true
            return ("\(Fmt.duration(row.earlyBy)) ahead of your \(sameDay ? "" : Fmt.dayDate(target) + " ")\(Fmt.time(target)) target", true)
        }
        if let forecast, let note = Weather.notes(forecast, kind: stop.kind).first {
            return (note, note.hasPrefix("Good"))
        }
        return nil
    }

    private var timeLine: String {
        if row.index == 0 {
            if let depart = row.depart { return "Leave \(Fmt.time(depart))" }
            return stop.address
        }
        guard row.routed, let arrive = row.arrive else {
            return routing ? "Finding the route…" : "Route not loaded"
        }
        var text = "Arrive \(Fmt.time(arrive))"
        if !isLast, stop.departAt != nil, let leave = row.depart, !row.leavesBeforeArrival {
            // A fixed leave time: say when, with the day if it is not today.
            let sameDay = Calendar.current.isDate(leave, inSameDayAs: arrive)
            text += " · leave \(sameDay ? "" : Fmt.dayDate(leave) + " ")\(Fmt.time(leave))"
        } else if row.nights > 0, !isLast, let leave = row.depart {
            text += " · leave \(Fmt.dayDate(leave)) \(Fmt.time(leave))"
        } else if row.nights == 0 && !isLast && stop.dwellMinutes > 0 {
            text += " · \(Fmt.duration(Double(stop.dwellMinutes) * 60)) stop"
        }
        return text
    }

    /// Small line above the name: what kind of stop, nights, cost.
    private var tagLine: String {
        var parts = [stop.kind.label.uppercased()]
        if row.nights > 0 { parts.append(Fmt.plural(row.nights, "night").uppercased()) }
        if stop.cost > 0 { parts.append(Fmt.money(stop.cost)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if row.roadNights > 0 {
                // A drive that runs over several days: the drive, the nights
                // still to place, then the day you arrive.
                drive
                roadNightsCard
                if let day { dayHeader(day) }
            } else {
                if row.startsDay, let day {
                    dayHeader(day)
                }
                if row.index > 0 {
                    drive
                }
            }
            if stop.kind == .via {
                viaLine
            } else {
                card
            }
        }
        .background(alignment: .leading) {
            // The day's line, behind the dots.
            Rectangle()
                .fill(color.opacity(0.35))
                .frame(width: 3)
                .padding(.leading, (rail - 3) / 2)
        }
    }

    private func dayHeader(_ day: DaySummary) -> some View {
        HStack(spacing: 10) {
            Text("\(day.day)")
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: rail, height: rail)
                .background(Theme.dayColor(day.day), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(Fmt.dayDate(day.date))
                    .font(Theme.title(20))
                Text(day.driveSeconds > 0
                     ? "Day \(day.day) · \(Fmt.duration(day.driveSeconds)) driving · \(Fmt.miles(day.meters))"
                     : "Day \(day.day) · no driving")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(day.overLimit ? Color.orange : Color.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.top, row.index == 0 ? 6 : 26)
        .padding(.bottom, 12)
    }

    private var drive: some View {
        HStack(spacing: 8) {
            // Add a stop on this drive, right here in the order.
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Theme.accent, in: Circle())
                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                .frame(width: rail, height: 34)
                .contentShape(Rectangle())
                .onTapGesture { onInsert() }
                .accessibilityLabel("Add a stop before \(stop.name)")
                .accessibilityAddTraits(.isButton)
            if row.routed {
                Label("\(row.estimated ? "about " : "")\(Fmt.duration(row.driveSeconds)) · \(Fmt.miles(row.driveMeters))\(legName.isEmpty ? "" : " · \(legName)")",
                      systemImage: "car.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if row.routed {
                Text("Routes")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.accent.opacity(0.13), in: Capsule())
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { onLeg() }
    }

    /// Nights the drive needs that have no stop yet.
    private var roadNightsCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.indigo)
                .frame(width: 20, height: 20)
                .background(Color(.systemBackground), in: Circle())
                .frame(width: rail)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(Fmt.plural(row.roadNights, "night")) on the way")
                        .font(.subheadline.weight(.semibold))
                    Text("This drive takes \(Fmt.plural(row.roadNights + 1, "day")) at your daily limit. No place picked yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text("Smart plan")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.indigo.opacity(0.13), in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.indigo.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            }
        }
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .onTapGesture { onSmart() }
    }

    private var dot: some View {
        ZStack {
            Circle().fill(Color(.systemBackground)).frame(width: 14, height: 14)
            Circle().stroke(color, lineWidth: 3).frame(width: 11, height: 11)
        }
        .frame(width: rail)
    }

    private var viaLine: some View {
        HStack(spacing: 8) {
            dot
            Image(systemName: stop.kind.symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(stop.name.hasPrefix("Via") ? stop.name : "Via \(stop.name)")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    private var card: some View {
        HStack(spacing: 8) {
            dot
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: stop.kind.symbol)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.color(for: stop.kind))
                        Text(tagLine)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(stop.name)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(timeLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .monospacedDigit()
                    if let advisory {
                        Text(advisory.text)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(advisory.good ? Color.green : Color.orange)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                StopPhoto(stop: stop, forecast: forecast, alertCount: alertCount, onWeather: onWeather)
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.07), radius: 7, y: 3)
        }
    }
}

// MARK: - Explore tab

struct ExploreTab: View {
    let selectedKind: StopKind?
    var searchTitle: String? = nil
    let results: [Place]
    let searching: Bool
    let added: Set<UUID>
    let selectedID: UUID?
    let hasRoute: Bool
    let onKind: (StopKind) -> Void
    var onSearch: () -> Void = {}
    var onClearSearch: () -> Void = {}
    let onAdd: (Place) -> Void
    let onFocus: (Place) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button(action: onSearch) {
                        Label("Search", systemImage: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .foregroundStyle(Theme.accent)
                            .background(Theme.accent.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    ForEach(StopKind.explorable, id: \.self) { kind in
                        let active = kind == selectedKind
                        Button {
                            onKind(kind)
                        } label: {
                            Label(kind.label, systemImage: kind.symbol)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 9)
                                .foregroundStyle(active ? Color.white : Color.primary)
                                .background(active ? AnyShapeStyle(Theme.color(for: kind)) : AnyShapeStyle(Color.primary.opacity(0.07)),
                                            in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }

            if let searchTitle {
                HStack(spacing: 8) {
                    Text("Results for \"\(searchTitle)\"")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(action: onClearSearch) {
                        Label("Clear", systemImage: "xmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }

            if !hasRoute && searchTitle == nil {
                ContentUnavailableView("No route yet", systemImage: "map",
                                       description: Text("Add a start and a destination, then explore what's along the way."))
            } else if selectedKind == nil && searchTitle == nil {
                ContentUnavailableView("What's along the way?", systemImage: "sparkle.magnifyingglass",
                                       description: Text("Pick a category, or tap Search and describe what you want, like \"halal Indian restaurants\"."))
            } else if results.isEmpty && searching {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text("Searching along your route…").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView("Nothing found", systemImage: "mappin.slash",
                                       description: Text(searchTitle == nil ? "No matches close to this route. Try another category." : "No matches close to this route. Try other words."))
            } else {
                List {
                    ForEach(results) { place in
                        HStack(spacing: 12) {
                            KindBadge(kind: place.kind, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(detail(place))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if added.contains(place.id) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(.green)
                            } else {
                                Button {
                                    onAdd(place)
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(Theme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                        .onTapGesture { onFocus(place) }
                        .listRowSeparator(.hidden)
                        .listRowBackground(place.id == selectedID ? Theme.accent.opacity(0.10) : Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    }
                    if searching {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Still searching further along…").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func detail(_ place: Place) -> String {
        var parts: [String] = []
        if hasRoute && place.offMeters < 80_000 {
            parts.append("Mile \(Int(Geo.miles(place.routeMeters)))")
            parts.append(place.detourMinutes <= 1 ? "on your route" : "about \(place.detourMinutes) min detour")
        }
        if !place.locality.isEmpty { parts.append(place.locality) }
        if parts.isEmpty { parts.append(place.address.isEmpty ? "Tap to see it on the map" : place.address) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Route options

struct RouteChoice: Identifiable {
    let id = UUID()
    let from: Stop
    let to: Stop
}

/// Lists the routes Apple Maps offers for one drive and lets the traveler pick.
struct RouteOptionsSheet: View {
    let choice: RouteChoice
    let options: [Leg]
    let loading: Bool
    let current: Leg?
    let onPick: (Leg) -> Void

    @Environment(\.dismiss) private var dismiss

    private func isCurrent(_ leg: Leg) -> Bool {
        guard let current else { return false }
        return abs(current.meters - leg.meters) < 200 && abs(current.seconds - leg.seconds) < 90
    }

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Finding routes…").foregroundStyle(.secondary)
                    }
                } else if options.isEmpty {
                    Label("No routes could be loaded. Check your connection and try again.", systemImage: "wifi.slash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    let fastest = options.map(\.seconds).min() ?? 0
                    ForEach(Array(options.enumerated()), id: \.offset) { _, leg in
                        Button {
                            onPick(leg)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(leg.name.isEmpty ? "Route" : "via \(leg.name)")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Color.primary)
                                    Text("\(Fmt.duration(leg.seconds)) · \(Fmt.miles(leg.meters))")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                Spacer(minLength: 6)
                                if leg.seconds - fastest < 60 {
                                    Text("Fastest")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.green)
                                } else {
                                    Text("+\(Fmt.duration(leg.seconds - fastest))")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.orange)
                                }
                                if isCurrent(leg) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    }
                    if options.count == 1 {
                        Text("Apple Maps offers only one route for this drive.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text("Want a road that isn't listed? Close this and use the Route through button on the map to pull the route through any point.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("\(choice.from.name) to \(choice.to.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
