import Foundation
import Testing
@testable import PlannerWeather

private let midnight = Date(timeIntervalSince1970: 1781913600)
private let site = WeatherSite(latitude: 51.48231, longitude: -0.01627)
private func minute(_ offset: Int) -> Date { midnight.addingTimeInterval(Double(offset * 60)) }
private func span(_ a: Int, _ b: Int) -> DateInterval { DateInterval(start: minute(a), end: minute(b)) }
private func hour(_ offset: Int, gust: Double? = 10, rain: Double? = nil) -> ForecastHour {
    ForecastHour(start: minute(offset), gustMPH: gust, rainChance: rain)
}

@Test func midnightOverlapAndPriority() {
    let result = RecordingWeather.evaluate(span(-21, 9), hours: [
        hour(-60, gust: 25), hour(0, gust: 32, rain: 0.40), hour(60, gust: 70)
    ], limits: WarningLimits())
    #expect(result.coverage == .complete)
    #expect(result.wind == [span(-21, 9)])
    #expect(result.rain == [span(0, 9)])
    #expect(result.peakGust == 32)
    #expect(result.peakChance == 40)
    #expect(result.description(WeatherClock(zone: .gmt)) == "Gusts to 32 mph, 23:39 – 00:09. Rain forecast, 00:00 – 00:09")
}

@Test func halfOpenBoundariesAndUnroundedThresholds() {
    let result = RecordingWeather.evaluate(span(0, 60), hours: [
        hour(-60, gust: 50), hour(0, gust: 24.99, rain: 0.399), hour(60, rain: 1)
    ], limits: WarningLimits())
    #expect(!result.hasWarnings)
    #expect(result.status == "Below thresholds")
}

@Test func gapAndMissingGustDoNotSuppressRain() {
    let result = RecordingWeather.evaluate(span(-20, 235), hours: [
        hour(0, gust: 30, rain: 0.55), hour(120, gust: nil, rain: 0.8)
    ], limits: WarningLimits())
    #expect(result.coverage == .partial)
    #expect(result.gaps == [span(-20, 0), span(60, 120), span(180, 235)])
    #expect(result.missingGusts)
    #expect(result.rain == [span(0, 60), span(120, 180)])
    #expect(result.peakChance == 80)
    #expect(result.wind == [span(0, 60)])
}

@Test func entireDayIncludesInterveningHours() {
    let hours = (0..<24).map { hour($0 * 60, gust: $0 == 13 ? 29 : 12) }
    let result = RecordingWeather.evaluate(span(0, 1440), hours: hours, limits: WarningLimits())
    #expect(result.wind == [span(780, 840)])
    #expect(result.coverage == .complete)
    #expect(RecordingWeather.evaluate(span(1440, 1441), hours: hours, limits: WarningLimits()).coverage == .unavailable)
}

private actor Provider {
    var requests: [WeatherSite] = []
    func load(_ site: WeatherSite) throws -> SiteForecast {
        requests.append(site)
        if requests.count > 1 { throw URLError(.notConnectedToInternet) }
        return SiteForecast(updated: minute(0), expires: minute(15), hours: [hour(0, gust: 30, rain: 0.7)], credit: nil)
    }
}

@Test @MainActor func consentReuseExpiryAndSiteChange() async throws {
    let key = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: key))
    defer { defaults.removePersistentDomain(forName: key) }
    let provider = Provider()
    let store = WeatherStore(defaults: defaults) { try await provider.load($0) }
    await store.refresh(site, at: minute(0))
    #expect(await provider.requests.isEmpty)
    store.enabled = true
    await store.refresh(site, at: minute(0))
    #expect(store.summary(span(1, 30), at: site).hasWarnings)
    let snapshot = RecordingForecastSnapshot(store: store, site: site, recording: span(1, 30))
    #expect(snapshot.enabled && snapshot.warnings && snapshot.hours.first?.gustMPH == 30)
    #expect(RecordingForecastSnapshot(store: store, site: site, recording: span(60, 90)).hours.isEmpty)
    store.limits = WarningLimits(gustMPH: 31, precipitationPercent: 71)
    await store.refresh(site, at: minute(10))
    #expect(!store.summary(span(1, 30), at: site).hasWarnings)
    #expect(await provider.requests == [WeatherSite(latitude: 51.48, longitude: -0.02)])
    let restored = WeatherStore(defaults: defaults)
    #expect(restored.enabled && restored.limits == store.limits)
    await store.refresh(site, at: minute(15))
    #expect(store.summary(span(1, 30), at: site).coverage == .stale)
    #expect(RecordingForecastSnapshot(store: store, site: site, recording: span(1, 30)).hours.isEmpty)
    let next = WeatherSite(latitude: -33.876, longitude: 151.21)
    #expect(store.summary(span(1, 30), at: next).coverage == .loading)
    await store.refresh(next, at: minute(16))
    #expect(store.forecast == nil)
    #expect(store.summary(span(1, 30), at: next).coverage == .unavailable)
    store.enabled = false
    #expect(!RecordingForecastSnapshot(store: store, site: site, recording: span(1, 30)).enabled)
    #expect(!WeatherStore(defaults: defaults).enabled)
}
