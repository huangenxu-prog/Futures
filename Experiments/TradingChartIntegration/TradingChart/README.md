# Vendored TradingChart 0.1.4 (0.1.3 local integration + exact upstream 0.1.4 runtime delta)

Upstream: https://github.com/pavellunev/trading_chart (tag 0.1.3; commit 141ad493c6fb2c5951d4d14b2ff736ad9da531c7).

Upstream 0.1.4 release commit: 01f93fdf9665581d29c7594a2817f8fce93f1e7d. Its only runtime change (plot-width scroll nudge) is applied verbatim to the existing model. The prior vendor tree also includes host diagnostic, deferred-indicator update, vertical swipe and other historical integration changes; those remain unmodified in this pilot and are not represented as pristine upstream.

MIT license: see LICENSE and App/Resources/ThirdPartyNotices.txt.

Local modifications: chart theme supports hollow rising bodies, solid falling bodies and a custom doji colour. MainChartPane draws these bodies using the chart's current visible range and autoscaled Y-domain. The rest of the original indicator, paging, zoom, crosshair and drawing machinery is retained.

Tests were omitted from the local Swift package manifest to avoid bundling the upstream test suite in the iOS application; upstream runtime Sources and string catalog are retained.
