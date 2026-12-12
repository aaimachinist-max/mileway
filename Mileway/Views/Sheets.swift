import SwiftUI
import MapKit

// MARK: - Place search

/// Full-screen search for a city, address or place.
struct PlaceSearchSheet: View {
    let title: String
    var allowCurrentLocation: Bool = false
    var near: Coordinate? = nil
    /// Centre and reach of an "in this area" search. Nil hides that option.
    var center: Coordinate? = nil
    var radiusMeters: Double = 30_000
    var canSearchRoute: Bool = false
    /// Called with every match when a search finds more than one place.
    var onResults: (([Place], String) -> Void)? = nil
    /// Called when the traveler asks to search the whole route for the typed words.
    var onRouteSearch: ((String) -> Void)? = nil
    /// One drive of the trip. When set, the sheet can search along just that
    /// drive, by category or by description, and list what it finds.
    var driveLine: RouteLine? = nil
    let onPick: (Place) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var completer = SearchCompleter()
    @State private var locator = LocationService()
    @State private var text = ""
    @State private var busy = false
    @State private var message: String?
    @FocusState private var focused: Bool
    /// Places found along the drive, nearest the start of it first.
    @State private var found: [Place] = []
    @State private var foundTitle: String?
    @State private var searchingDrive = false
    @State private var driveTask: Task<Void, Never>?

