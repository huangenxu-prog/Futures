# Single formula runtime
Official Lua 5.4.9 source archive (sha256 pinned in scripts/test-lua-formula.sh).
https://www.lua.org/ftp/ ; Lua MIT license https://www.lua.org/license.html.
No Lua standard library loaded. Source text only, 32 MiB Lua allocator cap, 3 million VM instruction limit, 128 native indicator calls, 48 plot outputs, 20,000 bars. C interface assumes TA_Initialize has been called once by the host. No old dialect parser in this candidate. SwiftPM and LuaFormulaRuntime wire this library into the raw formula editor and custom strategy path. Legacy generated composition and additional-average adapters remain pending migration. CROSS is a causal pointwise strategy helper. TA-Lib standard warm-up applies.

Composition migration groundwork: interleaved OHLCV plus opening/closing open interest, OI_CHANGE and derived prices; optional fifth plot argument `solid`, `dash`, `dot`, or `histogram`. REF rejects negative constant offsets; dynamic invalid offsets yield missing values. DMA resets on missing/invalid samples; EMA2 aliases WMA. No generated composition or additional-average routing change yet.

Generated-formula numerical groundwork: `QH_EMA` preserves Qihui's first-sample seed; `EMA` retains the already introduced raw Lua TA-Lib default seed. SMA (M/N), Wilder (SMA seed), HMA, DEMA, TEMA and population STD are available. Gaps reset smoothers. STD uses centered TA-Lib variance with a cumulative 30 million window-work limit. Routing of existing composition and additional averages remains unchanged until parity checks.
