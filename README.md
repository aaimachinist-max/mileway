# Mileway

A road trip planner for iPhone. Native SwiftUI, Apple Maps for routes and places, everything saved on the phone. No account, no server, no paid APIs.

## What it does

- **Unlimited stops.** Add any place; it drops into the route where it adds the least driving. Drag to reorder, swipe to remove.
- **Smart plan.** Drives the trip in five-minute steps using your pace and suggests where to stop for lunch, dinner, fuel, a stretch (playgrounds first when kids are along) and the night, then offers real places at each point.
- **Explore.** Search the whole length of the route for gas, food, coffee, attractions, parks, playgrounds, scenic views, rest areas, hotels and EV charging, with the mile marker and detour for each.
- **Budget.** Gas from your mpg and price, hotels from nights and rooms, food per person per day, costs on stops, and one-off expenses. Total, per person and per day.
- **Day by day.** Arrival and departure times, a color per day on the map, and a warning when a day runs past your limit.
- **Offline.** Trips, stops, times, costs and the route line are stored on the phone. Without a connection, new legs use a marked straight-line estimate until you refresh.
- **Hand-off.** Share the itinerary as text, open any stop in Apple Maps, or open the whole route in Google Maps.

## Layout

- `Mileway/Engine/` - planning logic, Foundation only. Runs and is tested on any machine.
- `Mileway/Services/` - storage, Apple Maps routing and search, location.
- `Mileway/Views/` - screens.
- `ci/engine-tests/` - 103 checks on the engine.
- `.github/workflows/build.yml` - a push to `main` tests the engine, archives, and uploads to TestFlight.

## Working rule

Finish and review changes locally, then push once. Every push to `main` that touches code makes a TestFlight build.

Run the engine tests anywhere Swift is installed:

    swiftc -swift-version 5 -o engine-tests ci/engine-tests/main.swift Mileway/Engine/*.swift && ./engine-tests

## One-time setup for TestFlight

1. Register the App ID `com.ansariz.mileway` at developer.apple.com (Identifiers).
2. Create the app in App Store Connect with that bundle ID.
3. Add the repository secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY`, `APPLE_TEAM_ID` (the same values KidsBulletin uses).