    private var canSearchDrive: Bool { !(driveLine?.isEmpty ?? true) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(onResults == nil && !canSearchDrive ? "City, address or place" : "Place, address, or \"halal Indian restaurants\"", text: $text)
                        .focused($focused)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit {
                            if !query.isEmpty, canSearchDrive { searchDrive(kind: .waypoint, words: query) }
                            else if !query.isEmpty, onResults != nil, center != nil { searchArea() }
                        }
                    if !text.isEmpty {
                        Button {
                            text = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if canSearchDrive {
                    // One tap for the usual things to look for on a drive.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(StopKind.explorable, id: \.self) { kind in
                                Button {
                                    focused = false
                                    searchDrive(kind: kind, words: nil)
                                } label: {
                                    Label(kind.label, systemImage: kind.symbol)
                                        .font(.footnote.weight(.semibold))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .foregroundStyle(Color.primary)
                                        .background(Color.primary.opacity(0.07), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                    }
                }

                List {
                    if let message {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if allowCurrentLocation && text.isEmpty {
                        Button {
                            useCurrentLocation()
                        } label: {
                            Label("Current location", systemImage: "location.fill")
                                .font(.body.weight(.medium))
                        }
                    }
                    if !query.isEmpty, onResults != nil, center != nil {
                        Button {
                            searchArea()
                        } label: {
                            Label("Search \"\(query)\" in this area", systemImage: "magnifyingglass.circle.fill")
                                .font(.body.weight(.semibold))
                        }
                    }
                    if !query.isEmpty, canSearchRoute, let onRouteSearch {
                        Button {
                            onRouteSearch(query)
                            dismiss()
                        } label: {
                            Label("Search \"\(query)\" along my route", systemImage: "road.lanes")
                                .font(.body.weight(.semibold))
                        }
                    }
                    if !query.isEmpty, canSearchDrive {
                        Button {
                            focused = false
                            searchDrive(kind: .waypoint, words: query)
                        } label: {
                            Label("Search \"\(query)\" along this drive", systemImage: "road.lanes")
                                .font(.body.weight(.semibold))
                        }
                    }
                    if let foundTitle {
                        Section {
                            ForEach(found) { place in
                                Button {
                                    onPick(place)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(place.name)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(Color.primary)
                                            Text("\(Fmt.miles(place.routeMeters)) into this drive · \(Fmt.miles(place.offMeters)) off the road")
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                                .monospacedDigit()
                                            if !place.address.isEmpty {
                                                Text(place.address)
                                                    .font(.caption)
                                                    .foregroundStyle(.tertiary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "plus.circle.fill")
                                            .font(.title3)
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                            }
                            if searchingDrive {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("Looking further along the drive…").font(.footnote).foregroundStyle(.secondary)
                                }
                            } else if found.isEmpty {
                                Text("Nothing found along this drive. Try other words.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } header: {
                            Text("\(foundTitle) along this drive")
                        }
                    }
                    ForEach(foundTitle == nil ? completer.results : [], id: \.self) { result in
                        Button {
                            pick(result)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Color.primary)
                                if !result.subtitle.isEmpty {
                                    Text(result.subtitle)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .overlay {
                    if busy {
                        ProgressView().controlSize(.large)
                    } else if text.isEmpty && !allowCurrentLocation && foundTitle == nil {
                        ContentUnavailableView("Search the map", systemImage: "map",
                                               description: Text(canSearchDrive
                                                                 ? "Type a place or address, describe what you want, or tap a category to see what is along this drive."
                                                                 : "Type a city, an address, or the name of a place."))
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: text) { _, new in
                message = nil
                // Typing again goes back to suggestions.
                driveTask?.cancel()
                searchingDrive = false
                foundTitle = nil
                found = []
                completer.update(new, near: near)
            }
            .onAppear { focused = true }
            .onDisappear { driveTask?.cancel() }
            .disabled(busy)
        }
    }

    private var query: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pick(_ result: MKLocalSearchCompletion) {
        busy = true
        Task {
            let places = await PlaceSearch.resolve(result, center: center ?? near, radiusMeters: radiusMeters)
            busy = false
            if places.count > 1, let onResults {
                // A "search nearby" suggestion: hand back every match.
                onResults(places, result.title)
                dismiss()
            } else if let place = places.first {
                onPick(place)
                dismiss()
            } else {
                message = "Couldn't load that place. Check your connection and try again."
            }
        }
    }

    /// Look along this one drive, for a kind of place or for the typed words.
    private func searchDrive(kind: StopKind, words: String?) {
        guard let driveLine, !driveLine.isEmpty else { return }
        driveTask?.cancel()
        found = []
        foundTitle = words.map { "\"\($0)\"" } ?? kind.label
        searchingDrive = true
        driveTask = Task {
            await PlaceSearch.alongRoute(kind: kind, line: driveLine, query: words) { places in
                found = places
            }
            if !Task.isCancelled { searchingDrive = false }
        }
    }

    /// Search the visible map area for the typed words, as a description rather than a name.
    private func searchArea() {
        guard let center, let onResults else { return }
        let words = query
        busy = true
        Task {
            var places = await PlaceSearch.nearby(kind: .waypoint, center: center, radiusMeters: radiusMeters, limit: 25, query: words)
            if places.isEmpty {
                // Nothing in view: look further out before giving up.
                places = await PlaceSearch.nearby(kind: .waypoint, center: center, radiusMeters: max(60_000, radiusMeters * 3), limit: 25, query: words)
            }
            busy = false
            if places.isEmpty {
                message = "Nothing found for \"\(words)\" around here. Try other words, or search along your route."
            } else {
                onResults(places, words)
                dismiss()
            }
        }
    }

    private func useCurrentLocation() {
        busy = true
        Task {
            if let c = await locator.current() {
                let place = await LocationService.describe(c)
                busy = false
                onPick(place)
                dismiss()
            } else {
                busy = false
                message = "Location isn't available. Allow it in Settings, or type where you're starting."
            }
        }
    }
}

// MARK: - New trip

struct NewTripSheet: View {
    let onCreate: (Trip) -> Void

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var from: Place?
    @State private var to: Place?
    @State private var date = Date()
    @State private var roundTrip = false
    @State private var adults = 2
    @State private var kids = 0
    @State private var theme = Int.random(in: 0..<Theme.palettes.count)
    @State private var picking: Field?

    enum Field: String, Identifiable {
        case from, to
        var id: String { rawValue }
    }

    private var autoName: String {
        guard let to else { return "My road trip" }
        return roundTrip ? "\(to.name) and back" : "\(to.name) trip"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Route") {
                    placeRow("Start", symbol: "flag.fill", place: from, kind: .start) { picking = .from }
                    placeRow("Destination", symbol: "flag.checkered", place: to, kind: .destination) { picking = .to }
                    Toggle("Round trip", isOn: $roundTrip)
                }
                Section("When and who") {
                    DatePicker("Leaving", selection: $date, displayedComponents: .date)
                    Stepper("Adults: \(adults)", value: $adults, in: 1...12)
                    Stepper("Kids: \(kids)", value: $kids, in: 0...12)
                }
                Section("Name and color") {
                    TextField(autoName, text: $name)
                    HStack(spacing: 12) {
                        ForEach(Theme.palettes.indices, id: \.self) { i in
                            Circle()
                                .fill(Theme.gradient(i))
                                .frame(width: 34, height: 34)
                                .overlay {
                                    if i == theme {
                                        Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                                    }
                                }
                                .onTapGesture { theme = i }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Text("You can add as many stops as you like once the trip is open.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("New trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .fontWeight(.semibold)
                        .disabled(from == nil || to == nil)
                }
            }
            .onAppear {
                adults = store.defaults.adults
                kids = store.defaults.kids
            }
            .sheet(item: $picking) { field in
                PlaceSearchSheet(title: field == .from ? "Starting from" : "Going to",
                                 allowCurrentLocation: field == .from,
                                 near: from?.coordinate) { place in
                    if field == .from { from = place } else { to = place }
                }
            }
        }
    }

    private func placeRow(_ label: String, symbol: String, place: Place?, kind: StopKind, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                KindBadge(kind: kind, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.caption).foregroundStyle(.secondary)
                    Text(place?.name ?? "Choose")
                        .font(.body.weight(.medium))
                        .foregroundStyle(place == nil ? Theme.accent : Color.primary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
    }

    private func create() {
        guard let from, let to else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var trip = Trip(name: trimmed.isEmpty ? autoName : trimmed, startDate: date)
        trip.settings = store.defaults
        trip.settings.adults = adults
        trip.settings.kids = kids
        trip.theme = theme
        var start = from.asStop(kind: .start)
        start.dwellMinutes = 0
        var end = to.asStop(kind: roundTrip ? .waypoint : .destination)
        end.dwellMinutes = roundTrip ? 60 : 0
        trip.stops = [start, end]
        if roundTrip {
            var home = from.asStop(kind: .destination)
            home.dwellMinutes = 0
            trip.stops.append(home)
        }
        onCreate(trip)
        dismiss()
    }
}

// MARK: - Settings

/// The assumptions behind the plan and the budget. Shared by a trip's
/// settings and the app-wide defaults.
struct SettingsSections: View {
    @Binding var settings: TripSettings

    private var departure: Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(settings.departMinutes) * 60)
            },
            set: { new in
                let c = Calendar.current.dateComponents([.hour, .minute], from: new)
                settings.departMinutes = (c.hour ?? 8) * 60 + (c.minute ?? 0)
            }
        )
    }

    var body: some View {
        Section("Travelers") {
            Stepper("Adults: \(settings.adults)", value: $settings.adults, in: 1...12)
            Stepper("Kids: \(settings.kids)", value: $settings.kids, in: 0...12)
            Stepper("Hotel rooms: \(settings.rooms)", value: $settings.rooms, in: 1...6)
        }
        Section {
            DatePicker("Start driving at", selection: departure, displayedComponents: .hourAndMinute)
            VStack(alignment: .leading) {
                Text("Most driving in a day: \(Fmt.duration(settings.maxDriveHoursPerDay * 3600))")
                Slider(value: $settings.maxDriveHoursPerDay, in: 2...14, step: 0.5)
            }
            VStack(alignment: .leading) {
                Text("Take a break every \(Fmt.duration(settings.breakEveryHours * 3600))")
                Slider(value: $settings.breakEveryHours, in: 1...5, step: 0.5)
            }
        } header: {
            Text("Pace")
        } footer: {
            Text("Smart plan uses these to place meals, breaks and overnight stops.")
        }
        Section("Vehicle") {
            NumberField(label: "Fuel economy", value: $settings.mpg, suffix: "mpg")
            NumberField(label: "Gas price", value: $settings.gasPrice, prefix: "$", suffix: "/gal")
            NumberField(label: "Range on a full tank", value: $settings.tankRangeMiles, suffix: "mi")
        }
        Section("Daily costs") {
            NumberField(label: "Hotel, per room per night", value: $settings.lodgingPerNight, prefix: "$")
            NumberField(label: "Food, per person per day", value: $settings.foodPerPersonPerDay, prefix: "$")
        }
        Section("Roads") {
            Toggle("Avoid tolls", isOn: $settings.avoidTolls)
            Toggle("Avoid highways", isOn: $settings.avoidHighways)
        }
    }
}

struct TripSettingsSheet: View {
    let tripID: UUID

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft = TripSettings()
    @State private var name = ""
    @State private var date = Date()
    @State private var theme = 0
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Trip") {
                    TextField("Trip name", text: $name)
                    DatePicker("Leaving", selection: $date, displayedComponents: .date)
                    HStack(spacing: 12) {
                        ForEach(Theme.palettes.indices, id: \.self) { i in
                            Circle()
                                .fill(Theme.gradient(i))
                                .frame(width: 34, height: 34)
                                .overlay {
                                    if i == theme {
                                        Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                                    }
                                }
                                .onTapGesture { theme = i }
                        }
                    }
                    .padding(.vertical, 4)
                }
                SettingsSections(settings: $draft)
                Section {
                    Button("Use these for new trips too") {
                        store.setDefaults(draft)
                    }
                }
            }
            .navigationTitle("Trip settings")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { apply() }.fontWeight(.semibold)
                }
            }
            .onAppear {
                guard !loaded, let trip = store.trip(tripID) else { return }
                loaded = true
                draft = trip.settings
                name = trip.name
                date = trip.startDate
                theme = trip.theme
            }
        }
    }

    private func apply() {
        guard let before = store.trip(tripID) else { dismiss(); return }
        let roadsChanged = before.settings.avoidTolls != draft.avoidTolls || before.settings.avoidHighways != draft.avoidHighways
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        store.update(tripID) { t in
            t.settings = draft
            t.startDate = date
            t.theme = theme
            if !trimmed.isEmpty { t.name = trimmed }
        }
        if roadsChanged { store.route(tripID, force: true, resetChoices: true) }
        dismiss()
    }
}

struct DefaultsSheet: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft = TripSettings()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("These are the starting values for every new trip. Each trip can still have its own.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                SettingsSections(settings: $draft)
                Section("About") {
                    LabeledContent("Trips saved", value: "\(store.trips.count)")
                    Text("Everything stays on this iPhone. There is no account and no server. Maps, routes and places come from Apple Maps.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("My defaults")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.setDefaults(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                draft = store.defaults
            }
        }
    }
}

