import Foundation
import Testing
import WTHzAstronomy

private let midnight = Date(timeIntervalSince1970: 1_781_913_600) // 2026-06-20 UTC
private let day = DateInterval(start: midnight, duration: 86_400)
private let greenwich = Antenna(latitude: 51.48, eastLongitude: 0, pointing: .zenith,
                                halfPowerWidth: 12, exclusion: 15)!

@Test func matchesIndependentAstropy() throws {
    // wthz-spectra-ios/Verification/reference.py, vacuum AltAz at sea level. Times are seconds after midnight.
    let cases: [(Double, Double, Pointing, [Double], [Double], Double)] = [
        (51.48, 0, .zenith, [13101.326321, 37142.674666], [89.545389, 32.713142], 28.045703),
        (24.73461, 46.69823, .zenith, [32237.741786, 81816.470223], [1.299956, 123.261222], 1.299957),
        (51.48, 0, .fixed(azimuth: 180, elevation: 60), [6348.754762, 43895.281102], [126.521147, 1.954298], 1.954297),
        (38.4331, -79.8398, .fixed(azimuth: 120, elevation: 45), [14661.691497, 55437.250291], [140.248246, 14.979920], 14.078086)
    ]
    for (lat, lon, pointing, times, angles, minimum) in cases {
        let antenna = try #require(Antenna(latitude: lat, eastLongitude: lon, pointing: pointing, exclusion: 15))
        let result = antenna.geometry(in: day)
        try #require(result.crossings.count == times.count)
        #expect(abs(result.minimumSun - minimum) < 0.05)
        #expect(result.excluded == (minimum < 15.1))
        for i in times.indices {
            let crossing = result.crossings[i]
            let interval = DateInterval(start: crossing.addingTimeInterval(-900), duration: 1800)
            let angle = antenna.minimumSolarSeparation(in: interval)
            print(lat, lon, pointing, crossing.timeIntervalSince(midnight), angle, result.minimumSun)
            #expect(abs(crossing.timeIntervalSince(midnight) - times[i]) < 10)
            #expect(abs(angle - angles[i]) < 0.05)
            #expect(abs(antenna.direction(at: crossing).latitude) < 1e-6)
        }
    }
}

@Test func zenithIsExplicitAndValidated() throws {
    #expect(greenwich.elevation == 90)
    #expect(greenwich.declinationOfDate == greenwich.latitude)
    let upright = Antenna(latitude: 51.48, eastLongitude: 0, pointing: .fixed(azimuth: 73, elevation: 90),
                          halfPowerWidth: 12, exclusion: 15)
    #expect(upright == greenwich)
    #expect(Antenna(latitude: .nan, eastLongitude: 0, pointing: .zenith) == nil)
    #expect(Antenna(latitude: -91, eastLongitude: 0, pointing: .zenith) == nil)
    #expect(Antenna(latitude: 1, eastLongitude: 181, pointing: .zenith) == nil)
    #expect(Antenna(latitude: 1, eastLongitude: 1, pointing: .fixed(azimuth: -1, elevation: 60)) == nil)
    #expect(Antenna(latitude: 1, eastLongitude: 1, pointing: .fixed(azimuth: 20, elevation: 91)) == nil)
    #expect(Antenna(latitude: 1, eastLongitude: 1, pointing: .zenith, halfPowerWidth: 0) == nil)
    #expect(Antenna(latitude: 1, eastLongitude: 1, pointing: .zenith, exclusion: 181) == nil)
    let inclined = try #require(Antenna(latitude: 51.48, eastLongitude: 0, pointing: .fixed(azimuth: 180, elevation: 60)))
    #expect(abs(inclined.declinationOfDate - 21.48) < 1e-10)
    #expect(inclined.direction(at: midnight).lsrkProjectionKms == nil)
    #expect(greenwich.direction(at: midnight).lsrkProjectionKms != nil)
}

