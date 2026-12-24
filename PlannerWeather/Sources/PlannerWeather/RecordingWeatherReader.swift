import SwiftUI

/// Read-only data for custom recording displays. Use inside plannerWeather,
/// and include WindowForecastCredit or RecordingForecast alongside readings.
public struct RecordingForecastSnapshot {
    public let enabled: Bool
    public let hours: [ForecastHour]
    public let status: String
    public let warnings: Bool
    public let gustLimitMPH: Int
    public let rainLimitPercent: Int

    @MainActor
    init(store: WeatherStore, site: WeatherSite, recording: DateInterval) {
        enabled = store.enabled
        gustLimitMPH = store.limits.gustMPH
        rainLimitPercent = store.limits.precipitationPercent
        let summary = store.summary(recording, at: site)
        status = summary.status
        warnings = summary.hasWarnings
        // summary checks consent, site and expiration. Never expose stale hours
        // or a previous site's weather while switching the active plan.
        switch summary.coverage {
        case .complete, .partial:
            hours = store.forecast?.hours.filter {
                $0.start < recording.end && $0.start.addingTimeInterval(3600) > recording.start
            } ?? []
        default:
            hours = []
        }
    }
}

public struct RecordingWeatherReader<Content: View>: View {
    @Environment(WeatherStore.self) private var store
    @Environment(\.weatherSite) private var site
    private let recording: DateInterval
    private let content: (RecordingForecastSnapshot) -> Content

    public init(recording: DateInterval, @ViewBuilder content: @escaping (RecordingForecastSnapshot) -> Content) {
        self.recording = recording
        self.content = content
    }

    public var body: some View {
        content(RecordingForecastSnapshot(store: store, site: site, recording: recording))
    }
}
