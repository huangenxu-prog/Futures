# Optional Vela interaction experiment
The official Vela InputController, ViewportState dependency and Animator are bundled
unmodified from commit 3f2e31d42d96a87a064eacecf33cca4c881669ad. Apache-2.0 LICENSE and NOTICE
are retained in the experiment build. Lightweight Charts remains the only chart renderer
and coordinate authority. The adapter uses public JS APIs; no upstream library patches.
The opt-in query parameter interaction=vela disables Lightweight's built-in scroll and
scale handling and adds a separate event surface. Default experiment and iOS app unchanged.
First pass: horizontal drag, anchored pinch, fling, wheel, price-pane crosshair, axis
and pane callbacks. Zoom and inertia now use the verified upstream 70ms/110ms constants; price scale and pane
bounds are still provisional, not claimed identical to Vela. Public coordinate geometry is measured
and midpoint anchor/pointer tracking/long-press are gated explicitly. Drawings, axis menus, subpane
crosshair, actual iOS multitouch and full interaction parity are explicitly not implemented
or accepted. Browser synthetic pinch is not hardware evidence.

The next gate exercises the subpane crosshair with its own series scale, price-axis drag/reset, divider drag, and pane maximize/restore. Pane changes preserve total stretch weight through public APIs. These remain browser-only experiments until verified on iOS.
