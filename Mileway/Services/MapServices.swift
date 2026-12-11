import Foundation
import CoreLocation
import MapKit
import SwiftUI
import Observation

extension Coordinate {
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

    init(_ c: CLLocationCoordinate2D) {
        self.init(lat: c.latitude, lon: c.longitude)
    }
}

// MARK: - Routing

@MainActor
enum RouteService {
    /// Driving route between two points from Apple Maps. Falls back to a
    /// straight-line estimate when there is no connection.
    static func leg(from: Coordinate, to: Coordinate, settings: TripSettings) async -> Leg {
        if Geo.distance(from, to) < 5 {
            return Leg(from: from, to: to, meters: 0, seconds: 0, path: [from, to])
        }
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.cl))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.cl))
        request.transportType = .automobile
        request.tollPreference = settings.avoidTolls ? .avoid : .any
        request.highwayPreference = settings.avoidHighways ? .avoid : .any

        for attempt in 0..<2 {
            do {
                let response = try await MKDirections(request: request).calculate()
                guard let route = response.routes.first else { break }
                return await leg(from: from, to: to, route: route)
            } catch {
                // Apple Maps limits how fast an app may ask. Wait once, then try again.
                let throttled = (error as? MKError)?.code == .loadingThrottled
                if throttled && attempt == 0 {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                } else {
                    break
                }
            }
        }
        return estimate(from: from, to: to)
    }

    private static func leg(from: Coordinate, to: Coordinate, route: MKRoute) async -> Leg {
        let count = route.polyline.pointCount
        var coords = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(latitude: 0, longitude: 0), count: count)
        route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
        let raw = coords.map { Coordinate($0) }
        let path = await Task.detached(priority: .userInitiated) {
            Geo.simplify(raw, toleranceMeters: 35)
        }.value
        return Leg(from: from, to: to, meters: route.distance, seconds: route.expectedTravelTime,
                   path: path.count >= 2 ? path : [from, to], name: route.name)
    }

    /// Every route Apple Maps offers between two points (usually up to three),
    /// fastest first. Empty when offline.
    static func alternatives(from: Coordinate, to: Coordinate, settings: TripSettings) async -> [Leg] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.cl))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.cl))
        request.transportType = .automobile
        request.requestsAlternateRoutes = true
        request.tollPreference = settings.avoidTolls ? .avoid : .any
        request.highwayPreference = settings.avoidHighways ? .avoid : .any
        guard let response = try? await MKDirections(request: request).calculate() else { return [] }
        var legs: [Leg] = []
        for route in response.routes {
            legs.append(await leg(from: from, to: to, route: route))
        }
        return legs.sorted { $0.seconds < $1.seconds }
    }

    /// Roads are usually about 25% longer than the straight line; assume 55 mph.
    static func estimate(from: Coordinate, to: Coordinate) -> Leg {
        let meters = Geo.distance(from, to) * 1.25
        let seconds = Geo.miles(meters) / 55 * 3600
        return Leg(from: from, to: to, meters: meters, seconds: seconds, path: [from, to], estimated: true)
    }
}

// MARK: - Places

/// A real place found on the map, not yet part of a trip.
struct Place: Identifiable, Hashable {
    var id = UUID()
    var name: String
    var address: String = ""
    var locality: String = ""
    var coordinate: Coordinate
    var kind: StopKind = .waypoint
    var phone: String = ""
    var website: String = ""
    /// How far along the trip this place is, and how far off the road.
    var routeMeters: Double = 0
    var offMeters: Double = 0
    /// Apple's own record for the place, used to show its full info card.
    var mapItem: MKMapItem? = nil

    func asStop(kind override: StopKind? = nil) -> Stop {
        let k = override ?? kind
        return Stop(name: name, address: address, coordinate: coordinate, kind: k,
                    dwellMinutes: k.defaultDwellMinutes, phone: phone, website: website)
    }

    /// Rough extra minutes to leave the route, visit and come back.
    var detourMinutes: Int {
        Int((offMeters * 2 * 1.4 / 17.9 / 60).rounded())
    }
}

