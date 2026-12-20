import Foundation
import Testing
import WTHzAstronomy
import simd

@Test func horizonMatchesVacuumAltAz() throws {
    // Astropy ICRS vectors from local az,alt = (90,0), (0,0) and (0,90).
    let date = Date(timeIntervalSince1970: 1782012863)
    for (lat, lon, east, north, up) in [
        (51.48, 0.0, SIMD3(0.60717232, 0.79456858, -0.00159585),
         SIMD3(-0.62007270, 0.47508743, 0.62434107), SIMD3(0.49676637, -0.37817279, 0.78115844)),
        (38.4331, -79.8398, SIMD3(0.88915583, -0.45759883, -0.00228576),
         SIMD3(0.28635403, 0.55275541, 0.78260004), SIMD3(-0.35689959, -0.69647897, 0.62252688))
    ] {
        let station = try #require(Antenna(latitude: lat, eastLongitude: lon, pointing: .zenith))
        let frame = station.horizon(at: date)
        #expect(simd_length(frame.east - east) < 0.00035)
        #expect(simd_length(frame.north - north) < 0.00035)
        #expect(simd_length(frame.up - up) < 0.00035)
        #expect(simd_length(simd_cross(frame.east, frame.north) - frame.up) < 1e-12)
    }
}

@Test func horizonAtPolesAndIncompleteAtlas() throws {
    let antenna = try #require(Antenna(latitude: 90, eastLongitude: -180, pointing: .zenith))
    let axes = antenna.horizon(at: Date(timeIntervalSince1970: 1782012863))
    #expect(abs(simd_length(axes.north) - 1) < 1e-12)
    #expect(abs(simd_dot(axes.east, axes.up)) < 1e-12)
    #expect(HydrogenAtlas(Data()) == nil)
    #expect(HydrogenAtlas(Data(repeating: 0, count: 23_003_136)) == nil)
}
