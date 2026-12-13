import SwiftUI

/// Pure drawing inside CandleKit's supplied coordinate system.
/// Does not own a viewport, receive touches, calculate formulas or mutate bars.
/// Unmapped visual types remain explicit diagnostics in the projection.
struct NativePineCanvasRenderer {
    let projection: NativePineVisualProjection
    let palette: [Color]
    let displayScale: CGFloat
    let bodyWidthRatio: CGFloat
    let hollowUp: Bool

    private func color(_ value: String?) -> Color? {
        guard let value, let c = FormulaLineColor(hex: value) else { return nil }
        return Color(red: c.red, green: c.green, blue: c.blue, opacity: c.opacity)
    }

    func draw(_ original: GraphicsContext, range: Range<Int>, bounds: CGRect,
              spacing: CGFloat, x: (Int) -> CGFloat, y: (Double) -> CGFloat) {
        var context = original
        context.clip(to: Path(bounds))
        for series in projection.gradients {
            for strip in series.strips where range.contains(strip.first.index) || range.contains(strip.last.index) {
                let a = strip.first, b = strip.last
                guard let top = color(b.topColor), let bottom = color(b.bottomColor) else { continue }
                let x1 = x(a.index), x2 = x(b.index)
                let t1 = y(a.top), t2 = y(b.top), b1 = y(a.bottom), b2 = y(b.bottom)
                guard [x1,x2,t1,t2,b1,b2].allSatisfy(\.isFinite), x2 > x1 else { continue }
                var path = Path()
                path.move(to: CGPoint(x:x1,y:t1))
                path.addLine(to: CGPoint(x:x2,y:t2))
                path.addLine(to: CGPoint(x:x2,y:b2))
                path.addLine(to: CGPoint(x:x1,y:b1))
                path.closeSubpath()
                if abs(t2-b2) < 0.1 { context.fill(path, with: .color(top)) }
                else {
                    context.fill(path, with: .linearGradient(Gradient(colors:[top,bottom]),
                        startPoint: CGPoint(x:x2,y:t2), endPoint: CGPoint(x:x2,y:b2)))
                }
            }
        }
        drawPaintedCandles(in: context, range: range, spacing: spacing, x: x, y: y)
        for level in projection.levels {
            let py = y(level.value)
            guard py.isFinite else { continue }
            var path = Path()
            path.move(to: CGPoint(x: bounds.minX, y: py))
            path.addLine(to: CGPoint(x: bounds.maxX, y: py))
            context.stroke(path, with: .color(color(level.color) ?? .secondary), lineWidth: 1)
        }
        for (index, series) in projection.histograms.enumerated() {
            for p in series.points where range.contains(p.index) {
                let paint = color(p.color) ?? palette[index % palette.count]
                let px = x(p.index), py = y(p.value), base = y(series.baseline)
                guard [px,py,base].allSatisfy(\.isFinite) else { continue }
                let width = max(1, min(spacing * 0.8, CGFloat(series.width)))
                context.fill(Path(CGRect(x:px-width/2,y:min(py,base),width:width,height:abs(py-base))),with:.color(paint))
            }
        }
        for (index, series) in projection.circles.enumerated() {
            for p in series.points where range.contains(p.index) {
                let px = x(p.index), py = y(p.value)
                guard px.isFinite, py.isFinite else { continue }
                let d = CGFloat(max(1, series.width))
                let path = Path(ellipseIn: CGRect(x: px - d / 2, y: py - d / 2, width: d, height: d))
                context.fill(path, with: .color(color(p.color) ?? palette[index % palette.count]))
            }
        }
        for (index, series) in projection.lines.enumerated() {
            for segment in series.segments where segment.first.index < range.upperBound && segment.last.index >= range.lowerBound {
                let paint = color(segment.last.color) ?? palette[index % palette.count]
                let a = CGPoint(x:x(segment.first.index), y:y(segment.first.value))
                let b = CGPoint(x:x(segment.last.index), y:y(segment.last.value))
                guard [a.x,a.y,b.x,b.y].allSatisfy(\.isFinite) else { continue }
                var path = Path()
                path.move(to: a)
                if series.stepped { path.addLine(to: CGPoint(x: b.x, y: a.y)) }
                path.addLine(to: b)
                context.stroke(path, with: .color(paint), style: StrokeStyle(
                    lineWidth: CGFloat(max(0.5, series.width)), lineCap: .round, dash: series.dash.map { CGFloat($0) }))
            }
        }
        for marker in projection.markers where range.contains(marker.index) {
            guard let paint = color(marker.color) else { continue }
            let px = x(marker.index), py = y(marker.value)
            guard px.isFinite, py.isFinite else { continue }
            let d: CGFloat = 3
            var path = Path()
            if marker.shape == "shape_xcross" || marker.shape == "xcross" {
                path.move(to:CGPoint(x:px-d,y:py-d));path.addLine(to:CGPoint(x:px+d,y:py+d))
                path.move(to:CGPoint(x:px+d,y:py-d));path.addLine(to:CGPoint(x:px-d,y:py+d))
            } else {
                path.move(to:CGPoint(x:px-d,y:py));path.addLine(to:CGPoint(x:px+d,y:py))
                path.move(to:CGPoint(x:px,y:py-d));path.addLine(to:CGPoint(x:px,y:py+d))
            }
            context.stroke(path,with:.color(paint),lineWidth:1)
        }
        for label in projection.labels where range.contains(label.index) {
            let px = x(label.index), py = y(label.value)
            guard px.isFinite, py.isFinite else { continue }
            let size: CGFloat = label.size == "tiny" ? 9 : label.size == "small" ? 11 : 13
            let foreground = color(label.textColor) ?? .primary
            let text = context.resolve(Text(label.text).font(.system(size:size)).foregroundStyle(foreground))
            let measured = text.measure(in: bounds.size)
            let below = label.style == "label_up"
            let rect = CGRect(x:px-measured.width/2-5,
                y:below ? py+5 : py-measured.height-15,
                width:measured.width+10,height:measured.height+8)
            if let fill = color(label.color) {
                context.fill(Path(roundedRect:rect,cornerRadius:3),with:.color(fill))
                var pointer = Path()
                pointer.move(to:CGPoint(x:px,y:py))
                let edge = below ? rect.minY : rect.maxY
                pointer.addLine(to:CGPoint(x:px-4,y:edge))
                pointer.addLine(to:CGPoint(x:px+4,y:edge))
                pointer.closeSubpath()
                context.fill(pointer,with:.color(fill))
            }
            context.draw(text,at:CGPoint(x:rect.midX,y:rect.midY),anchor:.center)
        }
        for glyph in projection.glyphs where range.contains(glyph.index) {
            let top = glyph.location == "top"
            let text = Text(verbatim: glyph.text).font(.system(size: 12))
                .foregroundStyle(color(glyph.color) ?? .primary)
            context.draw(context.resolve(text),
                at: CGPoint(x: x(glyph.index), y: top ? bounds.minY + 4 : bounds.maxY - 4),
                anchor: top ? .top : .bottom)
        }
        for table in projection.tables { drawTable(table, in: context, bounds: bounds) }
    }

