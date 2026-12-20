import Foundation
import CryptoKit

public struct Survey: Sendable {
    public static let channels = 111
    fileprivate static let expiry = Date(timeIntervalSince1970: 1_861_920_000) // 2029-01-01 UTC
    private let values: [Double]
    private let antenna: Antenna?

    public init?(_ data: Data) {
        guard data.count == 3 * 720 * Self.channels * 2,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() ==
                "b4f2885328360e08f4b3758158900e7bb9ef0e314d7a45a6ecdf705a93c257d0" else { return nil }
        self.init(verified: data, antenna: nil)
    }

    init(verified data: Data, antenna: Antenna?) {
        self.antenna = antenna
        values = data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: 2).map { offset in
                Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))) / 100
            }
        }
    }

    public static func velocity(_ index: Int) -> Double {
        let frame = index < 46 ? 371 + index*2 : (index <= 65 ? 416 + index : 351 + index*2)
        return (Double(frame + 1) - 471.921630003202) * 1.28821496912415
    }

    /// A beam-averaged LSR radio spectrum at one instant, in kelvin.
    public func spectrum(at date: Date, station: Antenna) -> [Double]? {
        track(station, interval: DateInterval(start: date, duration: 0))?.spectrum(at: date)
    }

    /// One fixed 30-minute observation, independent of ranking or solar veto.
    public func prediction(start: Date, station: Antenna) -> LinePrediction? {
        let interval = DateInterval(start: start, duration: 1800)
        guard let track = track(station, interval: interval) else { return nil }
        let samples = (0...30).map { track.spectrum(at: start.addingTimeInterval(Double($0 * 60))).max()! }
        return track.line(start: start, samples: samples[...])
    }

    // Hundredth-kelvin quantisation can flatten a broad zenith peak. Report
    // the earlier middle minute of the first contiguous maximum. Never bridge
    // two separate peaks, or alter the Greenwich first-maximum convention.
    static func peakIndex(in samples: ArraySlice<Double>, zenith: Bool) -> Int {
        let first = samples.indices.max { samples[$0] < samples[$1] }!
        guard zenith else { return first }
        var last = first
        while last + 1 < samples.endIndex && samples[last + 1] == samples[first] {
            last += 1
        }
        return first + (last - first) / 2
    }

    struct Track {
        let survey: Survey
        let offset: Int

        func line(start: Date, samples: ArraySlice<Double>) -> LinePrediction {
            let index = Survey.peakIndex(in: samples, zenith: survey.antenna?.pointing == .zenith)
            let peak = start.addingTimeInterval(Double((index - samples.startIndex) * 60))
            return LinePrediction(mean: Self.mean(samples), peak: peak, brightness: Array(samples),
                                  spectrum: spectrum(at: peak))
        }

        static func mean(_ samples: ArraySlice<Double>) -> Double {
            (samples.reduce(0,+) - (samples.first! + samples.last!) / 2) / Double(samples.count - 1)
        }

        func spectrum(at date: Date) -> [Double] {
            let turns = date.greenwichSidereal / (2 * .pi) + (survey.antenna?.rightAscensionOffset ?? 0) / 360
            let position = (turns - floor(turns)) * 720
            let row = Int(position) % 720
            let fraction = position - floor(position)
            let a = (offset + row) * channels
            let b = (offset + (row + 1) % 720) * channels
            let values = survey.values
            if survey.antenna?.pointing == .zenith {
                // The difference form keeps equal adjacent samples exactly equal.
                return (0..<channels).map { values[a+$0] + fraction * (values[b+$0] - values[a+$0]) }
            }
            return (0..<channels).map { values[a+$0] * (1-fraction) + values[b+$0] * fraction }
        }
    }

    func track(_ station: Antenna, interval: DateInterval) -> Track? {
        // Mean equator of J2026.5, restricted to the validated antenna configuration.
        guard interval.start >= Date(timeIntervalSince1970: 1_735_689_600), // 2025-01-01 UTC
              interval.end < Self.expiry else { return nil }
        if let antenna {
            guard station.pointing == antenna.pointing, station.halfPowerWidth == antenna.halfPowerWidth,
                  station.latitude == antenna.latitude, station.eastLongitude == antenna.eastLongitude else { return nil }
            return Track(survey: self, offset: 0)
        }
        guard let index = [45.0, 60.0, 75.0].firstIndex(of: station.elevation),
              station.pointing == .fixed(azimuth: 180, elevation: station.elevation),
              station.halfPowerWidth == 12, station.latitude == 51.48, station.eastLongitude == 0 else { return nil }
        return Track(survey: self, offset: index * 720)
    }
}

public struct LinePrediction: Sendable {
    public let mean: Double
    public let peak: Date
    public let brightness: [Double] // one minute samples, including finish
    public let spectrum: [Double] // LSR profile at peak
    public var maximum: Double { brightness.max() ?? 0 }
}

public struct Recording: Identifiable, Sendable {
    public let start: Date
    public let minimumSun: Double
    public let excluded: Bool
    public let line: LinePrediction?
    public let crossing: Date?
    public var id: Date { start }
    public var finish: Date { start.addingTimeInterval(1800) }
}

