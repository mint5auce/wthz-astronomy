#ifndef ZENITH_ASTRONOMY_H
#define ZENITH_ASTRONOMY_H
#include "HydrogenBeam.h"

typedef struct {
    double rightAscensionDeg;
    double declinationDeg;
    double lsrkProjectionKms;
    int lsrkAvailable;
} ZenithDirection;

typedef struct {
    double x, y, z;
} CelestialRay;

/** Greenwich mean sidereal angle, in radians. */
double greenwichMeanSidereal(double daysSinceJ2000UTC, double ttMinusUTCSeconds);

/** Rotate a mean-of-date direction in radians into ICRS without computing velocities. */
CelestialRay icrsRay(double daysSinceJ2000UTC, double ttMinusUTCSeconds,
                     double rightAscension, double declination);

/** Geodetic fixed zenith. UTC approximates UT1, and TT approximates TDB. */
ZenithDirection zenithDirection(double daysSinceJ2000UTC, double ttMinusUTCSeconds,
                                 double latitudeDeg, double eastLongitudeDeg);

#endif
