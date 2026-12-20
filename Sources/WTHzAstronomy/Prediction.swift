import Foundation

/// Length of the rolling search for recording starts, in elapsed minutes.
public enum ForecastHorizon: Int, Sendable {
    case day = 1440
    case week = 10080
}

public struct Pass: Identifiable, Sendable {
    public let crossing: Date
    public let minimumSun: Double
    public let excluded: Bool
    public var start: Date { crossing.addingTimeInterval(-900) }
    public var finish: Date { crossing.addingTimeInterval(900) }
    public var id: Date { start }

    public init(crossing: Date, minimumSun: Double, excluded: Bool) {
        self.crossing = crossing
        self.minimumSun = minimumSun
        self.excluded = excluded
    }
}

/// Thirty-minute opportunities centred on crossings. Keep the current start
/// for its first minute, matching the rolling forecast and reminder policy.
public struct Prediction: Sendable {
    public let passes: [Pass]
    public var next: Pass? { passes.first { !$0.excluded } }

    public init(now: Date, station: Antenna, horizon: ForecastHorizon = .day) {
        let seconds = TimeInterval(horizon.rawValue * 60)
        // Pad by a second at each end before rounding crossings to whole seconds.
        let centre = now.addingTimeInterval(900)
        let bounds = DateInterval(start: centre.addingTimeInterval(-61), end: centre.addingTimeInterval(seconds + 1))
        passes = station.crossings(in: bounds).compactMap { instant in
            let crossing = Date(timeIntervalSince1970: instant.timeIntervalSince1970.rounded())
            let start = crossing.addingTimeInterval(-900)
            guard start.timeIntervalSince(now) > -60, start.timeIntervalSince(now) <= seconds else { return nil }
            let minimum = station.minimumSolarSeparation(in: DateInterval(start: start, duration: 1800))
            return Pass(crossing: crossing, minimumSun: minimum, excluded: station.excluded(minimumSun: minimum))
        }
    }
}
