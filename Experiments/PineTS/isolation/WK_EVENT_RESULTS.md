# iOS isolated parity evidence — 2026-12-14

Verified at source b54604b0b46bdcc54b1c00075d84dde1fe04805f, run 49290379081 job 151655972745, completed success. XCTest emitted LW_WK_ISOLATION_RESULT done=true, pass=true. Real iOS simulator WKWebView Blob Worker, separate offline probe App; not Futures UI or physical iPhone.

Nested UDT candidate: initial 15ms, tails [1,0,3,2]ms, one full and four tails, no output differences. Stock nested 4/4 update mismatches.
BRT (owner-source compatibility fixture, synthetic 3000 initial bars): candidate initial 2000ms, six tails [644,185,152,200,184,178]ms, all ordinary plot points and projected model equal to independent full-run reference at each event. Five TP markers at confirmation, removed on correction, restored on append. Stock reproduced stale table and missing markers; initial 1749ms and update timings not comparable as correct outputs. Candidate first tail spike unexplained; subsequent mean 179.8ms. Timings cover adapter evaluate path; exclude actual chart painting and physical device latency. No claims of subframe speed or general script compatibility.

Current experiment remains outside App resources. Do not ship the patch yet or combine it blindly with #498. Long 50-tick native session and explicit varip trace submitted at 928dc22023f9187268588ca567245fd72635f446, run 49291788871, not yet concluded at inspection. It extends adapter's 32 limit in memory only. Actual preview IPA retry 49281676160 and upstream #498 JSC A/B 49285187019 still pending. No server or production changes.
