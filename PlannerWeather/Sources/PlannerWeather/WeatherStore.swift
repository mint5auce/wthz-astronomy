import Security
import CoreLocation
import SwiftUI
import WeatherKit

struct SiteForecast: Sendable {
    let updated: Date
    let expires: Date
    let hours: [ForecastHour]
    let credit: WeatherAttribution?

    static func fetch(_ site: WeatherSite) async throws -> Self {
        #if os(macOS)
        // The ordinary local SwiftPM build is ad hoc signed.
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, "com.apple.developer.weatherkit" as CFString, nil) as? Bool == true
        else { throw WeatherFailure.unsigned }
        #endif
        let start = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970 / 3600) * 3600)
        let location = CLLocation(latitude: site.latitude, longitude: site.longitude)
        let query = WeatherQuery.hourly(startDate: start, endDate: start.addingTimeInterval(240 * 3600))
        let forecast = try await WeatherService.shared.weather(for: location, including: query)
        try Task.checkCancellation()
        let credit = try await WeatherService.shared.attribution
        let hours = forecast.map { hour in
            ForecastHour(start: hour.date, gustMPH: hour.wind.gust?.converted(to: .milesPerHour).value,
                         rainChance: hour.precipitation == .rain ? hour.precipitationChance : nil,
                         temperatureCelsius: hour.temperature.converted(to: .celsius).value,
                         symbolName: hour.symbolName)
        }.sorted { $0.start < $1.start }
        return Self(updated: forecast.metadata.date, expires: forecast.metadata.expirationDate,
                    hours: hours, credit: credit)
    }
}

enum WeatherFailure: Error { case unsigned }

@Observable @MainActor
final class WeatherStore {
    private let defaults: UserDefaults?
    private let fetch: @Sendable (WeatherSite) async throws -> SiteForecast
    private var site: WeatherSite?
    private(set) var forecast: SiteForecast?
    private(set) var loading = false
    private(set) var unsigned = false
    private(set) var now = Date.now
    var retry = 0

    var enabled: Bool {
        didSet {
            defaults?.set(enabled, forKey: "weather.enabled")
            if !enabled { forecast = nil }
        }
    }
    var limits: WarningLimits {
        didSet {
            defaults?.set(limits.gustMPH, forKey: "weather.gustMPH")
            defaults?.set(limits.precipitationPercent, forKey: "weather.precipitationPercent")
        }
    }

    init(defaults: UserDefaults? = .standard,
         fetch: @escaping @Sendable (WeatherSite) async throws -> SiteForecast = SiteForecast.fetch) {
        self.defaults = defaults
        self.fetch = fetch
        enabled = defaults?.bool(forKey: "weather.enabled") ?? false
        limits = WarningLimits(gustMPH: defaults?.object(forKey: "weather.gustMPH") as? Int ?? 25,
                               precipitationPercent: defaults?.object(forKey: "weather.precipitationPercent") as? Int ?? 40)
    }

    func summary(_ recording: DateInterval, at requested: WeatherSite) -> RecordingWeather {
        guard enabled, site == requested, let forecast else {
            return RecordingWeather(coverage: enabled && (site != requested || loading) ? .loading : .unavailable)
        }
        guard forecast.expires > now else { return RecordingWeather(coverage: .stale) }
        return .evaluate(recording, hours: forecast.hours, limits: limits)
    }

    func refresh(_ requested: WeatherSite, at instant: Date = .now) async {
        guard enabled, !Task.isCancelled else { return }
        now = instant
        if site != requested {
            site = requested
            forecast = nil
        }
        if let forecast, forecast.expires > now { return }
        loading = true
        unsigned = false
        defer { if site == requested { loading = false } }
        do {
            let value = try await fetch(requested)
            guard !Task.isCancelled, enabled, site == requested else { return }
            forecast = value
        } catch {
            // Never replace an expired reading with an apparent all-clear.
            if !Task.isCancelled, site == requested { unsigned = error is WeatherFailure }
        }
    }

    func monitor(_ requested: WeatherSite) async {
        while !Task.isCancelled && enabled {
            await refresh(requested)
            let remaining = forecast?.expires.timeIntervalSinceNow ?? 0
            let delay = remaining > 0 ? max(5, remaining) : 900
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
        }
    }
}

extension EnvironmentValues {
    #if os(iOS)
    @Entry public var localForecastsEnabled = false
    #endif
    @Entry var weatherSite = WeatherSite(latitude: 0, longitude: 0)
}

private struct WeatherHost: ViewModifier {
    let site: WeatherSite
    #if DEBUG
    @State private var store = WeatherStore.forPlanner()
    #else
    @State private var store = WeatherStore()
    #endif
    @Environment(\.scenePhase) private var phase

    private struct Request: Equatable {
        let site: WeatherSite
        let retry: Int
    }

    func body(content: Content) -> some View {
        let request = store.enabled && phase == .active ? Request(site: site, retry: store.retry) : nil
        content.environment(store).environment(\.weatherSite, site)
            #if os(iOS)
            .environment(\.localForecastsEnabled, store.enabled)
            #endif
            .task(id: request) {
                if let request { await store.monitor(request.site) }
            }
    }
}

public extension View {
    func plannerWeather(latitude: Double, longitude: Double) -> some View {
        modifier(WeatherHost(site: WeatherSite(latitude: latitude, longitude: longitude)))
    }
}
