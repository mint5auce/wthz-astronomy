import CryptoKit
import Foundation
import Testing
@testable import WTHzAstronomy

private let when = Date(timeIntervalSince1970: 1_781_913_600)

private func sample(_ position: String = "5148,-3012", format: String = ZenithTrack.format, flat: Bool = false) -> Data {
    var body = Data((format + position + "\n").utf8)
    for row in 0..<720 {
        // Channel values distinguish adjacent rows, including 719 -> 0.
        for channel in 0..<111 {
            let value = UInt16((flat ? 0 : row) + channel)
            body.append(UInt8(truncatingIfNeeded: value))
            body.append(UInt8(value >> 8))
        }
    }
    return Data(SHA256.hash(data: body)) + body
}

@Test func rejectInvalidTrack() throws {
    let data = sample()
    #expect(ZenithTrack(data) != nil)
    #expect(ZenithTrack(Data()) == nil)
    #expect(ZenithTrack(data.dropLast()) == nil)
    #expect(ZenithTrack(data + Data([0])) == nil)
    for index in [0, 42, data.count - 1] {
        var changed = data
        changed[index] ^= 1
        #expect(ZenithTrack(changed) == nil)
    }
    #expect(ZenithTrack(sample("9001,0")) == nil)
    #expect(ZenithTrack(sample("0,-18001")) == nil)
    #expect(ZenithTrack(sample(format: ZenithTrack.format.replacingOccurrences(of: "fwhmDeg=20", with: "fwhmDeg=12"))) == nil)
}

@Test func restrictSurveyToSiteAndModel() throws {
    let track = try #require(ZenithTrack(sample()))
    let correct = track.antenna
    #expect(correct.latitude == 51.48 && correct.eastLongitude == -30.12)
    for wrong in [
        Antenna(latitude: 51.48, eastLongitude: -30.12, pointing: .zenith, halfPowerWidth: 12)!,
        Antenna(latitude: 51.48, eastLongitude: 30.12, pointing: .zenith, halfPowerWidth: 20)!,
        Antenna(latitude: 51.49, eastLongitude: -30.12, pointing: .zenith, halfPowerWidth: 20)!,
        Antenna(latitude: 51.48, eastLongitude: -30.12, pointing: .fixed(azimuth: 0, elevation: 75), halfPowerWidth: 20)!
    ] {
        #expect(track.survey.spectrum(at: when, station: wrong) == nil)
        #expect(!Forecast(now: when, station: wrong, survey: track.survey).hasSurvey)
    }
    let expiry = Date(timeIntervalSince1970: 1_861_920_000)
    #expect(track.survey.prediction(start: expiry.addingTimeInterval(-1800), station: correct) == nil)
    #expect(track.survey.prediction(start: expiry.addingTimeInterval(-1801), station: correct) != nil)
    let ranked = try #require(Forecast(now: when, station: correct, survey: track.survey).next)
    let direct = try #require(track.survey.prediction(start: ranked.start, station: correct))
    #expect(ranked.line?.spectrum == direct.spectrum)
    #expect(ranked.line?.mean == direct.mean)
    #expect(ranked.line?.peak == direct.peak)
}

@Test func westernLongitudeAndWrap() throws {
    let track = try #require(ZenithTrack(sample()))
    // Find 359.75° local sidereal angle using the package clock.
    var time = when
    for _ in 0..<4 {
        let angle = time.greenwichSidereal * 180 / .pi - 30.12
        time.addTimeInterval((359.75 - angle).remainder(dividingBy: 360) * 86164 / 360)
    }
    let values = try #require(track.survey.spectrum(at: time, station: track.antenna))
    #expect(abs(values[0] - 3.595) < 0.00001)
    #expect(abs(values[110] - 4.695) < 0.00001)
}

@Test func quantisedZenithPeakUsesMiddleOfFirstPlateau() {
    // The six tied minutes are positions 9...14 of a recording in a longer timeline.
    var values = Array(repeating: 44.08, count: 44)
    for i in 22...27 { values[i] = 44.09 }
    values[38] = 44.09
    let samples = values[13...43]
    #expect(Survey.peakIndex(in: samples, zenith: true) == 24)
    #expect(Survey.peakIndex(in: samples, zenith: false) == 22)
    #expect(Survey.peakIndex(in: values[23...43], zenith: true) == 25)
    #expect(Survey.peakIndex(in: values[28...43], zenith: true) == 38)
}

@Test func eightHourScanCrossesMidnightAndPairsQuietSkyWithTheCrossing() throws {
    // This artificial spectrum rises monotonically during this UTC interval.
    // Its brightest complete half hour is the last and the quietest is the first.
    let track = try #require(ZenithTrack(sample("5148,0")))
    let start = when.addingTimeInterval(-245 * 60)
    let request = try #require(ScanSearch(earliestStart: start, horizonMinutes: 1, durationMinutes: 480))
    let ranking = request.rank(station: track.antenna, survey: track.survey)
    let scan = try #require(ranking.windows.first)
    let target = try #require(scan.target)
    let reference = try #require(scan.reference)
    #expect(scan.interval == DateInterval(start: start, duration: 8 * 3600))
    #expect(scan.interval.end == when.addingTimeInterval(235 * 60))
    #expect(reference.interval == DateInterval(start: start, duration: 1800))
    #expect(target.interval == DateInterval(start: scan.interval.end.addingTimeInterval(-1800), duration: 1800))
    let crossing = try #require(scan.crossing)
    #expect(abs(crossing.timeIntervalSince(when) - 13099) < 1)
    #expect(target.interval.contains(crossing))
    #expect(target.peak == scan.interval.end)
    #expect(target.peak.timeIntervalSince(crossing) > 900)
    let contrast = try #require(scan.contrast)
    #expect(abs(contrast - 2.25616) < 0.0001)
    #expect(scan.minimumSun == track.antenna.minimumSolarSeparation(in: scan.interval))
}

