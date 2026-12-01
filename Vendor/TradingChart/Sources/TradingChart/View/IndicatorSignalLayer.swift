import SwiftUI
import TradingChartCore

/// Only present for indicators that emit drawing primitives. The native
/// price chart, scrolling, crosshair and gesture layers stay unchanged.
@available(iOS 17.0, *)
struct IndicatorSignalLayer: View {
    let outputs: [IndicatorOutput]
    let visible: ClosedRange<Date>
    let domain: ClosedRange<Double>
    let candleWidth: CGFloat
    @Environment(\.tradingChartTheme) private var theme

    var body: some View {
        Canvas { context,size in
            let span = visible.upperBound.timeIntervalSince(visible.lowerBound)
            guard span > 0, size.width > 0, size.height > 0 else { return }
            let mapping = YMapping(domain:domain,height:size.height)
            func x(_ time: Date) -> CGFloat {
                CGFloat(time.timeIntervalSince(visible.lowerBound)/span)*size.width
            }
            for output in outputs {
                NativeIndicatorPainter.draw(output, in:context, visible:visible, candleWidth:candleWidth,
                    plotWidth:size.width, fallback:theme.line, x:x, y:{ mapping.y(of:$0) })

            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Both native chart packages supply their own visible range and price transformations.
@available(iOS 17.0, *)
public enum NativeIndicatorPainter {
    public static func draw(_ output:IndicatorOutput, in context:GraphicsContext, visible:ClosedRange<Date>,
                            candleWidth:CGFloat, plotWidth:CGFloat, fallback:Color,
                            x:(Date)->CGFloat, y:(Double)->CGFloat) {
        // Multiple fill series may overlap; end times are not necessarily monotonic.
        for strip in output.gradientStrips where strip.end >= visible.lowerBound && strip.start <= visible.upperBound {
            let x1=x(strip.start),x2=x(strip.end)
            let u1=y(strip.upperStart),u2=y(strip.upperEnd)
            let l1=y(strip.lowerStart),l2=y(strip.lowerEnd)
            let top=y(strip.gradientTop),bottom=y(strip.gradientBottom)
            guard [x1,x2,u1,u2,l1,l2,top,bottom].allSatisfy(\.isFinite),x2>x1 else{continue}
            var path=Path()
            path.move(to:CGPoint(x:x1,y:u1));path.addLine(to:CGPoint(x:x2,y:u2))
            path.addLine(to:CGPoint(x:x2,y:l2));path.addLine(to:CGPoint(x:x1,y:l1));path.closeSubpath()
            if abs(top-bottom)<0.1 || strip.topColor==strip.bottomColor {
                context.fill(path,with:.color(Color(strip.topColor)))
            } else {
                context.fill(path,with:.linearGradient(Gradient(colors:[Color(strip.topColor),Color(strip.bottomColor)]),startPoint:CGPoint(x:x1,y:top),endPoint:CGPoint(x:x1,y:bottom)))
            }
        }
        let candleFrom=output.paintedCandles.partitionPoint{$0.time>=visible.lowerBound}
        let candleTo=output.paintedCandles.partitionPoint{$0.time>visible.upperBound}
        for candle in output.paintedCandles[candleFrom..<max(candleFrom,candleTo)] {
            let px=x(candle.time),hi=y(candle.high),lo=y(candle.low)
            let op=y(candle.open),cl=y(candle.close)
            guard [px,hi,lo,op,cl].allSatisfy(\.isFinite) else{continue}
            let w=max(1,candleWidth)
            var wick=Path()
            wick.move(to:CGPoint(x:px,y:hi));wick.addLine(to:CGPoint(x:px,y:lo))
            context.stroke(wick,with:.color(Color(candle.wick)),lineWidth:1)
            let body=Path(CGRect(x:px-w/2,y:min(op,cl),width:w,height:max(1,abs(op-cl))))
            if !candle.hollow { context.fill(body,with:.color(Color(candle.body))) }
            context.stroke(body,with:.color(Color(candle.border)),lineWidth:1)
        }
        for series in output.segmentSeries {
            let color = series.style.color.map(Color.init) ?? fallback
            for segment in series.visible(in:visible) {
                guard let (a,b) = segment.clipped(to:visible) else { continue }
                let x1 = x(a.time), x2 = x(b.time)
                let y1 = y(a.value), y2 = y(b.value)
                guard [x1,x2,y1,y2].allSatisfy(\.isFinite) else { continue }
                var path = Path()
                path.move(to:CGPoint(x:x1,y:y1))
                path.addLine(to:CGPoint(x:x2,y:y2))
                context.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:CGFloat(series.style.width),lineCap:.round,dash:series.style.dash.map { CGFloat($0) }))
            }
        }
        let margin = Double(candleWidth)/Double(max(1,plotWidth))*visible.upperBound.timeIntervalSince(visible.lowerBound)
        let from = visible.lowerBound.addingTimeInterval(-margin)
        let to = visible.upperBound.addingTimeInterval(margin)
        let lo = output.sticks.partitionPoint { $0.time >= from }
        let hi = output.sticks.partitionPoint { $0.time > to }
        for stick in output.sticks[lo..<max(lo,hi)] {
            let px = x(stick.time), y1 = y(stick.start), y2 = y(stick.end)
            guard px.isFinite,y1.isFinite,y2.isFinite,stick.width.isFinite else { continue }
            let color = stick.color.map(Color.init) ?? fallback
            let width = max(1,candleWidth*CGFloat(min(10,max(0,stick.width)))/10)
            let rect = CGRect(x:px-width/2,y:min(y1,y2),width:width,height:max(1,abs(y2-y1)))
            if stick.hollow && width > 1 {
                context.stroke(Path(rect),with:.color(color),lineWidth:1)
            } else {
                context.fill(Path(rect),with:.color(color))
            }
        }
        let badgeFrom=output.badges.partitionPoint{$0.time>=visible.lowerBound}
        let badgeTo=output.badges.partitionPoint{$0.time>visible.upperBound}
        for badge in output.badges[badgeFrom..<max(badgeFrom,badgeTo)] {
            let px=x(badge.time),py=y(badge.value)
            guard px.isFinite,py.isFinite else{continue}
            let text=context.resolve(Text(badge.text).font(.system(size:CGFloat(badge.fontSize),weight:.semibold)).foregroundColor(Color(badge.foreground)))
            let measured=text.measure(in:CGSize(width:160,height:64))
            var cy=py
            if let bg=badge.background {
                let h=measured.height+6,w=measured.width+10
                if badge.pointer=="up"{cy=py+h/2+4}
                if badge.pointer=="down"{cy=py-h/2-4}
                let rect=CGRect(x:px-w/2,y:cy-h/2,width:w,height:h)
                context.fill(Path(roundedRect:rect,cornerRadius:3),with:.color(Color(bg)))
                if badge.pointer=="up" || badge.pointer=="down" {
                    var pointer=Path();pointer.move(to:CGPoint(x:px,y:py))
                    let edge=badge.pointer=="up" ? rect.minY:rect.maxY
                    pointer.addLine(to:CGPoint(x:px-4,y:edge));pointer.addLine(to:CGPoint(x:px+4,y:edge));pointer.closeSubpath()
                    context.fill(pointer,with:.color(Color(bg)))
                }
            }
            context.draw(text,at:CGPoint(x:px,y:cy))
        }
        let first = output.signals.partitionPoint { $0.time >= visible.lowerBound }
        let end = output.signals.partitionPoint { $0.time > visible.upperBound }
        for signal in output.signals[first..<max(first,end)] {
            let px = x(signal.time), py = y(signal.value)
            guard px.isFinite,py.isFinite else { continue }
            let color = signal.color.map(Color.init) ?? fallback
            let text = Text(signal.text).font(.system(size:CGFloat(signal.fontSize),weight:.semibold)).foregroundColor(color)
            context.draw(text,at:CGPoint(x:px,y:py),anchor:.center)
        }
    }

    public static func drawHistogramsAndLevels(_ output:IndicatorOutput, in context:GraphicsContext,
                visible:ClosedRange<Date>, plot:CGRect, candleWidth:CGFloat, x:(Date)->CGFloat, y:(Double)->CGFloat) {
        for histogram in output.histograms {
            let baseline=y(histogram.baseline)
            for bar in histogram.bars where visible.contains(bar.time) {
                let value=y(bar.value)
                let rect=CGRect(x:x(bar.time)-candleWidth/2,y:min(value,baseline),width:candleWidth,height:max(1,abs(value-baseline)))
                context.fill(Path(rect),with:.color(bar.color.map(Color.init) ?? .primary))
            }
        }
        for level in output.levels {
            var path=Path()
            let py=y(level.value)
            path.move(to:CGPoint(x:plot.minX,y:py));path.addLine(to:CGPoint(x:plot.maxX,y:py))
            context.stroke(path,with:.color(level.color.map(Color.init) ?? .secondary),style:StrokeStyle(lineWidth:1,dash:level.dash.map{CGFloat($0)}))
        }
    }
}
