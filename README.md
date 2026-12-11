# Mileway

A road trip planner for iPhone (iOS 26 or later). Native SwiftUI, Apple Maps for routes and places, everything saved on the phone. No account, no server, no paid APIs.

## What it does

- **Unlimited stops.** Add any place; it drops into the route where it adds the least driving. Drag to reorder, swipe to remove.
- **Smart plan.** Drives the trip in five-minute steps using your pace and suggests where to stop for lunch, dinner, fuel, a stretch (playgrounds first when kids are along) and the night, then offers real places at each point.
- **Explore.** Search the whole length of the route for gas, food, coffee, attractions, parks, playgrounds, scenic views, rest areas, hotels and EV charging, with the mile marker and detour for each.
- **Ask Mileway.** Type or dictate a request such as "find the nearest gas station ahead and add it", "add a hotel near Roanoke" or "stay 2 nights in Asheville". Apple's on-device model reads the request where available; a keyword reader covers every other iPhone. The app then finds the place and changes the trip, with Undo.
- **Map like Apple Maps.** Search the map, tap any place for its details and Apple's info card, add it as a stop, and switch between standard, satellite and hybrid with traffic.
- **Route choices.** Tap any drive to compare the routes Apple Maps offers and pick one; the choice sticks. Or use Route through on the map to pull the route through any road or town.
- **Weather.** Each stop shows the forecast for the day you'll be there, with plain advice for outdoor stops and any US weather alerts in force. Free sources, no key: Open-Meteo forecasts and National Weather Service alerts.
- **Fixed times.** Give any stop a set leave time or an arrive-by time; the plan fits around them and warns when one can't be met.
- **Send a trip.** Send the whole trip as a `.mileway` file by Messages, AirDrop or Mail; anyone with Mileway opens it as their own copy, route included.
- **Budget.** Gas from your mpg and price, hotels from nights and rooms, food per person per day, costs on stops, and one-off expenses. Total, per person and per day.
- **Day by day.** Arrival and departure times, a color per day on the map, and a warning when a day runs past your limit.
- **Offline.** Trips, stops, times, costs and the route line are stored on the phone. Without a connection, new legs use a marked straight-line estimate until you refresh.
- **Hand-off.** Share the itinerary as text, open any stop in Apple Maps, or open the whole route in Google Maps.

## Layout

- `Mileway/Engine/` - planning logic, Foundation only. Runs and is tested on any machine.
- `Mileway/Services/` - storage, Apple Maps routing and search, location.
- `Mileway/Views/` - screens.
- `ci/engine-tests/` - 195 checks on the engine.
- `.github/workflows/build.yml` - a push to `main` tests the engine, archives, and uploads to TestFlight.

## Working rule

Finish and review changes locally, then push once. Every push to `main` that touches code makes a TestFlight build.

Run the engine tests anywhere Swift is installed:

    swiftc -swift-version 5 -o engine-tests ci/engine-tests/main.swift Mileway/Engine/*.swift && ./engine-tests

## One-time setup for TestFlight

1. Register the App ID `com.ansariz.mileway` at developer.apple.com (Identifiers).
2. Create the app in App Store Connect with that bundle ID.
3. Add the repository secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY`, `APPLE_TEAM_ID` (the same values KidsBulletin uses).
