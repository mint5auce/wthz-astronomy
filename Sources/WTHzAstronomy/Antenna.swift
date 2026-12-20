import Foundation
import ZenithAstronomy
import simd

let ttMinusUTC = 69.184

extension Date {
    var daysSinceJ2000: Double { (timeIntervalSince1970 - 946_728_000) / 86_400 }
    var greenwichSidereal: Double { greenwichMeanSidereal(daysSinceJ2000, ttMinusUTC) }
}

/// All angles are degrees. Azimuth increases clockwise from true north.
public enum Pointing: Equatable, Sendable {
    case zenith
    case fixed(azimuth: Double, elevation: Double)
}

public struct Antenna: Equatable, Sendable {
    public let latitude: Double
    public let eastLongitude: Double
    public let pointing: Pointing
    public let halfPowerWidth: Double?
    public let exclusion: Double?
    public let declinationOfDate: Double
    private let offset: Double

    public var elevation: Double {
        switch pointing {
        case .zenith: 90
        case .fixed(_, let elevation): elevation
        }
    }

    /// Omitting the full half-power width disables beam inclusion and survey lookup.
    /// A nil exclusion angle requests geometry without a solar veto.
    public init?(latitude: Double, eastLongitude: Double, pointing: Pointing,
                 halfPowerWidth: Double? = nil, exclusion: Double? = nil) {
        guard (-90...90).contains(latitude), (-180...180).contains(eastLongitude),
              halfPowerWidth.map({ $0 > 0 && $0 <= 360 }) ?? true,
              exclusion.map({ (0...180).contains($0) }) ?? true else { return nil }
        self.latitude = latitude
        self.eastLongitude = eastLongitude
        self.halfPowerWidth = halfPowerWidth
        self.exclusion = exclusion

        if case let .fixed(azimuth, elevation) = pointing, elevation != 90 {
            guard (0..<360).contains(azimuth), (0..<90).contains(elevation) else { return nil }
            self.pointing = pointing
            // Rotate east, north, up into the equatorial frame at the local meridian.
            let east = cos(elevation.radians) * sin(azimuth.radians)
            let north = cos(elevation.radians) * cos(azimuth.radians)
            let up = sin(elevation.radians)
            let x = up * cos(latitude.radians) - north * sin(latitude.radians)
            let z = up * sin(latitude.radians) + north * cos(latitude.radians)
            offset = atan2(east, x)
            declinationOfDate = atan2(z, hypot(x, east)).degrees
        } else {
            self.pointing = .zenith
            offset = 0
            declinationOfDate = latitude
        }
    }

    // Fixed horizon pointings trace a constant declination circle. Include
    // the hour angle as well as site longitude when sampling an atlas track.
    var rightAscensionOffset: Double { eastLongitude + offset.degrees }

    private func rightAscensionOfDate(_ date: Date) -> Double {
        date.greenwichSidereal + eastLongitude.radians + offset
    }

    private func ray(at date: Date, zenith: Bool = false) -> SIMD3<Double> {
        let ra = zenith ? date.greenwichSidereal + eastLongitude.radians : rightAscensionOfDate(date)
        let dec = zenith ? latitude : declinationOfDate
        let ray = icrsRay(date.daysSinceJ2000, ttMinusUTC, ra, dec.radians)
        return SIMD3(ray.x, ray.y, ray.z)
    }

    public func direction(at date: Date) -> BeamDirection {
        guard pointing != .zenith else {
            return .at(utc: date, latitude: latitude, longitude: eastLongitude)
        }
        let v = ray(at: date)
        let ra = atan2(v.y, v.x).degrees
        return BeamDirection(rightAscension: ra < 0 ? ra + 360 : ra,
                             declination: atan2(v.z, hypot(v.x, v.y)).degrees, projection: nil)
    }

    public func centreInBeam(at date: Date) -> Bool {
        guard let halfPowerWidth else { return false }
        let centre = BeamDirection.galacticX
        return simd_dot(ray(at: date, zenith: true), centre) > 0 &&
            simd_dot(ray(at: date), centre) >= cos(halfPowerWidth.radians / 2)
    }

    func latitudeSine(at date: Date) -> Double {
        simd_dot(ray(at: date), BeamDirection.galacticZ)
    }

    /// USNO approximate solar position, compared in the mean frame of date.
    public func solarSeparation(at date: Date) -> Double {
        let days = date.daysSinceJ2000
        let g = (357.529 + 0.98560028 * days).radians
        let longitude = (280.459 + 0.98564736 * days + 1.915*sin(g) + 0.020*sin(2*g)).radians
        let tilt = (23.439 - 0.00000036 * days).radians
        let sunRA = atan2(cos(tilt)*sin(longitude), cos(longitude))
        let sunDec = asin(sin(tilt)*sin(longitude))
        let d = declinationOfDate.radians
        let dot = sin(d)*sin(sunDec) + cos(d)*cos(sunDec)*cos(rightAscensionOfDate(date) - sunRA)
        return acos(max(-1, min(1, dot))).degrees
    }

    func excluded(minimumSun: Double) -> Bool {
        // Preserve the iPhone app's margin for solar position and sampling errors.
        exclusion.map { minimumSun < $0 + 0.1 } ?? false
    }
}

extension Antenna {
    /// Local horizon basis in ICRS. True north remains defined by the local
    /// meridian even when the zenith is close to a celestial pole.
    public func horizon(at date: Date) -> (east: SIMD3<Double>, north: SIMD3<Double>, up: SIMD3<Double>) {
        let up = ray(at: date, zenith: true)
        let e = icrsRay(date.daysSinceJ2000, ttMinusUTC, date.greenwichSidereal + eastLongitude.radians + .pi / 2, 0)
        let east = SIMD3(e.x, e.y, e.z)
        return (east, simd_cross(up, east), up)
    }
}
