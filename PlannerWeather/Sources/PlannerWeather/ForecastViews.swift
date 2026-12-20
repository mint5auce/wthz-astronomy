import SwiftUI

/// Keeps consent accessible even when the Sun rules out every recommendation.
public struct LocalForecastAccess: View {
    @Environment(WeatherStore.self) private var store
    @State private var confirm = false

    private let zone: TimeZone

    public init(timeZone: TimeZone = TimeZone(identifier: "Europe/London")!) {
        zone = timeZone
    }

    public var body: some View {
        if store.enabled {
            VStack(alignment: .leading) {
                Toggle("Local forecasts", isOn: Bindable(store).enabled).toggleStyle(.switch)
                ForecastCredit(clock: WeatherClock(zone: zone))
            }
        } else {
            Button { confirm = true } label: {
                Label("Enable local forecasts", systemImage: "cloud")
                    #if os(iOS)
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    #else
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #endif
            }
                .buttonStyle(.plain)
                .accessibilityIdentifier("weather.enable")
                .alert("Enable local forecasts?", isPresented: $confirm) {
                    Button("Not now", role: .cancel) {}
                    Button("Enable") { store.enabled = true }
                } message: { Text(privacyMessage) }
        }
    }
}

public struct RecordingForecast: View {
    @Environment(WeatherStore.self) private var store
    @Environment(\.weatherSite) private var site
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var details = false
    @State private var expanded = false
    private let compact: Bool
    let name: String
    let recording: DateInterval
    let clock: WeatherClock

    public init(siteName: String, recording: DateInterval, timeZone: TimeZone = .gmt, compact: Bool = false) {
        self.compact = compact
        name = siteName
        self.recording = recording
        clock = WeatherClock(zone: timeZone)
    }

    public var body: some View {
        let weather = store.summary(recording, at: site)
        Group {
            if !store.enabled {
                LocalForecastAccess()
            } else {
                #if os(iOS)
                phone(weather)
                #else
                desktop(weather)
                #endif
            }
        }
        #if os(iOS)
        .sheet(isPresented: $details) {
            ScrollView { WeatherDetails(name: name, recording: recording, clock: clock) }
                .padding(.top, 8).presentationBackground(panel)
                .presentationDetents([.height(560), .large]).presentationDragIndicator(.visible)
        }
        #endif
    }

    #if os(iOS)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size

    private var panel: Color {
        scheme == .dark ? Color(red: 0.153, green: 0.153, blue: 0.169) : .white
    }

    private func phone(_ weather: RecordingWeather) -> some View {
        let show = expanded && weather.hasWarnings
        return VStack(alignment: .leading, spacing: show ? 12 : 3) {
            Button {
                if weather.hasWarnings {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) { expanded.toggle() }
                } else { details = true }
            } label: {
                HStack(spacing: 8) {
                    if show { Text("Recording forecast").font(.headline) }
                    else { WarningSummary(weather: weather, compact: false).font(.subheadline) }
                    Spacer(minLength: 0)
                    Image(systemName: weather.hasWarnings ? "chevron.down" : "chevron.right")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(show ? 180 : 0)).frame(width: 20)
                }
                .padding(.vertical, 12).contentShape(Rectangle()).padding(.vertical, -12)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("weather.summary")
            .accessibilityHint(weather.hasWarnings ? (show ? "Collapse forecast" : "Expand forecast") : "Forecast details")
            if show {
                if size.isAccessibilitySize {
                    Text(weather.description(clock))
                } else {
                    WeatherTimeline(recording: recording, weather: weather, clock: clock)
                }
                if weather.coverage == .partial { Text(weather.status).font(.footnote) }
            }
            if store.forecast != nil {
                HStack(spacing: 0) {
                    ForecastCredit(clock: clock)
                    Spacer(minLength: 0)
                    if show {
                        Button { details = true } label: {
                            Label("Forecast details", systemImage: "info.circle")
                                .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .accessibilityIdentifier("weather.details")
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, show ? 16 : 10)
    }
    #else
    @State private var disclosure: Bool?

    private func desktop(_ weather: RecordingWeather) -> some View {
        let show = weather.hasWarnings && (disclosure ?? !compact)
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Button {
                        if weather.hasWarnings { disclosure = !show }
                        else { details = true }
                    } label: {
                        HStack {
                            Image(systemName: show ? "chevron.down" : "chevron.right").foregroundStyle(.secondary)
                            Text("Recording forecast").font(.system(size: 16, weight: .semibold))
                        }
                    }.buttonStyle(.plain)
                    Button("Forecast details", systemImage: "info.circle") { details = true }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityIdentifier("weather.details")
                        .popover(isPresented: $details, arrowEdge: .top) {
                            ScrollView { WeatherDetails(name: name, recording: recording, clock: clock) }
                                .frame(width: 400, height: 495)
                        }
                }
                if show { ForecastCredit(clock: clock) }
            }
            Divider().frame(height: show ? 50 : 22)
            if show {
                WeatherTimeline(recording: recording, weather: weather, clock: clock)
            } else if weather.hasWarnings {
                WarningSummary(weather: weather, compact: true)
            }
            if !weather.status.isEmpty {
                Text(weather.status).foregroundStyle(.secondary)
            }
            if !show {
                Spacer(minLength: 0)
                ForecastCredit(clock: clock)
            }
        }.onChange(of: compact) { disclosure = nil }
    }
    #endif
}