// MARK: - Stop editor

struct StopEditorSheet: View {
    let tripID: UUID
    let original: Stop
    /// Nights the plan adds here to meet a later arrive-by time.
    let heldNights: Int

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var draft: Stop
    @State private var overnight: Bool
    @State private var fixedLeave: Bool
    @State private var leaveAt: Date
    @State private var fixedArrive: Bool
    @State private var arriveAt: Date

    /// `plannedArrive` and `plannedLeave` are what the plan currently works out
    /// for this stop; they are the starting values when a time is first fixed.
    init(tripID: UUID, stop: Stop, plannedArrive: Date? = nil, plannedLeave: Date? = nil, heldNights: Int = 0) {
        self.heldNights = heldNights
        self.tripID = tripID
        self.original = stop
        _draft = State(initialValue: stop)
        _overnight = State(initialValue: stop.nights > 0)
        _fixedLeave = State(initialValue: stop.departAt != nil)
        _leaveAt = State(initialValue: stop.departAt ?? plannedLeave ?? plannedArrive ?? Date())
        _fixedArrive = State(initialValue: stop.arriveBy != nil)
        _arriveAt = State(initialValue: stop.arriveBy ?? plannedArrive ?? Date())
    }

    private var isLast: Bool {
        store.trip(tripID)?.stops.last?.id == original.id
    }