    private func drawPaintedCandles(in context: GraphicsContext, range: Range<Int>,
                                    spacing: CGFloat, x: (Int) -> CGFloat, y: (Double) -> CGFloat) {
        guard !projection.paintedCandles.isEmpty else { return }
        // Match the pinned CandleKit candle footprint at the existing canvas
        // scale so a Pine recolor covers its original border and wick.
        let scale = max(1, displayScale)
        let wickPixels = max(1, scale.rounded())
        var bodyPixels = max(wickPixels, (spacing * bodyWidthRatio * scale).rounded(.down))
        if Int(bodyPixels - wickPixels).isMultiple(of: 2) == false { bodyPixels -= 1 }
        let wickWidth = wickPixels / scale
        let showsBodies = bodyPixels > wickPixels

        func snap(_ coordinate: CGFloat) -> CGFloat { (coordinate * scale).rounded() / scale }
        for candle in projection.paintedCandles where range.contains(candle.index) {
            let center = x(candle.index), high = y(candle.high), low = y(candle.low)
            let open = y(candle.open), close = y(candle.close)
            guard [center, high, low, open, close].allSatisfy(\.isFinite) else { continue }
            let left = ((center * scale).rounded() - bodyPixels / 2).rounded(.down) / scale
            let body = CGRect(x: left, y: min(snap(open), snap(close)), width: bodyPixels / scale,
                              height: max(abs(snap(open) - snap(close)), 1 / scale))
            let wick = CGRect(x: left + (body.width - wickWidth) / 2, y: snap(high),
                              width: wickWidth, height: max(snap(low) - snap(high), 1 / scale))
            let hollow = hollowUp && candle.close >= candle.open && showsBodies
            if let paint = color(candle.wickColor) {
                if hollow {
                    let top = CGRect(x: wick.minX, y: wick.minY, width: wick.width,
                                     height: max(0, body.minY - wick.minY))
                    let bottom = CGRect(x: wick.minX, y: body.maxY, width: wick.width,
                                        height: max(0, wick.maxY - body.maxY))
                    context.fill(Path(top), with: .color(paint))
                    context.fill(Path(bottom), with: .color(paint))
                } else {
                    context.fill(Path(wick), with: .color(paint))
                }
            }
            guard showsBodies else { continue }
            if !hollow, let paint = color(candle.bodyColor) {
                context.fill(Path(body), with: .color(paint))
            }
            if let paint = color(candle.borderColor) {
                let outline = body.insetBy(dx: wickWidth / 2, dy: min(wickWidth / 2, body.height / 2))
                context.stroke(Path(outline), with: .color(paint), lineWidth: wickWidth)
            }
        }
    }

