import SwiftUI
import WeatherKit

struct ForecastCredit: View {
    @Environment(WeatherStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let clock: WeatherClock

    var body: some View {
        if let forecast = store.forecast {
            HStack(spacing: 6) {
                Text(store.now >= forecast.expires ? "Out of date" : "Updated " + clock.time(forecast.updated))
                Text("·")
                if let credit = forecast.credit {
                    AsyncImage(url: scheme == .dark ? credit.combinedMarkLightURL : credit.combinedMarkDarkURL) { image in
                        image.renderingMode(.template).resizable().scaledToFit()
                    } placeholder: {
                        Text(credit.serviceName)
                    }
                    .frame(width: 66, height: 14)
                    .accessibilityLabel(credit.serviceName)
                    Link(destination: credit.legalPageURL) { Text("Data sources").underline() }
                        .buttonStyle(.plain)
                } else {
                    Text("Sample forecast")
                }
            }.font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
        }
    }
}

struct WeatherDetails: View {
    @Environment(WeatherStore.self) private var store
    @Environment(\.weatherSite) private var site
    @Environment(\.dismiss) private var dismiss
    let name: String
    let recording: DateInterval
    let clock: WeatherClock

    var body: some View {
        @Bindable var settings = store
        let weather = store.summary(recording, at: site)
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Recording forecast").font(.title3.bold())
                Spacer()
                Button("Close", systemImage: "xmark.circle.fill") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.title2).foregroundStyle(.secondary)
            }
            let label = clock.zone.secondsFromGMT(for: recording.start) == clock.zone.secondsFromGMT(for: recording.end)
                ? clock.zone.abbreviation(for: recording.start) ?? "" : ""
            Text("\(name) · \(clock.span(recording)) \(label)")
                .foregroundStyle(.secondary)
            Divider()
            if let gust = weather.peakGust {
                ranges(weather.wind, gust: gust)
            }
            if let chance = weather.peakChance {
                VStack(alignment: .leading, spacing: 5) {
                    ranges(weather.rain, gust: nil)
                    Text("\(chance)% chance of precipitation").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if !weather.status.isEmpty {
                Text(weather.status).fontWeight(.medium)
                if store.unsigned {
                    Text("This build needs a WeatherKit provisioning profile.").foregroundStyle(.secondary)
                } else if weather.coverage == .unavailable || weather.coverage == .stale {
                    Text("Check your connection and the recording date. Hourly forecasts cover up to 10 days.").foregroundStyle(.secondary)
                    Button("Retry") { store.retry += 1 }
                }
                if weather.missingGusts { Text("Some hours have no gust estimate.").foregroundStyle(.secondary) }
                ForEach(weather.gaps, id: \.start) { gap in
                    Text("No data for " + clock.span(gap)).foregroundStyle(.secondary)
                }
            }
            ForecastCredit(clock: clock)
            Divider()
            Toggle("Local forecasts", isOn: Binding(get: { store.enabled }, set: { value in
                store.enabled = value
                if !value { dismiss() }
            })).toggleStyle(.switch).fontWeight(.semibold)
            #if os(iOS)
            .tint(.green)
            #endif
            Text(privacyMessage).font(.subheadline).foregroundStyle(.secondary)
            Divider()
            Text("Warn me at or above").fontWeight(.semibold)
            Stepper(value: $settings.limits.gustMPH, in: 1...200) {
                LabeledContent("Wind gusts", value: "\(store.limits.gustMPH) mph")
            }
            Stepper(value: $settings.limits.precipitationPercent, in: 1...100) {
                LabeledContent("Precipitation chance", value: "\(store.limits.precipitationPercent)%")
            }
            Text("Applies when rain or showers are forecast.").font(.footnote).foregroundStyle(.secondary)
        }.padding(20).fixedSize(horizontal: false, vertical: true)
    }

    private func ranges(_ intervals: [DateInterval], gust: Int?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top) {
                HazardLabel(gust: gust)
                Spacer()
                Text(intervals.map(clock.span).joined(separator: "\n")).monospacedDigit().fixedSize()
            }
            VStack(alignment: .leading) {
                HazardLabel(gust: gust)
                Text(intervals.map(clock.span).joined(separator: "\n")).monospacedDigit()
            }
        }
    }
}

let privacyMessage = "Apple Weather receives the selected observing site’s coordinates rounded to two decimal places. You can still plan offline."
