#ifndef QIHUI_TALIB_BRIDGE_H
#define QIHUI_TALIB_BRIDGE_H
#include "ta_common.h"
/* Application adapters. All numerical kernels are official TA-Lib. */
TA_RetCode QH_EMA_ALPHA(const double *input, int size, double alpha,
                        int *begin, int *count, double *output);
#endif