private struct WarningSummary: View {
    let weather: RecordingWeather
    let compact: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { labels }.fixedSize()
            VStack(alignment: .leading, spacing: 5) { labels }
        }
    }

    @ViewBuilder private var labels: some View {
        if let gust = weather.peakGust { HazardLabel(gust: gust, compact: compact) }
        if !weather.rain.isEmpty { HazardLabel(gust: nil, compact: compact) }
        if !weather.status.isEmpty {
            Text(compact && weather.coverage == .partial ? "Partial" : weather.status)
                .foregroundStyle(.secondary)
        }
    }
}

public struct WindowForecast: View {
    @Environment(WeatherStore.self) private var store
    @Environment(\.weatherSite) private var site
    let recording: DateInterval?
    public init(_ recording: DateInterval?) { self.recording = recording }

    public var body: some View {
        if store.enabled {
            Group {
                if let recording {
                    WarningSummary(weather: store.summary(recording, at: site), compact: true)
                        .font(.system(size: 13))
                } else {
                    Text("Forecast")
                }
            }
            #if os(macOS)
            .frame(width: 196, alignment: .leading)
            #endif
        }
    }
}

public struct WindowForecastCredit: View {
    @Environment(WeatherStore.self) private var store
    public init() {}
    public var body: some View {
        if store.enabled { ForecastCredit(clock: WeatherClock(zone: .gmt)) }
    }
}

#if os(iOS)
/// Compact comparison column. Keep missing or incomplete coverage distinct from an all-clear.
public struct WindowConditions: View {
    @Environment(WeatherStore.self) private var store
    @Environment(\.weatherSite) private var site
    @Environment(\.colorScheme) private var scheme
    private let recording: DateInterval

    public init(_ recording: DateInterval) { self.recording = recording }

    public var body: some View {
        let weather = store.summary(recording, at: site)
        HStack(spacing: 6) {
            if let gust = weather.peakGust {
                Image(systemName: "wind").accessibilityLabel("Gusts to \(gust) mph")
                    .foregroundStyle(HazardLabel.tint(wind: true, dark: scheme == .dark))
            }
            if !weather.rain.isEmpty {
                Image(systemName: "cloud.rain.fill").accessibilityLabel("Rain forecast")
                    .foregroundStyle(HazardLabel.tint(wind: false, dark: scheme == .dark))
            }
            if weather.coverage != .complete {
                Image(systemName: weather.coverage == .loading ? "clock" : "exclamationmark.circle")
                    .accessibilityLabel(weather.status)
            } else if !weather.hasWarnings {
                Text("No alerts").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
