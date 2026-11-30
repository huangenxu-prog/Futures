#ifndef QH_LUA_FORMULA_H
#define QH_LUA_FORMULA_H
#include <stddef.h>
#define QH_LUA_MAX_BARS 20000
#define QH_LUA_MAX_PLOTS 48
#define QH_LUA_BAR_FIELDS 7
/* style: 0 solid, 1 dash, 2 dot, 3 histogram. */
typedef struct { char name[128]; char color[16]; double width; int style; } QHLuaPlot;
/* Input is interleaved open, high, low, close, volume, opening OI, closing OI.
   Missing volume or OI is NaN. Output rows are contiguous, one row per plot.
   Caller owns all buffers. Returns plot count or -1; error is UTF-8. */
int qh_lua_formula(const char *source, size_t source_size, const double *bars,
                   int count, QHLuaPlot *plots, double *values, int capacity,
                   char *error, size_t error_size);
#endif