@Test func boundariesAreClosedAndIndependentOfSearchOrigin() throws {
    let both = greenwich.crossings(in: day)
    try #require(both.count == 2)
    let point = DateInterval(start: both[0], duration: 0)
    #expect(greenwich.crossings(in: point) == [both[0]])
    #expect(greenwich.minimumSolarSeparation(in: point) == greenwich.solarSeparation(at: both[0]))
    #expect(greenwich.crossings(in: DateInterval(start: both[0], end: both[1])) == both)
    let short = DateInterval(start: midnight.addingTimeInterval(15_000), duration: 3.5)
    #expect(greenwich.crossings(in: short).isEmpty)
    #expect(greenwich.minimumSolarSeparation(in: short) == greenwich.solarSeparation(at: short.end))
    let twoDays = DateInterval(start: midnight.addingTimeInterval(-43_200), duration: 172_800)
    let all = greenwich.crossings(in: twoDays)
    #expect(all.count == 4)
    #expect(all.filter(day.contains) == both)
}

@Test func noCrossingDoesNotSuppressSolarGeometry() throws {
    let polar = try #require(Antenna(latitude: 80, eastLongitude: -20, pointing: .zenith, exclusion: 80))
    let result = polar.geometry(in: day)
    #expect(result.crossings.isEmpty)
    #expect((55...58).contains(result.minimumSun))
    #expect(result.excluded)
    #expect(Forecast(now: midnight, station: polar, survey: nil).next == nil)
}

@Test func radioVelocityAtZenith() throws {
    for (lat, lon, time, mhz, kms) in [(24.73461, 46.69823, "2023-06-16T07:25:00Z", 1420.3984375, 1.800694995),
                                        (38.4331, -79.8398, "2024-02-03T03:15:00Z", 1420.25, 9.540674722)] {
        let antenna = try #require(Antenna(latitude: lat, eastLongitude: lon, pointing: .zenith))
        let ray = antenna.direction(at: try Date(time, strategy: .iso8601))
        let velocity = VelocityMeasurement(frequencyMHz: mhz, projectionKms: ray.lsrkProjectionKms)
        let lsrk = try #require(velocity.lsrkKms)
        print(time, velocity.telescopeKms, lsrk)
        #expect(abs(lsrk - kms) < 0.05)
    }
}

@Test func resolvesGrazingPairInsideOneBracket() throws {
    // Numerical regression against the same mean-of-date model in pyERFA.
    let span = DateInterval(start: midnight.addingTimeInterval(24_900), duration: 300)
    let grazing = try #require(Antenna(latitude: 63.0152, eastLongitude: 0, pointing: .zenith))
    let roots = grazing.crossings(in: span)
    try #require(roots.count == 2)
    #expect(abs(roots[0].timeIntervalSince(midnight) - 25_083.397) < 0.01)
    #expect(abs(roots[1].timeIntervalSince(midnight) - 25_160.196) < 0.01)
    let missed = try #require(Antenna(latitude: 63.016, eastLongitude: 0, pointing: .zenith))
    #expect(missed.crossings(in: span).isEmpty)
}

@Test func widthAndSolarLimitAreIndependentOfPointing() throws {
    let instant = DateInterval(start: midnight, duration: 0)
    let angle = greenwich.solarSeparation(at: midnight)
    let nearLimit = try #require(Antenna(latitude: 51.48, eastLongitude: 0, pointing: .zenith,
                                         halfPowerWidth: 8, exclusion: angle - 0.05))
    let clear = try #require(Antenna(latitude: 51.48, eastLongitude: 0, pointing: .zenith,
                                    halfPowerWidth: 30, exclusion: angle - 0.15))
    #expect(nearLimit.geometry(in: instant).excluded)
    #expect(!clear.geometry(in: instant).excluded)
    #expect(nearLimit.crossings(in: day) == clear.crossings(in: day))

    let wide = try #require(Antenna(latitude: -29, eastLongitude: 0, pointing: .zenith, halfPowerWidth: 12))
    let narrow = try #require(Antenna(latitude: -29, eastLongitude: 0, pointing: .zenith, halfPowerWidth: 1))
    #expect(wide.centreInBeam(at: midnight))
    #expect(!narrow.centreInBeam(at: midnight))
}
