import Foundation

/// Shared minute grid for the rolling forecast and explicit UTC searches.
/// Include the last endpoint and test the Sun throughout each minute.
struct ScanGrid {
    let start: Date
    let crossings: [Date]
    let peaks: [Double]
    let sun: [Double]
    let zenith: Bool

    init(start: Date, minutes: Int, station: Antenna, track: Survey.Track) {
        self.start = start
        zenith = station.pointing == .zenith
        crossings = station.crossings(in: DateInterval(start: start, duration: Double(minutes * 60)))
        peaks = (0...minutes).map { track.spectrum(at: start.addingTimeInterval(Double($0 * 60))).max()! }
        let angles = (0...minutes * 6).map { station.solarSeparation(at: start.addingTimeInterval(Double($0 * 10))) }
        sun = (0..<minutes).map { angles[($0 * 6)...($0 * 6 + 6)].min()! }
    }

    func date(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute * 60)) }

    func measurement(_ i: Int, _ minutes: Int) -> ScanMeasurement {
        let samples = peaks[i...i + minutes]
        let peak = Survey.peakIndex(in: samples, zenith: zenith)
        return ScanMeasurement(interval: DateInterval(start: date(i), end: date(i + minutes)),
                               mean: Survey.Track.mean(samples), peak: date(peak), maximum: peaks[peak])
    }
}

/// Temperatures are predicted peak-channel brightness in kelvin.
public struct ScanMeasurement: Sendable, Equatable {
    public let interval: DateInterval
    public let mean: Double
    public let peak: Date
    public let maximum: Double
}

public struct ScanWindow: Sendable, Identifiable, Equatable {
    public let brightness: ScanMeasurement
    public let minimumSun: Double
    public let excluded: Bool
    public let crossing: Date?
    public let target: ScanMeasurement?
    public let reference: ScanMeasurement?
    public var interval: DateInterval { brightness.interval }
    public var id: Date { interval.start }
    public var contrast: Double? {
        guard let target, let reference else { return nil }
        return target.mean - reference.mean
    }
}

public struct ScanRanking: Sendable {
    public enum Issue: Sendable { case surveyUnavailable, sunExcluded, noCrossing, insufficientReference }
    public let windows: [ScanWindow]
    public let strongestExcluded: ScanWindow?
    public let issue: Issue?
}

public struct ScanSearch: Sendable, Hashable {
    public let earliestStart: Date
    public let horizonMinutes: Int
    public let durationMinutes: Int

    /// Starts are whole UTC minutes in [earliestStart, earliestStart + horizon).
    /// Recordings can finish beyond that horizon.
    public init?(earliestStart: Date, horizonMinutes: Int, durationMinutes: Int) {
        guard earliestStart.timeIntervalSince1970.isFinite,
              (1...ForecastHorizon.week.rawValue).contains(horizonMinutes), (1...1440).contains(durationMinutes) else { return nil }
        self.earliestStart = earliestStart
        self.horizonMinutes = horizonMinutes
        self.durationMinutes = durationMinutes
    }

    public var usesContrast: Bool { durationMinutes >= 2 * Self.block }

    /// Evaluate the exact draft (including seconds), even when unsafe or unrankable.
    public func preview(station: Antenna, survey: Survey?) -> ScanWindow? {
        guard let grid = grid(start: earliestStart, count: 1, station: station, survey: survey) else { return nil }
        let comparison = usesContrast ? Comparisons(grid).best(start: 0, duration: durationMinutes) : nil
        return result(grid, start: 0, sun: grid.sun.min()!, station: station, comparison: comparison)
    }

    /// Return up to three clear options, spaced at least two hours apart as in the iOS planner.
    public func rank(station: Antenna, survey: Survey?) -> ScanRanking {
        let origin = Date(timeIntervalSince1970: ceil(earliestStart.timeIntervalSince1970 / 60) * 60)
        guard let grid = grid(start: origin, count: horizonMinutes, station: station, survey: survey) else {
            return ScanRanking(windows: [], strongestExcluded: nil, issue: .surveyUnavailable)
        }
        let comparisons = usesContrast ? Comparisons(grid) : nil
        let solar = MinimumIndex(grid.sun)
        struct Candidate {
            let start: Int
            let score: Double
            let sun: Double
            let comparison: Comparison?
        }
        var ranked: [Candidate] = []
        for i in 0..<horizonMinutes {
            let comparison = comparisons?.best(start: i, duration: durationMinutes)
            if usesContrast && comparison == nil { continue }
            let score = comparison?.contrast ?? Survey.Track.mean(grid.peaks[i...i + durationMinutes])
            let sun = grid.sun[solar.minimum(i..<(i + durationMinutes))]
            ranked.append(Candidate(start: i, score: score, sun: sun, comparison: comparison))
        }
        ranked.sort { $0.score == $1.score ? $0.start < $1.start : $0.score > $1.score }
        func window(_ item: Candidate) -> ScanWindow {
            result(grid, start: item.start, sun: item.sun, station: station, comparison: item.comparison)
        }
        let excluded = ranked.first { station.excluded(minimumSun: $0.sun) }.map(window)
        var selected: [Candidate] = []
        for item in ranked where !station.excluded(minimumSun: item.sun) {
            guard selected.allSatisfy({ abs($0.start - item.start) >= 120 }) else { continue }
            selected.append(item)
            if selected.count == 3 { break }
        }
        let issue: ScanRanking.Issue?
        if !selected.isEmpty { issue = nil }
        else if excluded != nil { issue = .sunExcluded }
        else { issue = grid.crossings.isEmpty ? .noCrossing : .insufficientReference }
        return ScanRanking(windows: selected.map(window), strongestExcluded: excluded, issue: issue)
    }

