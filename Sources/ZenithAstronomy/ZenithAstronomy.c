#include "ZenithAstronomy.h"
#include "ERFA/erfa.h"
#include "ERFA/erfam.h"

double greenwichMeanSidereal(double daysSinceJ2000UTC, double ttMinusUTCSeconds) {
    const double tt = daysSinceJ2000UTC + ttMinusUTCSeconds / ERFA_DAYSEC;
    return eraGmst06(ERFA_DJ00, daysSinceJ2000UTC, ERFA_DJ00, tt);
}

CelestialRay icrsRay(double daysSinceJ2000UTC, double ttMinusUTCSeconds,
                     double rightAscension, double declination) {
    const double tt = daysSinceJ2000UTC + ttMinusUTCSeconds / ERFA_DAYSEC;
    double precession[3][3];
    eraPmat06(ERFA_DJ00, tt, precession);
    const double ofDate[] = {cos(declination)*cos(rightAscension), cos(declination)*sin(rightAscension), sin(declination)};
    double ray[3] = {0, 0, 0};
    for (int axis = 0; axis < 3; axis++) {
        for (int component = 0; component < 3; component++) {
            ray[axis] += precession[component][axis] * ofDate[component];
        }
    }

    return (CelestialRay) {ray[0], ray[1], ray[2]};
}

ZenithDirection zenithDirection(double daysSinceJ2000UTC, double ttMinusUTCSeconds,
                                 double latitudeDeg, double eastLongitudeDeg) {
    const double tt = daysSinceJ2000UTC + ttMinusUTCSeconds / ERFA_DAYSEC;
    const double longitude = eastLongitudeDeg * ERFA_DD2R;
    const double latitude = latitudeDeg * ERFA_DD2R;
    const double meridian = greenwichMeanSidereal(daysSinceJ2000UTC, ttMinusUTCSeconds) + longitude;

    const CelestialRay icrs = icrsRay(daysSinceJ2000UTC, ttMinusUTCSeconds, meridian, latitude);
    const double ray[] = {icrs.x, icrs.y, icrs.z};
    double heliocentric[2][3], barycentric[2][3];
    const int status = eraEpv00(ERFA_DJ00, tt, heliocentric, barycentric);
    // The standard 20 km/s solar motion toward the B1900 apex, expressed in ICRS (Astropy LSRK).
    const double solarMotion[] = {0.28999706839, -17.3172647897, 10.0014119955};
    double projection = 0;
    for (int axis = 0; axis < 3; axis++) {
        const double orbitalKms = barycentric[1][axis] * ERFA_DAU / (1000 * ERFA_DAYSEC);
        projection += (orbitalKms + solarMotion[axis]) * ray[axis];
    }
    // A fixed zenith ray is perpendicular to the site's rotational velocity.
    return (ZenithDirection) {
        eraAnp(atan2(ray[1], ray[0])) * ERFA_DR2D,
        atan2(ray[2], hypot(ray[0], ray[1])) * ERFA_DR2D,
        projection,
        status == 0
    };
}
