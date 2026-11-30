# Single formula runtime
Official Lua 5.4.9 source archive (sha256 pinned in scripts/test-lua-formula.sh).
https://www.lua.org/ftp/ ; Lua MIT license https://www.lua.org/license.html.
No Lua standard library loaded. Source text only, 32 MiB Lua allocator cap, 3 million VM instruction limit, 128 native indicator calls, 48 plot outputs, 20,000 bars. C interface assumes TA_Initialize has been called once by the host. No old dialect parser in this candidate. This standalone candidate is not yet wired to the iOS editor or chart. TA-Lib standard warm-up applies.
