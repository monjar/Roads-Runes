import Foundation

/// Which cards stand under the turn on the ride screen (0.16.0). There used to be as many
/// as had something to say, five deep over the map; a rider on the move can read one.
enum RideCard: CaseIterable, Equatable {
    // In the order they matter.
    case stillOut, notRecording, storageFull, claim, stop, encounter

    /// Moving, one; standing still there is time for two.
    static func shown(_ waiting: Set<RideCard>, isStill: Bool) -> [RideCard] {
        Array(allCases.filter(waiting.contains).prefix(isStill ? 2 : 1))
    }
}
