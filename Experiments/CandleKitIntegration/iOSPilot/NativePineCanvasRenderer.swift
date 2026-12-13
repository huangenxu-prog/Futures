import SwiftUI

/// Pilot only. Pure drawing inside CandleKit's supplied coordinate system.
/// Does not own a viewport, receive touches, calculate formulas or mutate bars.
/// Unmapped visual types remain explicit diagnostics in the projection.
struct NativePineCanvasRenderer {
    let projection: NativePineVisualProjection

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
        // Paint script-provided OHLC only as an indicator overlay. Never
        // mutate the native candle data or its trading/price semantics.
        for candle in projection.paintedCandles where range.contains(candle.index) {
            let px = x(candle.index), hi = y(candle.high), lo = y(candle.low)
            let op = y(candle.open), cl = y(candle.close)
            guard [px,hi,lo,op,cl].allSatisfy(\.isFinite) else { continue }
            let width = max(1, spacing * 0.68)
            if let wick = color(candle.wickColor) {
                var path = Path()
                path.move(to:CGPoint(x:px,y:hi)); path.addLine(to:CGPoint(x:px,y:lo))
                context.stroke(path,with:.color(wick),lineWidth:1)
            }
            let body = Path(CGRect(x:px-width/2,y:min(op,cl),width:width,height:max(1,abs(op-cl))))
            // Preserve Qihui's existing hollow rising / filled falling visual convention.
            if candle.close < candle.open, let paint = color(candle.bodyColor) {
                context.fill(body,with:.color(paint))
            }
            if let border = color(candle.borderColor) {
                context.stroke(body,with:.color(border),lineWidth:1)
            }
        }
        for series in projection.histograms {
            for p in series.points where range.contains(p.index) {
                guard let paint = color(p.color) else { continue }
                let px = x(p.index), py = y(p.value), base = y(series.baseline)
                guard [px,py,base].allSatisfy(\.isFinite) else { continue }
                let width = max(1, min(spacing * 0.8, CGFloat(series.width)))
                context.fill(Path(CGRect(x:px-width/2,y:min(py,base),width:width,height:abs(py-base))),with:.color(paint))
            }
        }
        for series in projection.lines {
            for segment in series.segments where range.contains(segment.first.index) || range.contains(segment.last.index) {
                guard let paint = color(segment.last.color) else { continue }
                let a = CGPoint(x:x(segment.first.index), y:y(segment.first.value))
                let b = CGPoint(x:x(segment.last.index), y:y(segment.last.value))
                guard [a.x,a.y,b.x,b.y].allSatisfy(\.isFinite) else { continue }
                var path = Path()
                path.move(to:a); path.addLine(to:b)
                context.stroke(path,with:.color(paint),style:StrokeStyle(lineWidth:CGFloat(max(0.5,series.width)),lineCap:.round))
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
    }
}
