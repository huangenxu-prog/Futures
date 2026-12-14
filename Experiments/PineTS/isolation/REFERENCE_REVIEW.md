# Independent WorkBuddy patch review — 2026-12-14

Base 9642256f48c248147f094727c023a2dedc3f7f26. Research only. Do not import any reference patch into the app or change native tail eligibility.

Reviewed user-supplied incremental-mutable-state.patch (SHA256 340322cdaf0a2c6ce5d20449bab777f1f31813980f9da867ce71a587849f5804), two targeted tests, report, indicator input test and full-suite log.

The reference patch restores scalar-array contents, but its array/map snapshots are shallow; matrix rows are shallow copies; UDT mutable fields save child state without original child identity. It has no graph-wide visited set and varip exemptions are per variable rather than per reachable object. Its private _array/_matrix field assumptions also need reconsideration against upstream #498 (symbol-backed storage). A blind combination is unsafe.

Local Node 22 object-level probe of the actual extracted methods: simple scalar array push rollback PASS; nested array mutation FAIL (99 instead of 1); reassigned UDT child identity FAIL; shared object exemption absent; cyclic UDT-shaped mock RangeError. These are structural counterexamples, not proof every mocked graph is legal Pine or reproduced by native PineTS. Reproduce with: node Experiments/PineTS/isolation/reference-patch-probe.cjs /path/to/incremental-mutable-state.patch

The supplied full-suite log confirms 3637 passed / 24 failed / 5 skipped / 16 todo. No paired original-suite run; not a zero-failure gate. It does not include the 121.9ms/1.87ms performance measurements. The supplied 3000-bar perf test compares four final plot values after 100 updates, with historical timestamps and a synthetic script, not BRT nor all plot points on each update. Keep the reported timing as an external observation only. Its 7-case test has no UDT/local nested mutation case. The separate input test does not prove state rollback.

Prefer existing Work isolation lab as base (graph-aware visitation), not wholesale replacement. Next native cases: array-of-UDT and nested container mutation, conditional UDT child reassignment and alias identity, actual varip tick/new-bar oracle, BRT TP event coverage; compare independent exact reference under same market clock. Neither reference nor current Work candidate is approved for production. Keep pinned 0.14.0 and full 3000 bars; #498 A/B separate. No production changes. Latest actual detail CI 49281194976 success, device preview 49281676160 and upstream A/B 49285187019 queued at inspection.
