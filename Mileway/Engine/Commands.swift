import Foundation

// Turns a typed or spoken sentence into one planner instruction.
// This keyword reader works on every iPhone; where Apple Intelligence is
// available the on-device model reads the sentence first (see TripAI).

enum CommandAction: String, Sendable {
    case addCategory, addPlace, removeStop, setNights, optimize, reverse, smartPlan, unknown
}

/// Where along the trip a new stop should go.
enum CommandAnchor: Equatable, Sendable {
    /// From the traveler's current position, ahead along the route.
    case nearMe
    /// Close to the stop at this index.
    case nearStop(Int)
    case mile(Double)
    case halfway
    /// Wherever fits the trip best.
    case best
}

struct TripCommand: Equatable, Sendable {
    var action: CommandAction = .unknown
    var kind: StopKind? = nil
    /// A brand or place name to search for, when one was given.
    var search: String = ""
    var anchor: CommandAnchor = .best
    /// The existing stop a remove or nights instruction refers to.
    var stopIndex: Int? = nil
    var nights: Int = 1
}

enum CommandParser {
    // Checked in order; the first match wins.
    private static let kindWords: [(StopKind, [String])] = [
        (.charging, ["ev charger", "ev charging", "charger", "charging", "supercharger", "charge"]),
        (.fuel, ["gas station", "gas", "fuel", "petrol", "diesel", "fill up"]),
        (.rest, ["rest area", "rest stop", "restroom", "restrooms", "bathroom", "bathrooms", "toilet"]),
        (.coffee, ["coffee", "cafe", "café"]),
        (.lodging, ["hotel", "motel", "place to sleep", "place to stay", "lodging", "inn"]),
        (.playground, ["playground"]),
        (.park, ["park"]),
        (.attraction, ["attraction", "attractions", "things to do", "something fun", "museum", "sightseeing"]),
        (.scenic, ["scenic", "viewpoint", "overlook", "lookout"]),
        (.food, ["restaurant", "restaurants", "food", "eat", "lunch", "dinner", "breakfast", "bite"]),
    ]

    private static let numberWords: [String: Int] = [
        "a": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
    ]

