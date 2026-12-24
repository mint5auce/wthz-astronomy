import Foundation

struct WeatherSite: Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = (latitude * 100).rounded() / 100
        self.longitude = (longitude * 100).rounded() / 100
    }
}

public struct ForecastHour: Sendable {
    public let start: Date
    public let gustMPH: Double?
    /// Nil means a non-rain hour, including snow and sleet.
    public let rainChance: Double?
    public internal(set) var temperatureCelsius: Double?
    public internal(set) var symbolName: String?
}

struct WarningLimits: Equatable, Sendable {
    var gustMPH = 25
    var precipitationPercent = 40
}

struct RecordingWeather: Equatable {
    enum Coverage: Equatable {
        case loading, unavailable, stale, complete, partial
    }

    var coverage: Coverage
    var wind: [DateInterval] = []
    var rain: [DateInterval] = []
    var peakGust: Int?
    var peakChance: Int?
    var gaps: [DateInterval] = []
    var missingGusts = false

    var hasWarnings: Bool { !wind.isEmpty || !rain.isEmpty }

    var status: String {
        switch coverage {
        case .loading: "Checking forecast…"
        case .unavailable: "Forecast unavailable"
        case .stale: "Forecast out of date"
        case .partial: "Partial forecast"
        case .complete: hasWarnings ? "" : "Below thresholds"
        }
    }

    /// Forecast hours and recordings are half open. Only colour the part actually recorded.
    static func evaluate(_ recording: DateInterval, hours: [ForecastHour], limits: WarningLimits) -> Self {
        var result = Self(coverage: .complete)
        var cursor = recording.start
        for hour in hours {
            let start = max(hour.start, recording.start)
            let end = min(hour.start.addingTimeInterval(3600), recording.end)
            guard end > start else { continue }
            if start > cursor { result.gaps.append(DateInterval(start: cursor, end: start)) }
            cursor = end
            let interval = DateInterval(start: start, end: end)
            if let gust = hour.gustMPH {
                if gust >= Double(limits.gustMPH) {
                    result.peakGust = max(result.peakGust ?? 0, Int(gust.rounded()))
                    append(interval, to: &result.wind)
                }
            } else {
                result.missingGusts = true
            }
            if let chance = hour.rainChance, chance >= Double(limits.precipitationPercent) / 100 {
                result.peakChance = max(result.peakChance ?? 0, Int((chance * 100).rounded()))
                append(interval, to: &result.rain)
            }
        }
        if cursor == recording.start { return Self(coverage: .unavailable) }
        if cursor < recording.end { result.gaps.append(DateInterval(start: cursor, end: recording.end)) }
        if !result.gaps.isEmpty || result.missingGusts { result.coverage = .partial }
        return result
    }

    private static func append(_ interval: DateInterval, to runs: inout [DateInterval]) {
        if runs.last?.end == interval.start {
            runs[runs.count - 1].end = interval.end
        } else {
            runs.append(interval)
        }
    }
}
