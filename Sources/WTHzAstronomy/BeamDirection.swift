import Foundation
import ZenithAstronomy
import simd

public struct BeamDirection: Equatable, Sendable {
    public let rightAscension: Double
    public let declination: Double
    public let longitude: Double
    public let latitude: Double
    public let lsrkProjectionKms: Double?

    /// Fixed zenith only, in degrees east and north.
    public static func at(utc: Date, latitude: Double, longitude: Double) -> Self {
        let direction = zenithDirection(utc.daysSinceJ2000, ttMinusUTC, latitude, longitude)
        return Self(rightAscension: direction.rightAscensionDeg, declination: direction.declinationDeg,
                    projection: direction.lsrkAvailable != 0 ? direction.lsrkProjectionKms : nil)
    }

    init(rightAscension: Double, declination: Double, projection: Double?) {
        self.rightAscension = rightAscension
        self.declination = declination
        lsrkProjectionKms = projection
        let equatorial = Self.vector(ra: rightAscension, dec: declination)
        let galactic = SIMD3(simd_dot(equatorial, Self.galacticX), simd_dot(equatorial, Self.galacticY),
                             simd_dot(equatorial, Self.galacticZ))
        longitude = (atan2(galactic.y, galactic.x).degrees + 360).truncatingRemainder(dividingBy: 360)
        latitude = asin(max(-1, min(1, galactic.z))).degrees
    }

    static let galacticX = SIMD3(-0.0548755604, -0.8734370902, -0.4838350155)
    private static let galacticY = SIMD3(0.4941094279, -0.4448296300, 0.7469822445)
    static let galacticZ = SIMD3(-0.8676661490, -0.1980763734, 0.4559837762)

    public static func equatorialVector(galacticLongitude: Double, latitude: Double) -> SIMD3<Double> {
        let direction = vector(ra: galacticLongitude, dec: latitude)
        return direction.x * galacticX + direction.y * galacticY + direction.z * galacticZ
    }

    /// Beam-centred tangent frame. For zenith this gives local east, north and up.
    public func localSky(_ equatorial: SIMD3<Double>) -> SIMD3<Double> {
        let ra = rightAscension.radians, dec = declination.radians
        let east = SIMD3(-sin(ra), cos(ra), 0)
        let north = SIMD3(-sin(dec) * cos(ra), -sin(dec) * sin(ra), cos(dec))
        let up = Self.vector(ra: rightAscension, dec: declination)
        return SIMD3(simd_dot(equatorial, east), simd_dot(equatorial, north), simd_dot(equatorial, up))
    }

    private static func vector(ra: Double, dec: Double) -> SIMD3<Double> {
        SIMD3(cos(dec.radians) * cos(ra.radians), cos(dec.radians) * sin(ra.radians), sin(dec.radians))
    }
}

public struct VelocityMeasurement: Equatable, Sendable {
    public static let restMHz = 1420.405752
    public static let lightKms = 299_792.458

    public let frequencyMHz: Double
    public let telescopeKms: Double
    public let lsrkKms: Double?

    public init(frequencyMHz: Double, projectionKms: Double?) {
        self.frequencyMHz = frequencyMHz
        let ratio = frequencyMHz / Self.restMHz
        telescopeKms = Self.lightKms * (Self.restMHz - frequencyMHz) / Self.restMHz
        lsrkKms = projectionKms.map { projection in
            let beta = projection / Self.lightKms
            let shift = sqrt((1 - beta) / (1 + beta))
            return Self.lightKms * (1 - ratio * shift)
        }
    }
}

extension Double {
    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
}
