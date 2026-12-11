import Foundation
import Observation

/// All trips, saved as one JSON file on the phone. No account, no server.
@MainActor
@Observable
final class TripStore {
    private(set) var trips: [Trip] = []
    private(set) var defaults = TripSettings()
    /// Trips whose route is being fetched right now.
    private(set) var routing: Set<UUID> = []

    @ObservationIgnored private var pending: Set<UUID> = []
    @ObservationIgnored private var pendingForce: Set<UUID> = []
    @ObservationIgnored private var pendingReset: Set<UUID> = []
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let defaultsKey = "defaultTripSettings"

    init() {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("trips.json")

        if let data = try? Data(contentsOf: fileURL) {
            if let saved = try? JSONDecoder().decode([Trip].self, from: data) {
                trips = saved
            } else {
                // Never overwrite a file we could not read: set it aside instead.
                let aside = dir.appendingPathComponent("trips-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? fm.moveItem(at: fileURL, to: aside)
            }
        }
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode(TripSettings.self, from: data) {
            defaults = saved
        }
    }

    // MARK: Reading

    func trip(_ id: UUID) -> Trip? { trips.first { $0.id == id } }

    var sortedTrips: [Trip] { trips.sorted { $0.updatedAt > $1.updatedAt } }

    func isRouting(_ id: UUID) -> Bool { routing.contains(id) }

    // MARK: Changing

    func add(_ trip: Trip) {
        var t = trip
        t.normalizeKinds()
        trips.append(t)
        save()
        route(t.id)
    }

    func update(_ id: UUID, _ body: (inout Trip) -> Void) {
        guard let i = trips.firstIndex(where: { $0.id == id }) else { return }
        var t = trips[i]
        body(&t)
        t.normalizeKinds()
        t.updatedAt = Date()
        trips[i] = t
        save()
    }

    func delete(_ id: UUID) {
        trips.removeAll { $0.id == id }
        save()
    }

    @discardableResult
    func duplicate(_ id: UUID) -> UUID? {
        guard let original = trip(id) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = original.name + " copy"
        copy.stops = original.stops.map { var s = $0; s.id = UUID(); return s }
        copy.createdAt = Date()
        copy.updatedAt = Date()
        trips.append(copy)
        save()
        return copy.id
    }

    /// Put a stop where it adds the least driving, then route to it.
    func addStop(_ stop: Stop, to id: UUID) {
        update(id) { t in
            let i = Optimizer.insertionIndex(in: t.stops, for: stop.coordinate)
            t.stops.insert(stop, at: i)
        }
        route(id)
    }

    // MARK: Sharing

    /// Write the trip to a temporary file ready to hand to the share sheet.
    func exportFile(_ id: UUID) -> URL? {
        guard let trip = trip(id), let data = TripShare.encode(trip) else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shared-trips", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(TripShare.fileName(for: trip))
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Add a trip someone sent. Returns the new trip's id, or nil if the data is not a Mileway trip.
    @discardableResult
    func importTrip(from data: Data) -> UUID? {
        guard let trip = TripShare.decode(data) else { return nil }
        trips.append(trip)
        save()
        // Fills in any legs the sender had not routed; routed legs arrive in the file.
        route(trip.id)
        return trip.id
    }

    func setDefaults(_ settings: TripSettings) {
        defaults = settings
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(trips) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Routing

    /// Fetch any legs the trip is missing. `force` re-fetches every leg except
    /// routes the traveler picked by hand; `resetChoices` re-fetches those too.
    func route(_ id: UUID, force: Bool = false, resetChoices: Bool = false) {
        Task { await routeNow(id, force: force, resetChoices: resetChoices) }
    }

    /// Use a route the traveler chose for one leg.
    func setLeg(_ id: UUID, leg: Leg) {
        guard let index = trips.firstIndex(where: { $0.id == id }) else { return }
        var chosen = leg
        chosen.picked = true
        chosen.estimated = false
        trips[index].legs.removeAll { $0.from.isSame(leg.from) && $0.to.isSame(leg.to) }
        trips[index].legs.append(chosen)
        trips[index].updatedAt = Date()
        save()
    }

    func routeNow(_ id: UUID, force: Bool = false, resetChoices: Bool = false) async {
        if routing.contains(id) {
            // A pass is already running; ask it to go round again when it finishes.
            pending.insert(id)
            if force { pendingForce.insert(id) }
            if resetChoices { pendingReset.insert(id) }
            return
        }
        routing.insert(id)
        var forceThisPass = force
        var resetThisPass = resetChoices
        repeat {
            pending.remove(id)
            if pendingForce.remove(id) != nil { forceThisPass = true }
            if pendingReset.remove(id) != nil { resetThisPass = true }
            await routePass(id, force: forceThisPass || resetThisPass, resetChoices: resetThisPass)
            forceThisPass = false
            resetThisPass = false
        } while pending.contains(id)
        routing.remove(id)

        if let i = trips.firstIndex(where: { $0.id == id }) {
            trips[i].pruneLegs()
            save()
        }
    }

    private func routePass(_ id: UUID, force: Bool, resetChoices: Bool) async {
        guard let snapshot = trip(id), snapshot.stops.count >= 2 else { return }
        for i in snapshot.stops.indices.dropFirst() {
            let a = snapshot.stops[i - 1].coordinate
            let b = snapshot.stops[i].coordinate
            if let existing = trip(id)?.leg(from: a, to: b) {
                if !force && !existing.estimated { continue }
                // A hand-picked route survives a refresh.
                if existing.picked && !resetChoices { continue }
            }

            let leg = await RouteService.leg(from: a, to: b, settings: snapshot.settings)

            guard let index = trips.firstIndex(where: { $0.id == id }) else { return }
            let existing = trips[index].leg(from: a, to: b)
            // Offline guesses never replace a real route we already have.
            if leg.estimated, let existing, !existing.estimated { continue }
            trips[index].legs.removeAll { $0.from.isSame(a) && $0.to.isSame(b) }
            trips[index].legs.append(leg)
            save()
        }
    }
}
