import SwiftUI

@main
struct MilewayApp: App {
    @State private var store = TripStore()

    var body: some Scene {
        WindowGroup {
            TripListView()
                .environment(store)
                .tint(Theme.accent)
        }
    }
}
