# PineTS takeover — isolated upstream #498 cold-path investigation

Base: ca55f65ac2d3d63902aa8823494dccf2bb2ed7ab; Work checkpoint 6bf2459649e665975edaf304783bfd477612b77f.
Only rebuild/lightweight-preview. No app resource or production script changes.

Existing pending device preview run 49281676160 (source 7113073e via request 90218ac5); actual detail run 49281194976; prior WKWebView run 49281194992 succeeded, BRT synthetic 3000 cold stress 4274ms according to Work handoff. Do not replace or cancel that preview.

Official v0.14.0 remains shipped. Upstream PR #498 merged at bfa34d7a3dc08626696aec350ca3c8ecf15786c1. Experiment builds only in CI scratch, verifies pinned original, alternates three strict 5s trials per arm on same macOS JSC host, one separately labeled 60s diagnostic for output parity. Compares ordinary plots plus current normalized projected model; not a raw all-object-history proof. Fixture is synthetic repository Uptrick BRT, not owner's custom formula. No runtime timeout or safety-budget changes in app. A/B CI not yet run. Need actual WKWebView comparison before any adoption. Existing mutable-state isolation lab is separate; no new tail eligibility. Next: inspect report, compare strict cold results and digests; extend isolation fixture to exercise real TP transitions, varip tick oracle and repeated confirmed/revised bars. No claim either problem solved.