public struct Forecast: Sendable {
    public let next: Recording?
    public let alternatives: [Recording]
    public let hasSurvey: Bool
    public private(set) var changes: [(Date, Recording)] = []

    /// Compute the rolling recommendation and optionally its changes over the next hour.
    public init(now: Date, station: Antenna, survey: Survey?,
                horizon: ForecastHorizon = .day, includeTimeline: Bool = false) {
        self.init(now: now, station: station, survey: survey, minutes: horizon.rawValue,
                  rolling: horizon, includeTimeline: includeTimeline)
    }

    /// Rank starts in a half-open range of whole UTC minutes. A recording may
    /// finish after the end, for example when searching a local calendar day.
    public init?(startsIn range: Range<Date>, station: Antenna, survey: Survey?) {
        let duration = range.upperBound.timeIntervalSince(range.lowerBound) / 60
        guard (1...Double(ForecastHorizon.week.rawValue)).contains(duration),
              duration.rounded() == duration,
              range.lowerBound.timeIntervalSince1970.truncatingRemainder(dividingBy: 60) == 0 else { return nil }
        self.init(now: range.lowerBound, station: station, survey: survey, minutes: Int(duration),
                  rolling: nil, includeTimeline: false)
    }

    private init(now: Date, station: Antenna, survey: Survey?, minutes: Int,
                 rolling: ForecastHorizon?, includeTimeline: Bool) {
        let first = floor(now.timeIntervalSince1970 / 60) * 60
        func date(_ minute: Int) -> Date { Date(timeIntervalSince1970: first + Double(minute) * 60) }
        // Eligibility depends on the current forecast, never on future timeline requests.
        let coverage = DateInterval(start: date(0), end: date(minutes - 1 + 30))
        guard let track = survey?.track(station, interval: coverage) else {
            let geometry = Prediction(now: now, station: station, horizon: rolling ?? .week)
            let windows = geometry.passes.filter { pass in
                rolling != nil || (now..<date(minutes)).contains(pass.start)
            }.map {
                Recording(start: $0.start, minimumSun: $0.minimumSun, excluded: $0.excluded,
                          line: nil, crossing: $0.crossing)
            }
            let chosen = windows.first { !$0.excluded }
            next = chosen
            alternatives = windows.filter { $0.start != chosen?.start }
            hasSurvey = false
            return
        }
        hasSurvey = true
        let remaining = Int(Survey.expiry.timeIntervalSince(coverage.end) / 60) - 1
        let extra = includeTimeline ? min(remaining, 60) : 0
        let count = minutes + extra
        let grid = ScanGrid(start: date(0), minutes: count + 29, station: station, track: track)
        let crossings = grid.crossings
        let peaks = grid.peaks
        let minuteMinima = grid.sun
        struct Candidate {
            let index: Int
            let mean: Double
            let minimum: Double
            let excluded: Bool
        }
        var ranked: [Candidate] = []
        for i in 0..<count {
            let samples = peaks[i...i+30]
            let mean = Survey.Track.mean(samples)
            let minimum = minuteMinima[i..<(i+30)].min()!
            ranked.append(Candidate(index: i, mean: mean, minimum: minimum, excluded: station.excluded(minimumSun: minimum)))
        }
        ranked.sort { $0.mean == $1.mean ? $0.index < $1.index : $0.mean > $1.mean }

        func recording(_ item: Candidate) -> Recording {
            let i = item.index
            let slice = peaks[i...i+30]
            let line = track.line(start: date(i), samples: slice)
            let crossing = crossings.first { (date(i)...date(i+30)).contains($0) }
            return Recording(start: date(i), minimumSun: item.minimum, excluded: item.excluded,
                             line: line, crossing: crossing)
        }
        // Future entries use the same rolling horizon as the app.
        let timeline = ranked
        ranked.removeAll { $0.index >= minutes }
        let chosen = ranked.first { !$0.excluded }
        next = chosen.map(recording)
        var others: [Candidate] = []
        if let blocked = ranked.first, blocked.excluded { others.append(blocked) }
        for item in ranked where !item.excluded {
            guard abs(item.index - (chosen?.index ?? -999)) >= 120,
                  others.allSatisfy({ abs($0.index - item.index) >= 120 }) else { continue }
            others.append(item)
            if others.count == 2 { break }
        }
        alternatives = others.map(recording)
        if includeTimeline, let horizon = rolling {
            var previous = chosen?.index
            for minute in 1..<(extra + 1) {
                if let item = timeline.first(where: {
                    !$0.excluded && $0.index >= minute && $0.index < minute + minutes
                }), item.index != previous {
                    changes.append((date(minute), recording(item)))
                    previous = item.index
                }
            }
            if extra < 60 {
                let boundary = date(extra + 1)
                if let fallback = Forecast(now: boundary, station: station, survey: nil, horizon: horizon).next {
                    changes.append((boundary, fallback))
                }
            }
        }
    }
}