    private var isFirst: Bool {
        store.trip(tripID)?.stops.first?.id == original.id
    }

    /// Start, stop and destination all show as a plain "Stop"; the trip
    /// relabels them by position.
    private var kindBinding: Binding<StopKind> {
        Binding(get: { draft.kind.isPositional ? .waypoint : draft.kind },
                set: { draft.kind = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        KindBadge(kind: draft.kind, size: 40)
                        TextField("Name", text: $draft.name)
                            .font(.title3.weight(.semibold))
                    }
                    if !draft.address.isEmpty {
                        Text(draft.address).font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker("Type", selection: kindBinding) {
                        // The plain choice is named for where the stop sits in the trip.
                        Label(isFirst ? "Start" : isLast ? "Destination" : "Stop",
                              systemImage: (isFirst ? StopKind.start : isLast ? StopKind.destination : StopKind.waypoint).symbol)
                            .tag(StopKind.waypoint)
                        if draft.kind == .via {
                            Label(StopKind.via.label, systemImage: StopKind.via.symbol).tag(StopKind.via)
                        }
                        ForEach(StopKind.explorable, id: \.self) { kind in
                            Label(kind.label, systemImage: kind.symbol).tag(kind)
                        }
                    }
                }

                if isFirst {
                    Section {
                        Toggle("Set when the trip leaves", isOn: $fixedLeave.animation())
                        if fixedLeave {
                            DatePicker("Leave", selection: $leaveAt, displayedComponents: [.date, .hourAndMinute])
                        }
                    } header: {
                        Text("Leaving")
                    } footer: {
                        Text(fixedLeave ? "The whole plan starts from this date and time." : "Uses the trip's start date and your usual start time.")
                    }
                } else {
                    Section {
                        Toggle("Arrive by a set time", isOn: $fixedArrive.animation())
                        if fixedArrive {
                            DatePicker("Arrive by", selection: $arriveAt, displayedComponents: [.date, .hourAndMinute])
                        }
                        if !isLast {
                            Toggle("Leave at a set time", isOn: $fixedLeave.animation())
                            if fixedLeave {
                                DatePicker("Leave", selection: $leaveAt, displayedComponents: [.date, .hourAndMinute])
                            }
                        }
                        if isLast || !fixedLeave {
                            Toggle("Stay overnight", isOn: $overnight.animation())
                                .onChange(of: overnight) { _, on in
                                    if on && draft.nights < 1 { draft.nights = 1 }
                                }
                            if overnight {
                                Stepper("Nights: \(max(1, draft.nights))", value: $draft.nights, in: 1...30)
                            } else if !isLast {
                                Stepper("Stop for \(Fmt.duration(Double(draft.dwellMinutes) * 60))", value: $draft.dwellMinutes, in: 0...720, step: 15)
                            }
                        }
                    } header: {
                        Text("Time here")
                    } footer: {
                        if fixedLeave && !isLast {
                            Text("How long you stay, and any nights, follow from the leave time.")
                        } else if heldNights > 0 {
                            Text("The plan adds \(Fmt.plural(heldNights, "night")) here so a later stop is reached on its arrive-by day. Set a leave time here to decide it yourself.")
                        } else if fixedArrive {
                            Text("If the plan gets here a day or more early, the spare days are spent at the last place you stay before this. You get a warning if you would be late.")
                        }
                    }
                }

                Section {
                    NumberField(label: overnight ? "Price for the stay" : "Cost here", value: $draft.cost, prefix: "$")
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...6)
                } header: {
                    Text("Cost and notes")
                } footer: {
                    if overnight {
                        Text("Leave the price empty to use your nightly hotel rate.")
                    }
                }

                Section {
                    Button {
                        PlaceSearch.openDirections(to: draft)
                    } label: {
                        Label("Directions in Apple Maps", systemImage: "arrow.triangle.turn.up.right.circle.fill")
                    }
                    if !draft.phone.isEmpty, let url = URL(string: "tel:" + draft.phone.filter { $0.isNumber || $0 == "+" }) {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Call \(draft.phone)", systemImage: "phone.fill")
                        }
                    }
                    if !draft.website.isEmpty, let url = URL(string: draft.website) {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Website", systemImage: "safari.fill")
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        store.update(tripID) { t in t.stops.removeAll { $0.id == original.id } }
                        store.route(tripID)
                        dismiss()
                    } label: {
                        Label("Remove from trip", systemImage: "trash")
                    }
                }
            }
            .navigationTitle(draft.kind.label)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { apply() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func apply() {
        var stop = draft
        stop.nights = overnight ? max(1, draft.nights) : 0
        stop.departAt = fixedLeave && !isLast ? leaveAt : nil
        stop.arriveBy = fixedArrive && !isFirst ? arriveAt : nil
        if stop.name.trimmingCharacters(in: .whitespaces).isEmpty { stop.name = original.name }
        store.update(tripID) { t in
            if let i = t.stops.firstIndex(where: { $0.id == original.id }) { t.stops[i] = stop }
        }
        dismiss()
    }
}

