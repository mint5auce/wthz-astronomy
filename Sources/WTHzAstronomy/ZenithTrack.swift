import CryptoKit
import Foundation

/// One private Discovery Dish track. The first 32 bytes are SHA-256 of the
/// entire remainder, including the rounded position and the scientific model.
public struct ZenithTrack: Sendable {
    public let antenna: Antenna
    public let survey: Survey
    static let format = """
    WTHZ-ZENITH-1
    elevation=90;beam=circular-gaussian;fwhmDeg=20;radiusDeg=30;epoch=J2026.5
    utc=[2025-01-01,2029-01-01);meanRA=0:0.5:359.5;K=int16le/100
    LSR-radio-km/s=(frame+1-471.921630003202)*1.28821496912415;frames=371:2:571+462:2:480;ascending
    HI4PI Collaboration (2016);CDS HiPS C_HI4PI_HI Norder0;© CNRS/Unistra;ODbL-1.0
    latitude,eastLongitude(0.01deg)=
    """
    private static let payloadSize = 720 * Survey.channels * 2
    public static let maximumSize = 32 + format.utf8.count + 16 + payloadSize

    public init?(_ data: Data) {
        let body = data.dropFirst(32)
        let header = body.dropLast(Self.payloadSize)
        guard data.count <= Self.maximumSize, header.starts(with: Self.format.utf8),
              header.last == 10, SHA256.hash(data: body).elementsEqual(data.prefix(32)) else { return nil }
        let fields = String(decoding: header.dropFirst(Self.format.utf8.count).dropLast(), as: UTF8.self)
            .split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count == 2, let lat = Int16(fields[0]), let lon = Int16(fields[1]),
              let antenna = Antenna(latitude: Double(lat) / 100, eastLongitude: Double(lon) / 100,
                                    pointing: .zenith, halfPowerWidth: 20, exclusion: 15) else { return nil }
        self.antenna = antenna
        self.survey = Survey(verified: data.suffix(Self.payloadSize), antenna: antenna)
    }

    public static func read(from url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: maximumSize + 1), ZenithTrack(data) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }
}