    private func grid(start: Date, count: Int, station: Antenna, survey: Survey?) -> ScanGrid? {
        let minutes = count - 1 + durationMinutes
        let interval = DateInterval(start: start, duration: Double(minutes * 60))
        guard let track = survey?.track(station, interval: interval) else { return nil }
        return ScanGrid(start: start, minutes: minutes, station: station, track: track)
    }

    private func result(_ grid: ScanGrid, start: Int, sun: Double, station: Antenna,
                        comparison: Comparison?) -> ScanWindow {
        let whole = grid.measurement(start, durationMinutes)
        let crossing = comparison?.crossing ?? grid.crossings.first(where: whole.interval.contains)
        return ScanWindow(brightness: whole, minimumSun: sun, excluded: station.excluded(minimumSun: sun),
                          crossing: crossing, target: comparison.map { grid.measurement($0.target, Self.block) },
                          reference: comparison.map { grid.measurement($0.reference, Self.block) })
    }

    private static let block = 30
    private struct Comparison {
        let target: Int
        let reference: Int
        let crossing: Date
        let contrast: Double
    }

    /// Only a few half-hour intervals contain a crossing. For each, query the
    /// quietest complete half hour strictly before or after that target.
    private struct Comparisons {
        let means: [Double]
        let targets: [(start: Int, crossing: Date)]
        let quiet: MinimumIndex

        init(_ grid: ScanGrid) {
            var targets: [(Int, Date)] = []
            var means: [Double] = []
            var references: [Double] = []
            for i in 0..<(grid.peaks.count - block) {
                let mean = Survey.Track.mean(grid.peaks[i...i + block])
                means.append(mean)
                let interval = DateInterval(start: grid.date(i), end: grid.date(i + block))
                if let crossing = grid.crossings.first(where: interval.contains) {
                    targets.append((i, crossing))
                    references.append(.infinity)
                } else {
                    references.append(mean)
                }
            }
            self.means = means
            self.targets = targets
            quiet = MinimumIndex(references)
        }

        func best(start: Int, duration: Int) -> Comparison? {
            let last = start + duration - block
            var best: Comparison?
            for target in targets {
                let t = target.start
                if t < start { continue }
                if t > last { break }
                func consider(_ range: Range<Int>) {
                    let r = quiet.minimum(range)
                    let contrast = means[t] - quiet.values[r]
                    guard contrast > (best?.contrast ?? 0) else { return }
                    best = Comparison(target: t, reference: r, crossing: target.crossing, contrast: contrast)
                }
                if t - block >= start { consider(start..<(t - block + 1)) }
                if t + block <= last { consider((t + block)..<(last + 1)) }
            }
            return best
        }
    }
}

/// Sparse table for repeated range minima. Two overlapping power-of-two
/// blocks cover any query. Prefer the earlier index on equal values.
private struct MinimumIndex {
    let values: [Double]
    private let levels: [[Int]]

    init(_ values: [Double]) {
        self.values = values
        var levels = [Array(values.indices)]
        var half = 1
        while half * 2 <= values.count {
            let previous = levels.last!
            let next = (0...(values.count - half * 2)).map { i in
                let a = previous[i], b = previous[i + half]
                return values[a] <= values[b] ? a : b
            }
            levels.append(next)
            half *= 2
        }
        self.levels = levels
    }

    func minimum(_ range: Range<Int>) -> Int {
        let level = Int.bitWidth - 1 - range.count.leadingZeroBitCount
        let a = levels[level][range.lowerBound], b = levels[level][range.upperBound - (1 << level)]
        return values[a] <= values[b] ? a : b
    }
}