@MainActor
enum PlaceSearch {
    private static let categoryKinds: [MKPointOfInterestCategory: StopKind] = [
        .gasStation: .fuel, .evCharger: .charging,
        .restaurant: .food, .bakery: .food, .foodMarket: .food,
        .cafe: .coffee, .hotel: .lodging,
        .park: .park, .nationalPark: .park,
        .museum: .attraction, .amusementPark: .attraction, .zoo: .attraction,
        .aquarium: .attraction, .theater: .attraction, .stadium: .attraction, .beach: .attraction,
    ]

    static func place(from item: MKMapItem, kind: StopKind? = nil) -> Place {
        let pm = item.placemark
        var resolved = kind ?? .waypoint
        if kind == nil, let category = item.pointOfInterestCategory, let mapped = categoryKinds[category] {
            resolved = mapped
        }
        let name = item.name ?? pm.locality ?? "Pinned place"
        return Place(name: name, address: pm.title ?? "", locality: pm.locality ?? "",
                     coordinate: Coordinate(pm.coordinate), kind: resolved,
                     phone: item.phoneNumber ?? "", website: item.url?.absoluteString ?? "", mapItem: item)
    }

    /// Turn a search-as-you-type suggestion into places. A suggestion for one
    /// place gives one result; a "search nearby" suggestion such as "Indian
    /// Restaurants" gives every match around `center`.
    static func resolve(_ completion: MKLocalSearchCompletion, center: Coordinate? = nil, radiusMeters: Double = 30_000) async -> [Place] {
        let request = MKLocalSearch.Request(completion: completion)
        if let center {
            request.region = MKCoordinateRegion(center: center.cl, latitudinalMeters: radiusMeters * 2, longitudinalMeters: radiusMeters * 2)
        }
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        var places = response.mapItems.map { place(from: $0) }
        if let center {
            for i in places.indices { places[i].offMeters = Geo.distance(center, places[i].coordinate) }
            if places.count > 1 { places.sort { $0.offMeters < $1.offMeters } }
        }
        return Array(places.prefix(25))
    }

    /// Places around a point, nearest first. Searches for `query` when given
    /// (a brand or place name), otherwise for the kind of place.
    static func nearby(kind: StopKind, center: Coordinate, radiusMeters: Double, limit: Int, query: String? = nil) async -> [Place] {
        let request = MKLocalSearch.Request()
        let custom = (query ?? "").trimmingCharacters(in: .whitespaces)
        request.naturalLanguageQuery = custom.isEmpty ? kind.searchQuery : custom
        request.region = MKCoordinateRegion(center: center.cl, latitudinalMeters: radiusMeters * 2, longitudinalMeters: radiusMeters * 2)
        if custom.isEmpty { request.resultTypes = .pointOfInterest }
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        var places: [Place] = []
        for item in response.mapItems {
            // A named search keeps whatever kind Apple reports; a category search keeps the category.
            var p = place(from: item, kind: custom.isEmpty || kind != .waypoint ? kind : nil)
            p.offMeters = Geo.distance(center, p.coordinate)
            // Apple treats the region as a hint, so drop anything well outside it.
            if p.offMeters <= radiusMeters * 1.6 { places.append(p) }
        }
        places.sort { $0.offMeters < $1.offMeters }
        return Array(places.prefix(limit))
    }

