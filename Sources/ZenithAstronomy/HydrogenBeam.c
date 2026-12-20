#include "include/HydrogenBeam.h"
#include <Accelerate/Accelerate.h>
#include <math.h>

// Same equal-area sum as the iOS planner's prepare.kernel. Keeping the inner loop here
// avoids allocating a 720 x 49152 dense matrix or copying rows of the cube.
void hydrogenBeam(const double *xyz, const float *spectra, double ra,
                  double declination, double width, float *result) {
    const double x = cos(ra) * cos(declination), y = sin(ra) * cos(declination);
    const double z = sin(declination), limit = cos(1.5 * width);
    const double scale = -4 * log(2) / (width * width);
    double total = 0;
    vDSP_vclr(result, 1, 111);
    for (int i = 0; i < 49152; i++) {
        const double dot = x*xyz[i*3] + y*xyz[i*3+1] + z*xyz[i*3+2];
        if (dot < limit) continue;
        const double theta = acos(fmin(1, dot));
        const double w = exp(scale * theta * theta);
        total += w;
        const float weight = (float)w;
        vDSP_vsma(spectra + i*111, 1, &weight, result, 1, result, 1, 111);
    }
    const float norm = (float)(1 / total);
    vDSP_vsmul(result, 1, &norm, result, 1, 111);
}
