#include "qihui_talib_bridge.h"
#include "ta_func.h"
#include "ta_utility.h"
#include <stdlib.h>
#include <math.h>

TA_RetCode QH_EMA_ALPHA(const double *input, int size, double alpha,
                        int *begin, int *count, double *output) {
    if (!input || !output || !begin || !count || size < 2 ||
        !isfinite(alpha) || alpha <= 0 || alpha > 1) return TA_BAD_PARAM;
    // The caller supplies two equal seed values. The official internal EMA
    // supports an explicit coefficient, including Chinese M/N smoothing.
    return TA_INT_EMA(0, size-1, input, 2, alpha, begin, count, output);
}

TA_RetCode QH_CENTERED_VAR(const double *input, int size, int period,
                           int *begin, int *count, double *output) {
    if (!input || !output || !begin || !count || period < 1 || size < period)
        return TA_BAD_PARAM;
    double *window = malloc((size_t)period * sizeof(double));
    if (!window) return TA_ALLOC_ERR;
    *begin = period-1;
    *count = 0;
    // Center each independent window before using the official VAR kernel.
    // This avoids catastrophic cancellation at large absolute price levels.
    // Scratch storage is allocated once, not once per candle.
    for (int i = period-1; i < size; ++i) {
        int first = i-period+1, localBegin = 0, localCount = 0;
        double anchor = input[first], value = 0;
        for (int j = 0; j < period; ++j) window[j] = input[first+j]-anchor;
        TA_RetCode code = TA_VAR(0, period-1, window, period, 1.0,
                                  &localBegin, &localCount, &value);
        if (code != TA_SUCCESS || localCount != 1) {
            free(window);
            return code == TA_SUCCESS ? TA_INTERNAL_ERROR : code;
        }
        output[(*count)++] = isfinite(value) && value < 0 ? 0 : value;
    }
    free(window);
    return TA_SUCCESS;
}