@Test func scanRequiresCoverageAndPositiveContrast() throws {
    let track = try #require(ZenithTrack(sample("5148,0", flat: true)))
    let station = track.antenna
    let scan = try #require(ScanSearch(earliestStart: when, horizonMinutes: 30, durationMinutes: 480))
    #expect(scan.rank(station: station, survey: nil).issue == .surveyUnavailable)
    #expect(scan.rank(station: station, survey: track.survey).issue == .insufficientReference)
    let preview = try #require(scan.preview(station: station, survey: track.survey))
    #expect(preview.crossing != nil && preview.contrast == nil)
    let miss = try #require(ScanSearch(earliestStart: when, horizonMinutes: 60, durationMinutes: 60))
    #expect(miss.rank(station: station, survey: track.survey).issue == .noCrossing)
    let short = try #require(ScanSearch(earliestStart: when, horizonMinutes: 2, durationMinutes: 59))
    #expect(short.rank(station: station, survey: track.survey).windows.first?.interval.start == when)
    let end = Date(timeIntervalSince1970: 1_861_920_000 - 3600)
    let expiry = try #require(ScanSearch(earliestStart: end, horizonMinutes: 2, durationMinutes: 59))
    #expect(expiry.preview(station: station, survey: track.survey) != nil)
    #expect(expiry.rank(station: station, survey: track.survey).issue == .surveyUnavailable)
}

@Test func sunBetweenEndpointsVetoesEntireScan() throws {
    let track = try #require(ZenithTrack(sample("5148,0")))
    let station = try #require(Antenna(latitude: 51.48, eastLongitude: 0, pointing: .zenith,
                                       halfPowerWidth: 20, exclusion: 30))
    let start = when.addingTimeInterval(8 * 3600)
    let request = try #require(ScanSearch(earliestStart: start, horizonMinutes: 1, durationMinutes: 480))
    let result = request.rank(station: station, survey: track.survey)
    #expect(result.windows.isEmpty && result.issue == .sunExcluded)
    let rejected = try #require(result.strongestExcluded)
    #expect(station.solarSeparation(at: start) > 31)
    #expect(station.solarSeparation(at: rejected.interval.end) > 31)
    #expect(rejected.minimumSun < 29 && rejected.excluded)
    #expect(request.preview(station: station, survey: track.survey) == rejected)
}

@Test func rankedScansMatchExactPreviews() throws {
    let track = try #require(ZenithTrack(sample()))
    let search = try #require(ScanSearch(earliestStart: when, horizonMinutes: 1440, durationMinutes: 480))
    let result = search.rank(station: track.antenna, survey: track.survey)
    #expect(result.windows.count == 3)
    for (i, scan) in result.windows.enumerated() {
        let request = try #require(ScanSearch(earliestStart: scan.id, horizonMinutes: 1, durationMinutes: 480))
        #expect(request.preview(station: track.antenna, survey: track.survey) == scan)
        let target = try #require(scan.target)
        let reference = try #require(scan.reference)
        #expect(target.interval.end <= reference.interval.start || reference.interval.end <= target.interval.start)
        #expect(track.antenna.crossings(in: reference.interval).isEmpty)
        let contrast = try #require(scan.contrast)
        for previous in result.windows.prefix(i) {
            #expect(abs(previous.id.timeIntervalSince(scan.id)) >= 7200)
            #expect(try #require(previous.contrast) >= contrast)
        }
    }
}

@Test func minimumContrastDurationUsesBothHalves() throws {
    let track = try #require(ZenithTrack(sample("5148,0")))
    let start = when.addingTimeInterval(3 * 3600 + 17)
    let request = try #require(ScanSearch(earliestStart: start, horizonMinutes: 1, durationMinutes: 60))
    let preview = try #require(request.preview(station: track.antenna, survey: track.survey))
    #expect(preview.interval.start == start)
    #expect(preview.reference?.interval == DateInterval(start: start, duration: 1800))
    #expect(preview.target?.interval == DateInterval(start: start.addingTimeInterval(1800), duration: 1800))
    #expect(try #require(preview.contrast) > 0)
    #expect(ScanSearch(earliestStart: when, horizonMinutes: 10080, durationMinutes: 1440) != nil)
    for (horizon, duration) in [(0, 30), (10081, 30), (10, 0), (10, 1441), (Int.max, Int.max)] {
        #expect(ScanSearch(earliestStart: when, horizonMinutes: horizon, durationMinutes: duration) == nil)
    }
}

@Test func weeklyZenithForecastRequiresFullCoverage() throws {
    let track = try #require(ZenithTrack(sample("5148,0")))
    let forecast = Forecast(now: when, station: track.antenna, survey: track.survey, horizon: .week)
    let search = try #require(ScanSearch(earliestStart: when, horizonMinutes: 7 * 1440, durationMinutes: 30))
    let best = try #require(search.rank(station: track.antenna, survey: track.survey).windows.first)
    #expect(forecast.next?.start == best.interval.start)
    #expect(forecast.next?.line?.mean == best.brightness.mean)

    let nearExpiry = Date(timeIntervalSince1970: 1_861_920_000).addingTimeInterval(-3 * 86400)
    let daily = Forecast(now: nearExpiry, station: track.antenna, survey: track.survey)
    let weekly = Forecast(now: nearExpiry, station: track.antenna, survey: track.survey, horizon: .week)
    #expect(daily.hasSurvey)
    #expect(!weekly.hasSurvey)
    #expect(weekly.alternatives.contains { $0.start.timeIntervalSince(nearExpiry) > 6 * 86400 })
}
