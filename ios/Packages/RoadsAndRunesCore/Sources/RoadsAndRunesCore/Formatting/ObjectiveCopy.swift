import Foundation

public extension Objective {
    /// How to do it, in a line, for a player who has never done one. Says what the server
    /// checks (`rides/processing.py`), so change both together.
    func how(_ units: Units) -> String? {
        let near = UnitFormatter(units: units)
        switch objectiveType {
        case .visitLocation, .visitPOI:
            return "Pass within \(near.about(meters: radiusMeters ?? 60)) of it. No need to stop."
        case .visitMultipleLocations:
            return "The route goes to all of them. Any order counts."
        case .visitRegion:
            return "It counts as soon as you are there."
        case .exploreNewRoads, .exploreDistance:
            return "Distance counts in tiles you haven't been to. \(MapTiles.whatIsATile(units))"
        case .reachElevation, .completeClimb:
            return "All your climbing on the journey adds up. The same hill twice counts twice."
        case .completeDistance:
            return extra?["activity"]?.stringValue == "WALK" ? "On foot, on one journey." : "On one journey, by any route."
        case .rideDuration:
            return "On one journey, by any route."
        case .sustainSpeed:
            return "Your average over the whole journey."
        case .photoLocation:
            return "Stop there and tap Take photo on the ride screen. It stays on your phone."
        case .writeNote:
            return "Stop there and tap Write a note on the ride screen."
        case .returnToStart:
            return "End within \(near.about(meters: radiusMeters ?? 300)) of where you began."
        case .slayMonster:
            return "The route does what defeats it. Tap the creature on the World map to see how."
        case .openChest:
            return "Pass close by and it opens."
        case .collect:
            return "The route goes past them. Pass within \(near.about(meters: 30)) of one to pick it up."
        case .carry:
            return "Go to the first place, then to the second, on one journey."
        case .inscribeRune:
            switch extra?["roadForm"]?.stringValue {
            case "NOTE": return "Stop there and tap Write a note on the ride screen. A few words will do."
            case "STOP": return "Stop there and stay for \(max(1, Int((extra?["stopSeconds"]?.doubleValue ?? 300) / 60))) minutes with your journey running."
            default: return "Your track draws the shape on the map. The route goes the right way round."
            }
        case .completeRoute, .completeWithFriend, .unknown:
            return title.lowercased().contains("tile") ? MapTiles.whatIsATile(units) : nil
        }
    }

    /// Whether new tiles are what it counts, so that they are worth showing.
    var wantsNewTiles: Bool {
        objectiveType == .exploreNewRoads || objectiveType == .exploreDistance || (objectiveType == .unknown && title.lowercased().contains("new tile"))
    }
}
