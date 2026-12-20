import Foundation

/// Beam-centre geometry over the requested closed UTC interval, independent of any survey.
public struct ObservationGeometry: Equatable, Sendable {
    public let crossings: [Date]
    public let minimumSun: Double
    public let excluded: Bool
}

extension Antenna {
    public func geometry(in interval: DateInterval) -> ObservationGeometry {
        let minimum = minimumSolarSeparation(in: interval)
        return ObservationGeometry(crossings: crossings(in: interval), minimumSun: minimum,
                                   excluded: excluded(minimumSun: minimum))
    }

    /// Include both endpoints even if the interval is shorter than a sampling step.
    public func minimumSolarSeparation(in interval: DateInterval) -> Double {
        var minimum = solarSeparation(at: interval.end)
        for elapsed in stride(from: 0.0, to: interval.duration, by: 10) {
            minimum = min(minimum, solarSeparation(at: interval.start.addingTimeInterval(elapsed)))
        }
        return minimum
    }

    /// UTC-anchored brackets give the same roots for overlapping queries.
    /// Refine local extrema too, so that close pairs near a grazing pass are not lost.
    public func crossings(in interval: DateInterval) -> [Date] {
        func latitude(_ t: Double) -> Double {
            latitudeSine(at: Date(timeIntervalSince1970: t))
        }
        let step = 300.0
        let start = floor(interval.start.timeIntervalSince1970 / step) * step
        let end = ceil(interval.end.timeIntervalSince1970 / step) * step
        var roots = [Date]()
        func search(_ a: Double, _ b: Double, _ left: Double, _ right: Double) {
            guard (left >= 0) != (right >= 0) else { return }
            var low = a, high = b
            for _ in 0..<24 {
                let middle = (low + high) / 2
                if (latitude(middle) >= 0) == (left >= 0) { low = middle } else { high = middle }
            }
            let date = Date(timeIntervalSince1970: (low + high) / 2)
            if interval.contains(date) { roots.append(date) }
        }

        // The latitude sine is a slowly precessing diurnal sinusoid. Insert its
        // turning point between neighbouring samples before looking for zeros.
        var previous = latitude(start - 2 * step)
        var current = latitude(start - step)
        var lastTime = start - 2 * step, lastValue = previous
        for t in stride(from: start - step, through: end + step, by: step) {
            let next = latitude(t + step)
            let peak = current > previous && current >= next
            let trough = current < previous && current <= next
            var time = t, value = current
            if peak || trough {
                var low = t - step, high = t + step
                for _ in 0..<32 {
                    let a = low + (high - low) / 3, b = high - (high - low) / 3
                    if (latitude(a) < latitude(b)) == peak { low = a } else { high = b }
                }
                time = (low + high) / 2
                value = latitude(time)
            }
            search(lastTime, time, lastValue, value)
            lastTime = time
            lastValue = value
            previous = current
            current = next
        }
        return roots
    }
}
