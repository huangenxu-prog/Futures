# Long-session lab — 2026-12-14

Base b54604b0b46bdcc54b1c00075d84dde1fe04805f. Existing iOS worker test 49290379081 and device preview 49281676160 running, upstream #498 49285187019 queued at last read. Do not interfere with them.

Add isolated Linux verification of 50 same-bar updates, explicit close, append, next tick, for 3000-bar BRT and separate 64-bar varip counter + array. For BRT, SHA256 of exact canonical full ordinary plots and projected model on every event compared with independent stock full replay. Preserve NaN/undefined/-0; require actual TP at close, one cold, all later updates native. No "final value only" assertion. For varip, explicit event count is oracle; a final OHLC replay cannot reproduce intrabar events. Check previous confirmed bar too, including duplicate execution on append after an explicit closing tick. Candidate may fail this oracle; do not enable varip if it does.

Test-only memory copy of adapter raises 32-update cap to 128, so long-session native tail is genuinely exercised. Production cap and all app resources remain byte-for-byte unchanged; no change to 5s budget or formulas. Test not run at commit. Not a substitute for iOS gate or real phone acceptance. 
