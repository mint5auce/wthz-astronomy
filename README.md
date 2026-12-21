# WTHz Astronomy

LVMINA CAELI OMNIA OBLIQVA

WTHz Astronomy helps you choose when to record the 21 cm hydrogen line with a fixed radio telescope.
Enter your location and antenna direction to predict when the Galactic plane will drift through the centre of the beam.
The library checks each recording window for possible solar interference and, with survey data, ranks windows by expected signal strength.

The Swift 6 package runs offline on macOS 14+ and iOS 18+.
You can plan a drift scan without Spectra, a receiver or a survey file.

## ERFA source and licence

WTHz Astronomy includes an [unmodified subset](Sources/ZenithAstronomy/ERFA) of [ERFA 2.0.1](https://github.com/liberfa/erfa/tree/v2.0.1) (Essential Routines for Fundamental Astronomy).
ERFA derives from the International Astronomical Union’s SOFA library.
It calculates sidereal time, precession and Earth’s velocity.

WTHz Astronomy uses these routines to track the beam in Galactic coordinates and find crossing times.
For a dish pointing straight up, it also corrects radio velocities to the kinematic local standard of rest (LSRK).

Keep the ERFA notices when redistributing the source.
Include the [ERFA licence](Sources/ZenithAstronomy/ERFA/LICENSE) with binary distributions.
Swift Package Manager does not bundle it automatically.

## Find a recording window

This example checks 24 hours of possible start times for a dish pointing straight up in Riyadh.
Each 30-minute window centres on a Galactic plane crossing.

```swift
import Foundation
import WTHzAstronomy

let start = try Date("2026-06-20T00:00:00Z", strategy: .iso8601)
if let dish = Antenna(latitude: 24.73461, eastLongitude: 46.69823,
                      pointing: .zenith, exclusion: 15) {
    let plan = Prediction(now: start, station: dish)
    for pass in plan.passes {
        print(pass.start.ISO8601Format(), pass.excluded ? "Skip" : "Record")
    }
}
```

The library flags the 08:42:19 UTC start because the Sun passes about 1.3° from the beam centre.
The 22:28:35 UTC start clears the 15° limit.
Use `plan.next` for the first eligible window or pass `horizon: .week` to search seven days.

For a tilted dish, `.fixed(azimuth: 180, elevation: 60)` points due south at 60° above the horizon.
Use `dish.geometry(in:)` to check a specific interval.
The library samples the [approximate solar position](https://aa.usno.navy.mil/faq/sun_approx) every ten seconds and at the end, with a 0.1° margin on the exclusion angle.

## Rank recordings by signal

Supply a matching [HI4PI survey track](https://github.com/mint5auce/wthz-spectra-ios/blob/main/Verification/HI4PI.md) or use `HydrogenAtlas` to generate one from the [Spectra all-sky data](https://github.com/mint5auce/wthz-spectra/blob/main/docs/observation-planner.md#data-and-geometry).
Survey predictions cover 2025 through 2028 UTC.

- `Forecast` ranks 30-minute recordings by mean peak brightness and falls back to crossing times when survey coverage is missing.
- `ScanSearch` returns up to three choices for recordings from one minute to 24 hours.
  For recordings under an hour, it ranks by mean peak brightness.
  For an hour or more, it maximises the brightness contrast between two separate 30-minute intervals, one with a crossing and one without.

## Build and test

From the repository root on a Mac with Xcode, run `swift build` and `swift test`.
The [geometry tests](Tests/WTHzAstronomyTests/GeometryTests.swift) compare crossing times, Sun angles and radio velocities with Astropy reference values.

For local development, add `.package(path: "../wthz-astronomy")` to your app’s package dependencies and `.product(name: "WTHzAstronomy", package: "wthz-astronomy")` to the target.
[PlannerWeather](PlannerWeather/Package.swift) and [Ask Spectra](AskSpectra/README.md) are separate packages.