    /// Find a named place (a city, an address, a landmark) anywhere, leaning
    /// towards the area the trip covers.
    static func lookup(_ query: String, around coordinates: [Coordinate]) async -> Place? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let minLat = coordinates.map(\.lat).min(), let maxLat = coordinates.map(\.lat).max(),
           let minLon = coordinates.map(\.lon).min(), let maxLon = coordinates.map(\.lon).max() {
            let center = Coordinate(lat: (minLat + maxLat) / 2, lon: (minLon + maxLon) / 2)
            let span = max(150_000, Geo.distance(Coordinate(lat: minLat, lon: minLon), Coordinate(lat: maxLat, lon: maxLon)) * 1.4)
            request.region = MKCoordinateRegion(center: center.cl, latitudinalMeters: span, longitudinalMeters: span)
        }
        guard let response = try? await MKLocalSearch(request: request).start(),
              let item = response.mapItems.first else { return nil }
        return place(from: item)
    }

    /// Search the whole length of a trip for one kind of place. Calls `onUpdate`
    /// with the growing list (in route order) as each stretch comes back.
    static func alongRoute(kind: StopKind, line: RouteLine, query: String? = nil, onUpdate: ([Place]) -> Void) async {
        guard !line.isEmpty else { return }
        let custom = !(query ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        let miles = Geo.miles(line.totalMeters)
        let count = max(2, min(8, Int(miles / 45) + 1))
        let spacing = line.totalMeters / Double(count)
        let radius = max(6_000, min(30_000, spacing / 2))
        let wide: Set<StopKind> = [.attraction, .park, .scenic, .lodging]
        // A specific request ("halal Indian restaurants") is worth a longer detour than "gas".
        let maxOff = wide.contains(kind) || custom ? 30_000.0 : 9_000.0

        var seen = Set<String>()
        var all: [Place] = []
        for sample in line.samples(count: count) {
            if Task.isCancelled { return }
            let found = await nearby(kind: kind, center: sample.coordinate, radiusMeters: custom ? max(radius, 20_000) : radius, limit: 10, query: query)
            if Task.isCancelled { return }
            for var p in found {
                let key = "\(p.name)|\(Int(p.coordinate.lat * 1000))|\(Int(p.coordinate.lon * 1000))"
                guard !seen.contains(key), let near = line.nearest(to: p.coordinate), near.offMeters <= maxOff else { continue }
                seen.insert(key)
                p.routeMeters = near.routeMeters
                p.offMeters = near.offMeters
                all.append(p)
            }
            all.sort { $0.routeMeters < $1.routeMeters }
            onUpdate(all)
        }
    }

    /// The place behind a point of interest tapped on the map.
    static func place(for feature: MapFeature) async -> Place? {
        let request = MKMapItemRequest(feature: feature)
        guard let item = try? await request.mapItem else { return nil }
        return place(from: item)
    }

    static func openDirections(to stop: Stop) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: stop.coordinate.cl))
        item.name = stop.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}

/// Search-as-you-type suggestions from Apple Maps.
@MainActor
@Observable
final class SearchCompleter: NSObject, MKLocalSearchCompleterDelegate {
    var results: [MKLocalSearchCompletion] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        // .query adds suggestions like "Indian Restaurants - Search Nearby".
        completer.resultTypes = [.address, .pointOfInterest, .query]
    }

    func update(_ text: String, near: Coordinate? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            results = []
            completer.cancel()
            return
        }
        if let near {
            completer.region = MKCoordinateRegion(center: near.cl, latitudinalMeters: 400_000, longitudinalMeters: 400_000)
        }
        completer.queryFragment = trimmed
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        Task { @MainActor in
            self.results = self.completer.results
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            self.results = []
        }
    }
}

// MARK: - Location

/// One-shot "where am I" for starting a trip from the current spot.
@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<Coordinate?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func current() async -> Coordinate? {
        guard continuation == nil else { return nil }
        return await withCheckedContinuation { c in
            continuation = c
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .denied, .restricted:
                finish(nil)
            default:
                manager.requestLocation()
            }
        }
    }

    private func finish(_ coordinate: Coordinate?) {
        continuation?.resume(returning: coordinate)
        continuation = nil
    }

    private func authorizationChanged() {
        guard continuation != nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            break
        case .denied, .restricted:
            finish(nil)
        default:
            manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.authorizationChanged() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let c = locations.last?.coordinate
        Task { @MainActor in self.finish(c.map { Coordinate($0) }) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    /// A readable name for a coordinate, such as "Grayson, GA".
    static func describe(_ c: Coordinate) async -> Place {
        var place = Place(name: "Current location", coordinate: c, kind: .start)
        let location = CLLocation(latitude: c.lat, longitude: c.lon)
        if let pm = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            let parts = [pm.locality, pm.administrativeArea].compactMap { $0 }
            if !parts.isEmpty {
                place.name = parts.joined(separator: ", ")
                place.address = "Current location"
                place.locality = pm.locality ?? ""
            }
        }
        return place
    }
}
