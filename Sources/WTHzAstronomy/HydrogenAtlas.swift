import CryptoKit
import Foundation
import ZenithAstronomy

/// Site-independent CDS HI4PI HiPS subset. The host owns file access and attribution.
/// Rows are J2026.5 unit vectors followed by a pixel-major array of LSR spectra.
public struct HydrogenAtlas: Sendable {
    public static let digest = "8d8be506d309bab30fa978125a08c900af023c17b62ef2bff9b769fc0cd6f3e9"
    public static let widths = 5.0...60.0
    private let pixels: [Double]
    private let spectra: [Float]

    public init?(_ data: Data) {
        let count = 12 * 64 * 64
        let offset = count * 3 * 8
        guard data.count == offset + count * Survey.channels * 4,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == Self.digest
        else { return nil }
        // Data slices need not be aligned. Copy into native buffers on Apple little-endian platforms.
        var positions = [Double](repeating: 0, count: count * 3)
        var values = [Float](repeating: 0, count: count * Survey.channels)
        _ = positions.withUnsafeMutableBytes { data.copyBytes(to: $0, from: data.startIndex..<data.startIndex+offset) }
        _ = values.withUnsafeMutableBytes { data.copyBytes(to: $0, from: data.startIndex+offset..<data.endIndex) }
        pixels = positions
        spectra = values
    }

    /// Integrate a circular Gaussian truncated at 1.5 FWHM. Retain the private
    /// track's 0.5 degree sampling and 0.01 K quantisation. Nothing is persisted.
    public func survey(for station: Antenna) throws -> Survey? {
        guard let data = try trackData(for: station) else { return nil }
        return Survey(atlasTrack: data, for: station)
    }

    /// Compact, site-bound cache for clients sharing a track with an extension.
    public func trackData(for station: Antenna) throws -> Data? {
        guard let width = station.halfPowerWidth,
              Self.widths.contains(width) else { return nil }
        var track = [Int16]()
        track.reserveCapacity(720 * Survey.channels)
        var row = [Float](repeating: 0, count: Survey.channels)
        for index in 0..<720 {
            try Task.checkCancellation()
            hydrogenBeam(pixels, spectra, (Double(index) / 2).radians, station.declinationOfDate.radians,
                         width.radians, &row)
            for value in row {
                track.append(Int16((Double(value) * 100).rounded(.toNearestOrEven)).littleEndian)
            }
        }
        let payload = track.withUnsafeBytes { Data($0) }
        return Self.checksum(payload, station) + payload
    }

    fileprivate static func checksum(_ payload: Data, _ station: Antenna) -> Data {
        var hash = SHA256()
        hash.update(data: Data(digest.utf8))
        for value in [station.declinationOfDate, station.rightAscensionOffset, station.halfPowerWidth ?? 0] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { hash.update(bufferPointer: $0) }
        }
        hash.update(data: payload)
        return Data(hash.finalize())
    }
}

extension Survey {
    public init?(atlasTrack data: Data, for station: Antenna) {
        guard data.count == 32 + 720 * Self.channels * 2 else { return nil }
        let payload = data.dropFirst(32)
        guard HydrogenAtlas.checksum(payload, station).elementsEqual(data.prefix(32)) else { return nil }
        self.init(verified: payload, antenna: station)
    }
}
