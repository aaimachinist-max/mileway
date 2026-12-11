import Foundation
import FoundationModels

// Reads a spoken or typed request with Apple's on-device model. Nothing
// leaves the phone. The model only fills in a small form; the app checks
// the form and does the work itself.

// Generable output types: file scope, non-optional String only.

@Generable(description: "One instruction for a road trip planner, read from what the traveler said")
struct TripAICommand {
    @Guide(description: "One of: add_category, add_place, remove_stop, set_nights, optimize, reverse, smart_plan, unknown")
    var action: String

    @Guide(description: "Kind of place wanted, one of: fuel, food, coffee, lodging, attraction, park, playground, rest, charging, scenic. Empty if none fits")
    var kind: String

    @Guide(description: "A brand, business or place name the traveler said, like Shell, Chick-fil-A or Nashville. Empty if they only asked for a kind of place")
    var search: String

    @Guide(description: "Where the new stop should be, one of: near_me (nearest, next, ahead, closest), near_stop (near a listed stop), mile (at a mile number), halfway, best (not said)")
    var anchor: String

    @Guide(description: "The listed trip stop the traveler mentioned, copied exactly from the list. Empty if none")
    var stopName: String

    @Guide(description: "The mile number or the number of nights, digits only. Empty if none")
    var number: String
}

enum TripAI {
    static var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    /// One line for the assistant screen saying what is reading the requests.
    static var statusLine: String {
        switch SystemLanguageModel.default.availability {
        case .available:
            return "Read on this iPhone by Apple Intelligence. Nothing is sent anywhere."
        case .unavailable(.deviceNotEligible):
            return "This iPhone can't run Apple Intelligence, so requests are read by keyword. Keep them simple."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Apple Intelligence is off, so requests are read by keyword. Turn it on in Settings for looser phrasing."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still getting ready, so requests are read by keyword for now."
        case .unavailable(_):
            return "Requests are being read by keyword right now. Keep them simple."
        }
    }

    private static let instructions = """
    You turn one sentence from a traveler into a single instruction for a road trip planner app. Fill in the form and nothing else.

    Actions:
    - add_category: they want a kind of place (gas, food, coffee, hotel, park, playground, rest area, EV charging, attraction, scenic view). Set kind. If they named a brand, also set search to the brand.
    - add_place: they named a specific place, city or address and no kind fits. Set search.
    - remove_stop: they want a listed stop taken off the trip. Set stopName.
    - set_nights: they want to sleep at a listed stop. Set stopName and number (1 if they said overnight).
    - optimize: put the stops in the shortest order.
    - reverse: reverse the route.
    - smart_plan: suggest stops for the whole trip.
    - unknown: anything else.

    Anchor: near_me for nearest, closest, next, ahead or near me. near_stop when they said near, in, before or after a listed stop, and set stopName. mile when they gave a mile number, and set number. halfway for halfway or midway. Otherwise best.

    Only use a stopName that appears in the list. Use empty strings for anything not said. Never invent a place.
    """

    /// The model's reading of `text`, repaired against the keyword reading, or nil
    /// when the model is unavailable, slow, or fails.
    static func parse(_ text: String, stopNames: [String], fallback: TripCommand) async -> TripCommand? {
        guard isAvailable else { return nil }
        var list = ""
        for (i, name) in stopNames.enumerated() { list += "\(i + 1). \(name)\n" }
        let prompt = "Stops on the trip, in order:\n\(list.isEmpty ? "(none yet)\n" : list)\nThe traveler said:\n<<<\n\(text)\n>>>"
        let instructions = TripAI.instructions

        let fields: [String]? = await withTimeout(seconds: 10) {
            do {
                var options = GenerationOptions()
                options.sampling = .greedy
                let session = LanguageModelSession { instructions }
                let response = try await session.respond(to: prompt, generating: TripAICommand.self, options: options)
                let c = response.content
                return [c.action, c.kind, c.search, c.anchor, c.stopName, c.number]
            } catch {
                print("TripAI fell back to keywords: \(error)")
                return nil
            }
        }
        guard let fields, fields.count == 6 else { return nil }
        return CommandParser.build(action: fields[0], kind: fields[1], search: fields[2], anchor: fields[3],
                                   stopName: fields[4], number: fields[5], stopNames: stopNames, fallback: fallback)
    }
}
