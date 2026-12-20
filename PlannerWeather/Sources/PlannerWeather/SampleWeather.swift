#if DEBUG
import Foundation

// Debug launches keep sample and live verification separate from saved preferences.
private func report(_ message: String) {
    FileHandle.standardOutput.write(Data("Planner WeatherKit: \(message)\n".utf8))
}

extension WeatherStore {
    static func forPlanner() -> WeatherStore {
        if ProcessInfo.processInfo.environment["SPECTRA_WEATHER_VERIFY"] == "greenwich" {
            let store = WeatherStore(defaults: nil) { site in
                guard site == WeatherSite(latitude: 51.48, longitude: 0) else {
                    report("Skipped a non-Greenwich site")
                    throw CancellationError()
                }
                do {
                    let result = try await SiteForecast.fetch(site)
                    let interval = DateInterval(start: .now, duration: 8 * 3600)
                    let weather = RecordingWeather.evaluate(interval, hours: result.hours, limits: WarningLimits())
                    report("Greenwich: \(result.hours.count) hours, updated \(result.updated), " +
                           "expires \(result.expires), attribution \(result.credit != nil), " +
                           "hours with gusts \(result.hours.compactMap(\.gustMPH).count), " +
                           "8h coverage \(weather.coverage), wind runs \(weather.wind.count), rain runs \(weather.rain.count)")
                    return result
                } catch {
                    report("Greenwich fetch failed: \(error.localizedDescription) (\((error as NSError).domain) \((error as NSError).code))")
                    throw error
                }
            }
            store.enabled = true
            return store
        }
        guard let mode = ProcessInfo.processInfo.environment["SPECTRA_WEATHER_SAMPLE"] else { return WeatherStore() }
        let store = WeatherStore(defaults: nil) { _ in
            let now = Date.now
            let first = mode == "render" ? Date(timeIntervalSince1970: 1781913600) :
                Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 3600) * 3600)
            let hours = (0..<240).map { index in
                let hour = index % 24
                let gust = mode != "render" || [22, 23, 0].contains(hour)
                let rain = mode != "render" || [0, 1].contains(hour)
                return ForecastHour(start: first.addingTimeInterval(Double(index * 3600)),
                                    gustMPH: gust ? 32 : 15, rainChance: rain ? 0.6 : nil)
            }
            return SiteForecast(updated: now, expires: now.addingTimeInterval(3600), hours: hours, credit: nil)
        }
        store.enabled = mode != "off"
        return store
    }
}
#endif
