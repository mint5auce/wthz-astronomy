import SwiftUI

struct WeatherClock {
    let zone: TimeZone

    func time(_ date: Date) -> String {
        date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                 locale: Locale(identifier: "en_GB"), timeZone: zone, calendar: Calendar(identifier: .gregorian)))
    }

    func span(_ interval: DateInterval) -> String {
        let start = time(interval.start), end = time(interval.end)
        if zone.secondsFromGMT(for: interval.start) != zone.secondsFromGMT(for: interval.end) {
            return "\(start) \(zone.abbreviation(for: interval.start) ?? "") – \(end) \(zone.abbreviation(for: interval.end) ?? "")"
        }
        return "\(start) – \(end)"
    }
}

struct HazardLabel: View {
    @Environment(\.colorScheme) var scheme
    let gust: Int?
    var compact = false

    static func tint(wind: Bool, dark: Bool) -> Color {
        if wind { return dark ? Color(red: 1, green: 0.74, blue: 0.38) : Color(red: 0.55, green: 0.27, blue: 0) }
        return dark ? Color(red: 0.57, green: 0.79, blue: 1) : Color(red: 0.04, green: 0.32, blue: 0.65)
    }

    var body: some View {
        HStack(spacing: compact ? 4 : 7) {
            Image(systemName: gust == nil ? "cloud.rain.fill" : "wind").imageScale(.large)
            if let gust { Text(compact ? "Gusts \(gust) mph" : "Gusts to \(gust) mph") }
            else { Text(compact ? "Rain" : "Rain forecast") }
        }
        .fontWeight(gust == nil ? .medium : .semibold)
        .foregroundStyle(Self.tint(wind: gust != nil, dark: scheme == .dark))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct WeatherTimeline: View {
    let recording: DateInterval
    let weather: RecordingWeather
    let clock: WeatherClock
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    private let phone = true
    #else
    private let phone = false
    #endif

    private var rows: [[DateInterval]] { [weather.wind, weather.rain].filter { !$0.isEmpty } }
    private var trackHeight: CGFloat { phone ? 24 : 28 }

    var body: some View {
        HStack(alignment: .top, spacing: phone ? 12 : 22) {
            VStack(alignment: .leading, spacing: 0) {
                if !weather.wind.isEmpty { HazardLabel(gust: weather.peakGust).frame(height: trackHeight) }
                if !weather.rain.isEmpty { HazardLabel(gust: nil).frame(height: trackHeight) }
            }.font(.system(size: phone ? 14 : 15))
            GeometryReader { geo in
                let width = geo.size.width
                let height = trackHeight * CGFloat(rows.count)
                ZStack(alignment: .topLeading) {
                    ForEach(ticks(width: width), id: \.self) { date in
                        let x = position(date, width)
                        Rectangle().fill(.secondary.opacity(0.42)).frame(width: 1, height: height - 4)
                            .position(x: x, y: height / 2)
                        Text(clock.time(date)).font(.system(size: phone ? 11 : 12)).monospacedDigit()
                            .foregroundStyle(.secondary).fixedSize()
                            .position(x: min(width - 17, max(17, x)), y: height + 9)
                    }
                    ForEach(rows.indices, id: \.self) { index in
                        let y = (CGFloat(index) + 0.5) * trackHeight
                        let tint = HazardLabel.tint(wind: index == 0 && !weather.wind.isEmpty, dark: scheme == .dark)
                        Capsule().fill(.secondary.opacity(0.22)).frame(width: width, height: phone ? 8 : 4)
                            .position(x: width / 2, y: y)
                        ForEach(rows[index], id: \.start) { run in
                            let left = position(run.start, width)
                            let right = position(run.end, width)
                            let length = max(2, right - left)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(tint.opacity(phone ? 1 : 0.22))
                                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(tint.opacity(0.75)) }
                                .frame(width: length, height: phone ? 8 : 20)
                                .overlay {
                                    if !phone && length > 105 {
                                        Text(clock.span(run)).font(.system(size: 12, weight: .semibold))
                                            .monospacedDigit().foregroundStyle(tint)
                                    }
                                }
                                .position(x: (left + right) / 2, y: y)
                        }
                    }
                }
            }
        }
        .frame(height: trackHeight * CGFloat(rows.count) + 17)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(weather.description(clock))
    }

    private func position(_ date: Date, _ width: CGFloat) -> CGFloat {
        width * date.timeIntervalSince(recording.start) / recording.duration
    }

    private func ticks(width: CGFloat) -> [Date] {
        var dates = [recording.start]
        let spacing = phone ? 51.0 : 67.0
        let step = [1, 2, 3, 4, 6, 12].first { Double($0) * 3600 * width / recording.duration >= spacing } ?? 12
        let first = (floor(recording.start.timeIntervalSince1970 / 3600) + 1) * 3600
        for instant in stride(from: first, to: recording.end.timeIntervalSince1970, by: Double(step * 3600)) {
            let date = Date(timeIntervalSince1970: instant)
            let x = position(date, width)
            if x - position(dates.last!, width) >= spacing && width - x >= spacing { dates.append(date) }
        }
        return dates + [recording.end]
    }
}

extension RecordingWeather {
    func description(_ clock: WeatherClock) -> String {
        var parts = [String]()
        if let peakGust { parts.append("Gusts to \(peakGust) mph, " + wind.map(clock.span).joined(separator: ", ")) }
        if !rain.isEmpty { parts.append("Rain forecast, " + rain.map(clock.span).joined(separator: ", ")) }
        if !status.isEmpty { parts.append(status) }
        return parts.joined(separator: ". ")
    }
}