    /// Lowercase, with punctuation turned into spaces and a space at each end,
    /// so whole words can be found with `contains(" word ")`.
    static func normalize(_ text: String) -> String {
        var out = " "
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber || ch == "'" || ch == "-" || ch == "&" {
                out.append(ch == "’" ? "'" : ch)
            } else if ch == "’" {
                out.append("'")
            } else if out.last != " " {
                out.append(" ")
            }
        }
        if out.last != " " { out.append(" ") }
        return out
    }

    private static func has(_ t: String, _ phrases: [String]) -> Bool {
        phrases.contains { t.contains(" \($0) ") }
    }

    static func kind(in normalized: String) -> StopKind? {
        for (kind, words) in kindWords where has(normalized, words) { return kind }
        return nil
    }

    static func kind(named name: String) -> StopKind? {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        switch n {
        case "fuel", "gas": return .fuel
        case "food", "restaurant": return .food
        case "coffee": return .coffee
        case "lodging", "hotel": return .lodging
        case "attraction": return .attraction
        case "park": return .park
        case "playground": return .playground
        case "rest", "rest area": return .rest
        case "charging", "ev": return .charging
        case "scenic": return .scenic
        default: return nil
        }
    }

    private static let weakWords: Set<String> = [
        "the", "and", "national", "state", "park", "hotel", "inn", "station", "city", "area", "center",
        "street", "road", "north", "south", "east", "west", "saint", "fort", "mount", "lake", "new",
    ]

    /// The stop a sentence refers to, by full name or by a distinctive word of it.
    static func matchStop(_ normalized: String, stopNames: [String]) -> Int? {
        var best: (index: Int, score: Int)? = nil
        for (i, name) in stopNames.enumerated() {
            let n = normalize(name)
            guard n.count > 2 else { continue }
            var score = 0
            if normalized.contains(n) {
                score = 100 + n.count
            } else {
                for word in n.split(separator: " ") where word.count >= 4 && !weakWords.contains(String(word)) {
                    if normalized.contains(" \(word) ") { score += word.count }
                }
            }
            if score > 0 && score > (best?.score ?? 0) { best = (i, score) }
        }
        return best?.index
    }

    private static func firstNumber(_ normalized: String) -> Int? {
        for token in normalized.split(separator: " ") {
            if let n = Int(token) { return n }
        }
        return nil
    }

    private static func mile(in t: String) -> Double? {
        let tokens = t.split(separator: " ").map(String.init)
        for (i, tok) in tokens.enumerated() {
            if (tok == "mile" || tok == "mi"), i + 1 < tokens.count, let n = Double(tokens[i + 1]) { return n }
            if (tok == "miles" || tok == "mi"), i > 0, let n = Double(tokens[i - 1]) { return n }
        }
        return nil
    }

    static func anchor(in t: String, stopIndex: Int?) -> CommandAnchor {
        if let m = mile(in: t) { return .mile(m) }
        if has(t, ["halfway", "half way", "midway", "mid way", "middle"]) { return .halfway }
        if let stopIndex, has(t, ["near", "in", "around", "by", "at", "before", "after", "close to", "outside"]) {
            return .nearStop(stopIndex)
        }
        if has(t, ["near me", "nearest", "closest", "next", "ahead", "from here", "coming up", "around here", "nearby", "close by", "now"]) {
            return .nearMe
        }
        if let stopIndex { return .nearStop(stopIndex) }
        return .best
    }

    /// What is left of an "add ..." sentence once the filler words are gone.
    static func placeQuery(_ t: String) -> String {
        var s = t
        // Cut where the sentence turns from the place to its position.
        for cut in [" near ", " around ", " along ", " on the way ", " on my way ", " close to ", " and add ", " to the trip ", " to my trip ", " to this trip ", " ahead "] {
            if let r = s.range(of: cut) { s = String(s[s.startIndex..<r.lowerBound]) + " " }
        }
        let fillers = [" please ", " can you ", " could you ", " find me ", " find ", " add ", " get me ", " i need ", " i want ", " we need ",
                       " take me to ", " go to ", " stop at ", " stop in ", " a stop at ", " a stop in ", " a stop ", " the nearest ", " the closest ",
                       " nearest ", " closest ", " a ", " an ", " the ", " me ", " some ", " to "]
        var changed = true
        while changed {
            changed = false
            for f in fillers where s.hasPrefix(f) {
                s = " " + s.dropFirst(f.count)
                changed = true
            }
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static let kindTokens: Set<String> = {
        var out = Set<String>()
        for (_, words) in kindWords {
            for phrase in words { for token in phrase.split(separator: " ") { out.insert(String(token)) } }
        }
        return out
    }()

    private static let plainWords: Set<String> = [
        "that", "is", "are", "which", "who", "on", "my", "our", "route", "highway", "way", "road", "for", "with", "of", "good", "nice",
        "best", "great", "place", "places", "spot", "spots", "stop", "stops", "station", "stations", "night", "tonight", "today",
        "halfway", "midway", "middle", "mile", "miles", "mi", "ahead", "nearby", "next", "here", "now", "around", "where", "where's",
        "wheres", "there", "any", "it", "trip", "us", "we", "i", "need", "want", "one", "store", "shop", "something", "somewhere",
        "open", "quick", "please", "and", "or", "in", "at", "by", "from", "then", "also", "up", "stay", "sleep", "grab", "get",
        "the", "a", "an", "me", "some", "to", "find", "add", "near", "closest", "nearest",
    ]

    /// The describing words of a category request ("halal indian restaurants"),
    /// or "" when the request is only the category ("a gas station").
    static func descriptiveQuery(_ t: String) -> String {
        let words = placeQuery(t).split(separator: " ").map(String.init).filter { !plainWords.contains($0) && Double($0) == nil }
        let extras = words.filter { !kindTokens.contains($0) }
        return extras.isEmpty ? "" : words.joined(separator: " ")
    }

    static func parse(_ text: String, stopNames: [String]) -> TripCommand {
        let t = normalize(text)
        var cmd = TripCommand()
        guard t.count > 2 else { return cmd }

        if has(t, ["optimize", "optimise", "shorten", "shortest order", "best order", "reorder"]) {
            cmd.action = .optimize
            return cmd
        }
        if has(t, ["reverse", "flip the route", "other direction"]) {
            cmd.action = .reverse
            return cmd
        }
        if has(t, ["smart plan", "plan my stops", "plan the stops", "suggest stops", "plan my breaks", "plan the trip"]) {
            cmd.action = .smartPlan
            return cmd
        }

        let stop = matchStop(t, stopNames: stopNames)
        let kind = kind(in: t)
        let adding = has(t, ["add", "find", "need", "want", "get", "where", "nearest", "closest", "next"])

        if has(t, ["remove", "delete", "drop", "skip", "take out", "cancel"]) {
            // With no stop recognised, the app asks which one rather than guessing.
            cmd.action = .removeStop
            cmd.stopIndex = stop
            return cmd
        }

        if let stop, !(kind != nil && adding), has(t, ["night", "nights", "overnight", "stay", "sleep"]) {
            cmd.action = .setNights
            cmd.stopIndex = stop
            var n = firstNumber(t)
            if n == nil {
                for (word, value) in numberWords where t.contains(" \(word) night") { n = value }
            }
            cmd.nights = max(1, min(30, n ?? 1))
            return cmd
        }

        cmd.anchor = anchor(in: t, stopIndex: stop)
        if let kind {
            cmd.action = .addCategory
            cmd.kind = kind
            // "halal Indian restaurants" or "Shell gas station": keep the describing words.
            cmd.search = descriptiveQuery(t)
            return cmd
        }

        // A named place is only added when the sentence clearly asks for it.
        let wantsPlace = has(t, ["add", "find", "stop at", "stop in", "go to", "take me to", "get me to", "nearest", "closest"])
        let query = placeQuery(t)
        if wantsPlace && query.count >= 2 {
            cmd.action = .addPlace
            cmd.search = query
            // "add Nashville" names the place itself, not a spot near an existing stop.
            if case .nearStop(let i) = cmd.anchor, normalize(stopNames[i]).contains(" \(query) ") || normalize(query).contains(normalize(stopNames[i])) {
                cmd.anchor = .best
            }
        }
        return cmd
    }

    /// Build a command from the on-device model's answer. Anything the model
    /// left out or got wrong falls back to the keyword reading.
    static func build(action: String, kind: String, search: String, anchor: String, stopName: String, number: String,
                      stopNames: [String], fallback: TripCommand) -> TripCommand {
        var cmd = TripCommand()
        let a = action.lowercased().replacingOccurrences(of: "-", with: "_").trimmingCharacters(in: .whitespaces)
        switch a {
        case "add_category": cmd.action = .addCategory
        case "add_place": cmd.action = .addPlace
        case "remove_stop": cmd.action = .removeStop
        case "set_nights": cmd.action = .setNights
        case "optimize": cmd.action = .optimize
        case "reverse": cmd.action = .reverse
        case "smart_plan": cmd.action = .smartPlan
        default: return fallback
        }
        cmd.kind = CommandParser.kind(named: kind)
        cmd.search = search.trimmingCharacters(in: .whitespaces)
        let stop = stopName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : matchStop(normalize(stopName), stopNames: stopNames)
        let n = Double(number.trimmingCharacters(in: .whitespaces))

        switch anchor.lowercased().replacingOccurrences(of: "-", with: "_").trimmingCharacters(in: .whitespaces) {
        case "near_me": cmd.anchor = .nearMe
        case "near_stop": cmd.anchor = stop.map { .nearStop($0) } ?? fallback.anchor
        case "mile": cmd.anchor = n.map { .mile($0) } ?? fallback.anchor
        case "halfway": cmd.anchor = .halfway
        default: cmd.anchor = .best
        }

        switch cmd.action {
        case .addCategory:
            if cmd.kind == nil { cmd.kind = fallback.kind }
            if cmd.kind == nil && cmd.search.isEmpty { return fallback }
            if cmd.kind == nil { cmd.action = .addPlace }
        case .addPlace:
            if cmd.search.isEmpty { return fallback }
        case .removeStop, .setNights:
            guard let target = stop ?? fallback.stopIndex else { return fallback }
            cmd.stopIndex = target
            cmd.nights = max(1, min(30, Int(n ?? Double(fallback.nights))))
        default:
            break
        }
        return cmd
    }
}

/// Lets exactly one of two racing tasks deliver a result.
final class ResumeGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }

    func resume(_ value: T?) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

/// Runs `operation`, giving up with nil after `seconds`. Does not wait for a
/// slow operation to notice it was cancelled.
func withTimeout<T: Sendable>(seconds: Double, operation: @escaping @Sendable () async -> T?) async -> T? {
    await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let gate = ResumeGate(continuation)
        let work = Task {
            let value = await operation()
            gate.resume(value)
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0.1, seconds) * 1_000_000_000))
            work.cancel()
            gate.resume(nil)
        }
    }
}
