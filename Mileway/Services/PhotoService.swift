import Foundation
import MapKit
import Observation
import UIKit

/// A picture for each stop, from Apple Maps: a street-level Look Around
/// image where Apple has one, otherwise a satellite view. Free, no key.
/// Pictures are kept on the phone so they load once.
@MainActor
@Observable
final class PhotoStore {
    static let shared = PhotoStore()

    private(set) var images: [String: UIImage] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private var missing: Set<String> = []
    @ObservationIgnored private let folder: URL

    init() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        folder = caches.appendingPathComponent("stop-photos", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    static func key(_ c: Coordinate) -> String {
        String(format: "%.4f_%.4f", c.lat, c.lon)
    }

    func image(for c: Coordinate) -> UIImage? {
        images[PhotoStore.key(c)]
    }

    func load(_ c: Coordinate) async {
        let key = PhotoStore.key(c)
        guard images[key] == nil, !inFlight.contains(key), !missing.contains(key) else { return }
        inFlight.insert(key)
        defer { inFlight.remove(key) }

        let file = folder.appendingPathComponent(key + ".jpg")
        if let data = try? Data(contentsOf: file), let saved = UIImage(data: data) {
            images[key] = saved
            return
        }
        var picture = await PhotoStore.lookAround(c)
        if picture == nil { picture = await PhotoStore.satellite(c) }
        guard let picture else {
            // Offline or nothing available: try again next launch.
            missing.insert(key)
            return
        }
        images[key] = picture
        if let data = picture.jpegData(compressionQuality: 0.8) {
            try? data.write(to: file, options: .atomic)
        }
    }

    private static let side: CGFloat = 220

    /// Street-level picture of the spot, where Apple has Look Around coverage.
    private static func lookAround(_ c: Coordinate) async -> UIImage? {
        let scene: MKLookAroundScene? = await withCheckedContinuation { continuation in
            let request = MKLookAroundSceneRequest(coordinate: c.cl)
            request.getSceneWithCompletionHandler { scene, _ in
                continuation.resume(returning: scene)
            }
        }
        guard let scene else { return nil }
        return await withCheckedContinuation { continuation in
            let options = MKLookAroundSnapshotter.Options()
            options.size = CGSize(width: side, height: side)
            let snapshotter = MKLookAroundSnapshotter(scene: scene, options: options)
            snapshotter.getSnapshotWithCompletionHandler { snapshot, _ in
                continuation.resume(returning: snapshot?.image)
            }
        }
    }

    /// Satellite picture of the area around the spot.
    private static func satellite(_ c: Coordinate) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = MKMapSnapshotter.Options()
            options.region = MKCoordinateRegion(center: c.cl, latitudinalMeters: 1_400, longitudinalMeters: 1_400)
            options.size = CGSize(width: side, height: side)
            options.preferredConfiguration = MKImageryMapConfiguration()
            MKMapSnapshotter(options: options).start { snapshot, _ in
                continuation.resume(returning: snapshot?.image)
            }
        }
    }
}