// MARK: - Send a trip

struct SharedTripFile: Identifiable {
    let id = UUID()
    let url: URL
    let tripName: String
}

/// Hands the whole trip to someone else who has Mileway.
struct SendTripSheet: View {
    let file: SharedTripFile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(Theme.gradient(0), in: Circle())
                    .padding(.top, 8)
                Text("Send \(file.tripName)")
                    .font(Theme.title(22))
                    .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 10) {
                    Label("Goes by Messages, AirDrop, Mail or any app", systemImage: "paperplane.fill")
                    Label("They tap the file and choose Mileway to open it", systemImage: "hand.tap.fill")
                    Label("They get every stop, the route, times and budget", systemImage: "map.fill")
                    Label("It's a copy: later changes on either phone aren't synced", systemImage: "doc.on.doc.fill")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

                ShareLink(item: file.url) {
                    Label("Choose who to send it to", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .foregroundStyle(.white)
                        .background(Theme.gradient(0), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                Text("They need Mileway installed first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("Send trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Share the itinerary as a message

/// The trip as a text for someone without Mileway: addresses and links that
/// open each stop in their own maps app.
struct ShareItinerarySheet: View {
    let trip: Trip
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shareMapLinks") private var linksChoice = Export.MapLinks.both.rawValue
    @AppStorage("shareBudget") private var includeBudget = false

    private var links: Export.MapLinks { Export.MapLinks(rawValue: linksChoice) ?? .both }
    private var message: String { Export.message(trip, links: links, includeBudget: includeBudget) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Map links", selection: $linksChoice) {
                        ForEach(Export.MapLinks.allCases) { choice in
                            Text(choice.rawValue).tag(choice.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Include the budget", isOn: $includeBudget)
                } header: {
                    Text("Map links for each stop")
                } footer: {
                    Text("They don't need Mileway. Each stop has its address and a link that opens it in their maps app. Google Maps links work on iPhone and Android.")
                }

                Section {
                    ShareLink(item: message) {
                        Label("Send by Messages, WhatsApp or another app", systemImage: "square.and.arrow.up")
                            .font(.headline)
                    }
                    Button {
                        UIPasteboard.general.string = message
                        dismiss()
                    } label: {
                        Label("Copy the message", systemImage: "doc.on.doc")
                    }
                }

                Section("What they get") {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Share itinerary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
    }
}