    private func drawTable(_ table: PinePlotValue, in context: GraphicsContext, bounds: CGRect) {
        let rows = (table["cells"]?.items ?? []).compactMap(\.items).filter { row in
            row.contains { $0["text"]?.text?.isEmpty == false || $0["bgcolor"]?.text?.isEmpty == false }
        }
        guard let columnCount = rows.map(\.count).max(), columnCount > 0 else { return }
        let padding: CGFloat = 4
        var widths = Array(repeating: CGFloat.zero, count: columnCount)
        var heights = Array(repeating: CGFloat.zero, count: rows.count)
        let texts = rows.enumerated().map { rowIndex, row in
            row.enumerated().map { column, cell in
                let size: CGFloat
                switch cell["text_size"]?.text {
                case "tiny": size = 8
                case "small": size = 10
                case "large": size = 14
                case "huge": size = 16
                default: size = 12
                }
                let formatted = Text(verbatim: cell["text"]?.text ?? "").font(.system(size: size))
                    .foregroundStyle(color(cell["text_color"]?.text) ?? .primary)
                let resolved = context.resolve(formatted)
                let measured = resolved.measure(in: bounds.size)
                widths[column] = max(widths[column], measured.width + 2 * padding)
                heights[rowIndex] = max(heights[rowIndex], measured.height + padding)
                return resolved
            }
        }
        let width = widths.reduce(0, +)
        let height = heights.reduce(0, +)
        let position = table["position"]?.text ?? "top_right"
        let left = position.hasSuffix("left") ? bounds.minX + padding :
            position.hasSuffix("right") ? bounds.maxX - width - padding : bounds.midX - width / 2
        var rowY = position.hasPrefix("top") ? bounds.minY + padding :
            position.hasPrefix("bottom") ? bounds.maxY - height - padding : bounds.midY - height / 2
        let outline = Path(CGRect(x: left, y: rowY, width: width, height: height))
        if let background = color(table["bgcolor"]?.text) { context.fill(outline, with: .color(background)) }
        for (rowIndex, row) in rows.enumerated() {
            var columnX = left
            for (column, cell) in row.enumerated() {
                let rect = CGRect(x: columnX, y: rowY, width: widths[column], height: heights[rowIndex])
                if let background = color(cell["bgcolor"]?.text) { context.fill(Path(rect), with: .color(background)) }
                switch cell["text_halign"]?.text {
                case "left":
                    context.draw(texts[rowIndex][column], at: CGPoint(x: rect.minX + padding, y: rect.midY), anchor: .leading)
                case "right":
                    context.draw(texts[rowIndex][column], at: CGPoint(x: rect.maxX - padding, y: rect.midY), anchor: .trailing)
                default:
                    context.draw(texts[rowIndex][column], at: CGPoint(x: rect.midX, y: rect.midY))
                }
                columnX += widths[column]
            }
            rowY += heights[rowIndex]
        }
        if let border = color(table["frame_color"]?.text), let width = table["frame_width"]?.number, width > 0 {
            context.stroke(outline, with: .color(border), lineWidth: CGFloat(width))
        }
    }
}
