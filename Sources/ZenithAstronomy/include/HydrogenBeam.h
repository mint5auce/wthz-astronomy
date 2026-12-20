#ifndef HYDROGEN_BEAM_H
#define HYDROGEN_BEAM_H

// One row of the fixed-size NSIDE 64 survey. Angles in radians.
void hydrogenBeam(const double *xyz, const float *spectra, double ra,
                  double declination, double width, float *result);
#endif
