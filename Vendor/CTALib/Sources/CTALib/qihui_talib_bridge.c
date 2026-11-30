#include "qihui_talib_bridge.h"
#include "ta_func.h"
#include "ta_utility.h"
#include <math.h>

TA_RetCode QH_EMA_ALPHA(const double *input, int size, double alpha,
                        int *begin, int *count, double *output) {
    if (!input || !output || !begin || !count || size < 2 ||
        !isfinite(alpha) || alpha <= 0 || alpha > 1) return TA_BAD_PARAM;
    // The caller supplies two equal seed values. The official internal EMA
    // supports an explicit coefficient, including Chinese M/N smoothing.
    return TA_INT_EMA(0, size-1, input, 2, alpha, begin, count, output);
}

