# TradingChart + CandleKit

TradingChart restored from 6a2f22f (exact Vendor subtree), using original session-axis/drawing/rendering UI and current data/Lua interfaces. CandleKit retained; NativeKLineView package removed. Shared settings workspace branches by engine; CandleKit toolbar visibility separate from drawing state, native per-indicator parameters/colors, WR abbreviation, hidden bottom time labels. Both toolbars gray-gold overlays/gray-blue panes. Quote strip four equal-width inline columns. Replay uses TradingChart. Both chart hosts use KLineWindow and current history budget; no server/pager changes. Device validation pending.

## Owner refinement
Both indicator toolbars use the original active accent / inactive muted palette regardless of placement. CandleKit native MACD histogram uses 2*(DIFF-DEA), matching TradingChart. Its pane legend shows DIFF, DEA and histogram for the selected/latest bar. No geometry or server changes.
