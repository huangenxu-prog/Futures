#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Generated dependency directory outside App/Vendor tracked baseline.
dest=.native-chart-deps
mkdir -p "$dest"
clone_exact() {
  local url="$1" sha="$2" dir="$3"
  if [ ! -d "$dir/.git" ]; then git clone "$url" "$dir"; fi
  git -C "$dir" fetch origin "$sha"
  git -C "$dir" checkout --detach --force "$sha"
  test "$(git -C "$dir" rev-parse HEAD)" = "$sha"
}
clone_exact https://github.com/LalanaChami/CandleKit.git 834f5618578757da9095c6ed11bb91e20476cb4e "$dest/CandleKit"
clone_exact https://github.com/hellohublot/native-kline-view.git 3c7688d69ab66a33a77027fcfc6e57c4ce13f176 "$dest/native-upstream"
mkdir -p "$dest/NativeKLineView/Sources/NativeKLineView"
python3 - "$dest" <<'PY'
import pathlib, sys
root=pathlib.Path(sys.argv[1])
src=root/"native-upstream"
out=root/"NativeKLineView"
files=out/"Sources/NativeKLineView"
# Same exclusions as the upstream CocoaPods podspec. No React Native bridge.
exclude={"RNKLineView.swift","HTKLineContainerView.swift"}
for p in sorted((src/"ios/Classes").glob("*.swift")):
    if p.name not in exclude:
        (files/p.name).write_bytes(p.read_bytes())
# The original pod compiles as Swift 4. SPM compiles as modern Swift.
# Update only obsolete spellings and add event forwarding at the native
# scroll/selection boundary. No replacement gesture recognizers.
for p in files.glob("*.swift"):
    text=p.read_text()
    text=text.replace("UIGestureRecognizerState", "UIGestureRecognizer.State").replace("NSAttributedStringKey", "NSAttributedString.Key")
    p.write_text(text)
def replace_exact(path, old, new):
    p=files/path
    text=p.read_text()
    if text.count(old)!=1:
        raise RuntimeError("upstream patch mismatch: "+str(path)+" "+old[:60])
    p.write_text(text.replace(old,new,1))
replace_exact("HTKLineView.swift","    var selectedIndex = -1",'''    var qihuiSelection: ((Double?) -> Void)?
    var qihuiReachedOldest: (() -> Void)?
    var selectedIndex = -1 {
        didSet {
            if oldValue != selectedIndex {
                let time = configManager.modelArray.indices.contains(selectedIndex) ? Double(configManager.modelArray[selectedIndex].id) : nil
                qihuiSelection?(time)
            }
        }
    }''')
replace_exact("HTKLineView.swift","        let contentOffsetX = scrollView.contentOffset.x\n        var visibleStartIndex",'''        guard !configManager.modelArray.isEmpty, configManager.itemWidth > 0 else { return }
        let contentOffsetX = scrollView.contentOffset.x
        if contentOffsetX <= configManager.itemWidth * 2,
           scrollView.isDragging || scrollView.isDecelerating {
            qihuiReachedOldest?()
        }
        var visibleStartIndex''')
# Avoid queue races between live data and native drawing commands. The host
# invokes this API from UIKit's main thread. Preserve the original reload.
replace_exact("NativeKLineContainerView.swift","    public var optionList: String? {",'''    public var qihuiSelection: ((Double?) -> Void)? {
        didSet { klineView.qihuiSelection = qihuiSelection }
    }
    public var qihuiReachedOldest: (() -> Void)? {
        didSet { klineView.qihuiReachedOldest = qihuiReachedOldest }
    }
    @MainActor public func qihuiApply(_ json: String, prepend: Bool = false) {
        guard let data = json.data(using: .utf8),
              let options = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let oldFirst = configManager.modelArray.first?.id
        let oldOffset = klineView.contentOffset.x
        configManager.reloadOptionList(options)
        guard !configManager.modelArray.isEmpty else { return }
        reloadConfigManager(configManager)
        if prepend, let oldFirst,
           let index = configManager.modelArray.firstIndex(where: { $0.id == oldFirst }) {
            klineView.reloadContentOffset(oldOffset + CGFloat(index) * configManager.itemWidth)
        }
    }
    public var optionList: String? {''')
# Formula extension through the original native drawing protocol.
replace_exact("HTKLineModel.swift",'    var dateString: String = ""','    var qihuiValues = [String: CGFloat]()\n    var dateString: String = ""')
replace_exact("HTKLineModel.swift",'        model.id = dictionary["id"] as? CGFloat ?? 0','''        model.id = dictionary["id"] as? CGFloat ?? 0
        model.qihuiValues = dictionary["qihuiValues"] as? [String: CGFloat] ?? [:]''')
replace_exact("HTKLineConfigManager.swift","    var modelArray = [HTKLineModel]()","""    var qihuiPlots = [QihuiFormulaPlot]()
    var qihuiHollow = false
    var qihuiDoji = UIColor.white
    var modelArray = [HTKLineModel]()""")
replace_exact("HTKLineConfigManager.swift",'        primary = optionList["primary"] as? Int ?? -1','''        qihuiPlots = (optionList["qihuiPlots"] as? [[String: Any]] ?? []).compactMap(QihuiFormulaPlot.init)
        qihuiHollow = configList["qihuiHollow"] as? Bool ?? false
        qihuiDoji = HTColorConvert.uiColor(configList["qihuiDoji"], fallback: increaseColor)
        primary = optionList["primary"] as? Int ?? -1''')
replace_exact("HTKLineView.swift","    let mainDraw = HTMainDraw.init()","""    let mainDraw = HTMainDraw.init()
    let qihuiMainFormula = QihuiFormulaDraw(overlay: true)
    let qihuiSubFormula = QihuiFormulaDraw(overlay: false)""")
replace_exact("HTKLineView.swift","        let isEnd = contentOffset.x + 1 + bounds.size.width >= contentSize.width","""        if configManager.qihuiPlots.contains(where: { !$0.overlay }) {
            childDraw = qihuiSubFormula
        }
        let isEnd = contentOffset.x + 1 + bounds.size.width >= contentSize.width""")
replace_exact("HTKLineView.swift","        self.mainMinMaxRange = mainDraw.minMaxRange(visibleModelArray, configManager)","""        let nativeRange = mainDraw.minMaxRange(visibleModelArray, configManager)
        self.mainMinMaxRange = qihuiMainFormula.extendedRange(nativeRange, visibleModelArray, configManager)""")
replace_exact("HTKLineView.swift","            volumeDraw.drawCandle(model, i, volumeMinMaxRange.upperBound","""            qihuiMainFormula.drawCandle(model, i, mainMinMaxRange.upperBound, mainMinMaxRange.lowerBound, mainBaseY, mainHeight, context, configManager)
            volumeDraw.drawCandle(model, i, volumeMinMaxRange.upperBound""")
replace_exact("HTKLineView.swift","            volumeDraw.drawLine(model, lastModel, volumeMinMaxRange.upperBound","""            qihuiMainFormula.drawLine(model, lastModel, mainMinMaxRange.upperBound, mainMinMaxRange.lowerBound, mainBaseY, mainHeight, i, lastIndex, context, configManager)
            volumeDraw.drawLine(model, lastModel, volumeMinMaxRange.upperBound""")
replace_exact("HTMainDraw.swift","        let color = model.increment ? configManager.increaseColor : configManager.decreaseColor","""        let color = model.close == model.open ? configManager.qihuiDoji : (model.increment ? configManager.increaseColor : configManager.decreaseColor)""")
replace_exact("HTMainDraw.swift","            drawCandle(high: findValue(true), low: findValue(false), maxValue: maxValue, minValue: minValue, baseY: baseY, height: height, index: index, width: configManager.candleWidth, color: color, verticalAlignBottom: false, context: context, configManager: configManager)\n            drawCandle(high: model.high, low: model.low, maxValue: maxValue, minValue: minValue, baseY: baseY, height: height, index: index, width: configManager.candleLineWidth, color: color, verticalAlignBottom: false, context: context, configManager: configManager)","""            guard maxValue > minValue, height > 0 else { return }
            let hi = findValue(true), lo = findValue(false)
            if model.close == model.open || (model.increment && configManager.qihuiHollow) {
                let y: (CGFloat) -> CGFloat = { baseY + (maxValue - $0) / (maxValue - minValue) * height }
                let center = (CGFloat(index) + 0.5) * configManager.itemWidth
                let width = configManager.candleWidth
                let wick = configManager.candleLineWidth
                context.saveGState()
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(wick)
                context.move(to: CGPoint(x: center, y: y(model.high)))
                context.addLine(to: CGPoint(x: center, y: y(hi)))
                context.move(to: CGPoint(x: center, y: y(lo)))
                context.addLine(to: CGPoint(x: center, y: y(model.low)))
                context.strokePath()
                if hi == lo {
                    context.move(to: CGPoint(x: center-width/2, y: y(hi)))
                    context.addLine(to: CGPoint(x: center+width/2, y: y(hi)))
                    context.strokePath()
                } else {
                    context.stroke(CGRect(x: center-width/2, y: y(hi), width: width, height: max(wick,y(lo)-y(hi))))
                }
                context.restoreGState()
            } else {
                drawCandle(high: hi, low: lo, maxValue: maxValue, minValue: minValue, baseY: baseY, height: height, index: index, width: configManager.candleWidth, color: color, verticalAlignBottom: false, context: context, configManager: configManager)
                drawCandle(high: model.high, low: model.low, maxValue: maxValue, minValue: minValue, baseY: baseY, height: height, index: index, width: configManager.candleLineWidth, color: color, verticalAlignBottom: false, context: context, configManager: configManager)
            }""")
(files/"QihuiFormulaDraw.swift").write_text('''import UIKit
// Host formula output, using the original native draw protocol.
struct QihuiFormulaPlot {
    let key:String
    let title:String
    let overlay:Bool
    let color:UIColor
    let kind:String
    let width:CGFloat
    let dash:[CGFloat]
    let baseline:CGFloat
    init?(_ data:[String:Any]) {
        guard let key=data["key"] as? String, let title=data["title"] as? String,
              let overlay=data["overlay"] as? Bool else{return nil}
        self.key=key;self.title=title;self.overlay=overlay
        color=HTColorConvert.uiColor(data["color"],fallback:.yellow)
        kind=data["kind"] as? String ?? "line"
        width=max(0.5,min(8,data["width"] as? CGFloat ?? 1.5))
        dash=(data["dash"] as? [CGFloat] ?? []).filter{$0.isFinite && $0>0}
        baseline=data["baseline"] as? CGFloat ?? 0
    }
}
final class QihuiFormulaDraw:NSObject,HTKLineDrawProtocol {
    let overlay:Bool
    init(overlay:Bool){self.overlay=overlay}
    func plots(_ c:HTKLineConfigManager)->[QihuiFormulaPlot]{c.qihuiPlots.filter{$0.overlay==overlay}}
    func values(_ models:[HTKLineModel],_ c:HTKLineConfigManager)->[CGFloat] {
        plots(c).flatMap{p in
            models.compactMap{$0.qihuiValues[p.key]}.filter{$0.isFinite} + (p.kind=="bar" ? [p.baseline]:[])
        }
    }
    func safeRange(_ vals:[CGFloat])->Range<CGFloat> {
        guard let low=vals.min(),let high=vals.max() else{return 0..<1}
        if low==high{let pad=max(abs(low)*0.001,0.001);return (low-pad)..<(high+pad)}
        return low..<high
    }
    func extendedRange(_ initial:Range<CGFloat>,_ models:[HTKLineModel],_ c:HTKLineConfigManager)->Range<CGFloat>{
        safeRange([initial.lowerBound,initial.upperBound].filter{$0.isFinite}+values(models,c))
    }
    func minMaxRange(_ models:[HTKLineModel],_ c:HTKLineConfigManager)->Range<CGFloat>{safeRange(values(models,c))}
    func drawCandle(_ m:HTKLineModel,_ i:Int,_ maxValue:CGFloat,_ minValue:CGFloat,_ baseY:CGFloat,_ height:CGFloat,_ context:CGContext,_ c:HTKLineConfigManager) {
        guard maxValue>minValue,height>0 else{return}
        for p in plots(c) where p.kind=="bar" {
            guard let v=m.qihuiValues[p.key] else{continue}
            drawCandle(high:max(v,p.baseline),low:min(v,p.baseline),maxValue:maxValue,minValue:minValue,baseY:baseY,height:height,index:i,width:min(c.candleWidth,max(1,p.width)),color:p.color,verticalAlignBottom:false,context:context,configManager:c)
        }
    }
    func drawLine(_ m:HTKLineModel,_ prev:HTKLineModel,_ maxValue:CGFloat,_ minValue:CGFloat,_ baseY:CGFloat,_ height:CGFloat,_ i:Int,_ last:Int,_ context:CGContext,_ c:HTKLineConfigManager) {
        guard maxValue>minValue,height>0 else{return}
        for p in plots(c) where p.kind=="line" {
            guard let v=m.qihuiValues[p.key],let old=prev.qihuiValues[p.key] else{continue}
            let path=createLinePath(value:v,lastValue:old,maxValue:maxValue,minValue:minValue,baseY:baseY,height:height,index:i,lastIndex:last,isBezier:false,existPath:nil,context:context,configManager:c)
            context.saveGState();context.addPath(path.cgPath)
            context.setStrokeColor(p.color.cgColor);context.setLineWidth(p.width)
            if !p.dash.isEmpty{context.setLineDash(phase:0,lengths:p.dash)}
            context.strokePath();context.restoreGState()
        }
    }
    func drawText(_ m:HTKLineModel,_ x:CGFloat,_ y:CGFloat,_ context:CGContext,_ c:HTKLineConfigManager) {
        var offset=x
        let font=c.createFont(c.headerTextFontSize)
        for p in plots(c) {
            let value=m.qihuiValues[p.key].map{c.precision($0,c.price)} ?? "--"
            offset += drawText(title:p.title+":"+value,point:CGPoint(x:offset,y:y),color:p.color,font:font,context:context,configManager:c)+5
        }
    }
    func drawValue(_ maxValue:CGFloat,_ minValue:CGFloat,_ x:CGFloat,_ y:CGFloat,_ height:CGFloat,_ context:CGContext,_ c:HTKLineConfigManager) {
        drawValue(maxValue,minValue,x,y,height,0,-1,context,c)
    }
}
''')
# Persist only completed original drawing objects, using upstream value
# coordinates (timestamp/price), not view pixels or a second drawing engine.
replace_exact("NativeKLineContainerView.swift","    public var optionList: String? {",'''    public var qihuiDrawingChanged: ((Data) -> Void)?
    public func qihuiDrawingData() -> Data? {
        let complete = klineView.drawContext.drawItemList.filter {
            $0.drawType != .none && $0.pointList.count == $0.drawType.count
        }
        let records: [[String:Any]] = complete.map { item in
            var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1
            item.drawColor.getRed(&r,green:&g,blue:&b,alpha:&a)
            return ["tool":item.drawType.rawValue,"points":item.pointList.map{[Double($0.x),Double($0.y)]},
                    "color":[Double(r),Double(g),Double(b),Double(a)],"width":Double(item.drawLineHeight),
                    "dashWidth":Double(item.drawDashWidth),"dashSpace":Double(item.drawDashSpace),"locked":item.drawIsLock]
        }
        return try? JSONSerialization.data(withJSONObject:records,options:[.sortedKeys])
    }
    public func qihuiRestoreDrawingData(_ data:Data) {
        guard let records=try? JSONSerialization.jsonObject(with:data) as? [[String:Any]] else{return}
        let restored=records.prefix(500).compactMap { record -> HTDrawItem? in
            guard let raw=record["tool"] as? Int,let tool=HTDrawType(rawValue:raw),tool != .none,
                  let points=record["points"] as? [[Double]],points.count==tool.count,
                  points.allSatisfy({$0.count==2 && $0.allSatisfy{$0.isFinite}}),
                  let first=points.first else{return nil}
            let item=HTDrawItem(tool,CGPoint(x:first[0],y:first[1]))
            item.pointList=points.map{CGPoint(x:$0[0],y:$0[1])}
            if let rgba=record["color"] as? [Double],rgba.count==4,rgba.allSatisfy({$0.isFinite && $0>=0 && $0<=1}) {
                item.drawColor=UIColor(red:rgba[0],green:rgba[1],blue:rgba[2],alpha:rgba[3])
            }
            item.drawLineHeight=max(0.5,min(10,record["width"] as? CGFloat ?? 1))
            item.drawDashWidth=max(0,min(100,record["dashWidth"] as? CGFloat ?? 1))
            item.drawDashSpace=max(0,min(100,record["dashSpace"] as? CGFloat ?? 0))
            item.drawIsLock=record["locked"] as? Bool ?? false
            return item
        }
        configManager.shouldReloadDrawItemIndex=HTDrawState.showPencil.rawValue
        configManager.drawType = .none
        klineView.drawContext.drawItemList=restored
        klineView.setNeedsDisplay()
    }
    public var optionList: String? {''')
replace_exact("NativeKLineContainerView.swift","        klineView.drawContext.touchesGesture(location, translation, state)","""        klineView.drawContext.touchesGesture(location, translation, state)
        if state == .ended,let data=qihuiDrawingData(){qihuiDrawingChanged?(data)}""")
# CandleKit has no distinct doji setting at the pinned revision. Add one
# optional color to its native style, and use its existing batched geometry
# for dojis in both normal and reveal-animation render paths.
ck=root/"CandleKit/Sources/CandleKit"
def replace_candle(path,old,new,count=1):
    p=ck/path
    content=p.read_text()
    if content.count(old)!=count:
        raise RuntimeError("CandleKit patch mismatch: "+path+" "+old[:60])
    p.write_text(content.replace(old,new))
replace_candle("Configuration.swift","    public var downColor: Color","    public var downColor: Color\n    public var dojiColor: Color? = nil")
replace_candle("BaseLayer.swift","        var dimFallingWicks = Path()","""        var dimFallingWicks = Path()
        var dojis=Path()
        var dimDojis=Path()""")
replace_candle("BaseLayer.swift","            let isDimmed = focusedCandleIndex != nil && focusedCandleIndex != index","""            let isDimmed = focusedCandleIndex != nil && focusedCandleIndex != index
            if candle.open == candle.close && style.dojiColor != nil {
                if isDimmed {
                    dimDojis.addRect(wick)
                    if drawsBodies{dimDojis.addRect(body)}
                } else {
                    dojis.addRect(wick)
                    if drawsBodies{dojis.addRect(body)}
                }
                continue
            }""")
replace_candle("BaseLayer.swift","        context.fill(risingWicks, with: .color(style.upColor))","""        if let color=style.dojiColor{context.fill(dojis,with:.color(color))}
        context.fill(risingWicks, with: .color(style.upColor))""")
replace_candle("BaseLayer.swift","            context.fill(dimRisingWicks, with: .color(style.upColor.opacity(dimOpacity)))","""            if let color=style.dojiColor{context.fill(dimDojis,with:.color(color.opacity(dimOpacity)))}
            context.fill(dimRisingWicks, with: .color(style.upColor.opacity(dimOpacity)))""")
replace_candle("BaseLayer.swift","        var hollowBodies  = [Path](repeating: Path(), count: buckets)","""        var hollowBodies  = [Path](repeating: Path(), count: buckets)
        var dojis = [Path](repeating: Path(), count: buckets)""")
replace_candle("BaseLayer.swift","            let body    = CGRect(x: bodyLeft / scale, y: bodyTop, width: bodyWidth / scale, height: bodyH)","""            let body    = CGRect(x: bodyLeft / scale, y: bodyTop, width: bodyWidth / scale, height: bodyH)
            if candle.open == candle.close && style.dojiColor != nil {
                dojis[bucket].addRect(CGRect(x:wickX,y:highY,width:wickPts,height:max(lowY-highY,pixels.hairline)))
                if drawsBodies{dojis[bucket].addRect(body)}
                continue
            }""")
replace_candle("BaseLayer.swift","            bucketContext.opacity *= opacity","""            bucketContext.opacity *= opacity
            if let color=style.dojiColor{bucketContext.fill(dojis[bucket],with:.color(color))}""")
(out/"Package.swift").write_text('''// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "NativeKLineView",
    platforms: [.iOS(.v13)],
    products: [.library(name: "NativeKLineView", targets: ["NativeKLineView"])],
    dependencies: [.package(url: "https://github.com/airbnb/lottie-ios.git", exact: "4.5.0")],
    targets: [.target(name: "NativeKLineView", dependencies: [.product(name: "Lottie", package: "lottie-ios")])]
)
''')
# Extract upstream example's model/indicator calculation/configuration code,
# not its mock feed, controller, alerts or demo UI. Keep math unchanged.
demo=(src/"examples/ios/Sources/ViewController.swift").read_text()
start=demo.index("    func processKLineData(rawData:")
end=demo.index("private struct KLineItem")
tail=demo[start:end].replace("private extension ViewController", "private extension QihuiNativeDemoCodec")
tail=tail.replace("    func processKLineData(rawData:", "    private func processKLineData(rawData:").replace("    func packOptionList(modelArray:", "    private func packOptionList(modelArray:")
head='''import UIKit
// Adapted from the pinned author example. Native renderer code is untouched.
public final class QihuiNativeDemoCodec {
    private var isDarkTheme = false
    private var selectedTimeType = 2
    private var selectedMainIndicator = 1
    private var selectedSubIndicator = 3
    private var selectedDrawTool = DrawTypeConstants.none
    private var drawShouldContinue = true
    private var qihuiParameters=[String:Int]()
    public init() {}
    public func encode(rows: [[Double]], dark: Bool, period: Int, main: Int, sub: Int,
                       digits: Int, colors: [String: Int], scrollToEnd: Bool, hollow: Bool,
                       formulaPlots: [[String:Any]], formulaValues: [Double:[String:Double]],
                       parameters: [String:Int], indicatorColors: [Int]) -> String? {
        isDarkTheme=dark
        selectedTimeType=period
        selectedMainIndicator=main
        selectedSubIndicator=sub
        qihuiParameters=parameters
        let items=rows.compactMap { r -> KLineItem? in
            guard r.count==6, r.allSatisfy({$0.isFinite}) else { return nil }
            return KLineItem(time:r[0],open:r[1],high:r[2],low:r[3],close:r[4],volume:r[5])
        }
        guard items.count==rows.count, !items.isEmpty else { return nil }
        var options=packOptionList(modelArray:processKLineData(rawData:items))
        options["price"]=digits
        options["qihuiPlots"]=formulaPlots
        if var models=options["modelArray"] as? [[String:Any]] {
            for i in models.indices {
                let t=models[i]["id"] as? Double ?? 0
                let values=formulaValues[t] ?? [:]
                models[i]["qihuiValues"]=values
                var readout=models[i]["selectedItemList"] as? [[String:Any]] ?? []
                for p in formulaPlots {
                    if let k=p["key"] as? String,let value=values[k],let title=p["title"] as? String {
                        readout.append(["title":title,"detail":fixRound(value:value,precision:digits,showSign:true,showGrouping:false)])
                    }
                }
                models[i]["selectedItemList"]=readout
            }
            options["modelArray"]=models
        }
        options["shouldScrollToEnd"]=scrollToEnd
        options.removeValue(forKey:"drawList")
        if var cfg=options["configList"] as? [String:Any] {
            if let bg=colors["background"] { cfg["backgroundColor"]=bg }
            cfg["qihuiHollow"]=hollow
            if indicatorColors.count==6 {cfg["targetColorList"]=indicatorColors}
            cfg["qihuiDoji"]=colors["doji"]
            if formulaPlots.contains(where: {($0["overlay"] as? Bool)==false}) {cfg["mainFlex"]=0.6}
            if let up=colors["up"], let down=colors["down"] {
                cfg["colorList"]=["increaseColor":up,"decreaseColor":down]
            }
            options["configList"]=cfg
        }
        guard JSONSerialization.isValidJSONObject(options),
              let data=try? JSONSerialization.data(withJSONObject:options,options:[.sortedKeys])
        else { return nil }
        return String(data:data,encoding:.utf8)
    }
'''
# The first extracted function is in the class itself; the original extension
# closing brace closes that class. Remaining author helpers stay file-private.
helpers=demo[end:]
# Adapt only default input parameters, not the author math.
for old,new in [["TargetItem(title: \"5\", selected: isMASelected()","TargetItem(title: String(qihuiParameters[\"ma1\"] ?? 5), selected: isMASelected()"],["TargetItem(title: \"10\", selected: isMASelected()","TargetItem(title: String(qihuiParameters[\"ma2\"] ?? 10), selected: isMASelected()"],["TargetItem(title: \"20\", selected: isMASelected()","TargetItem(title: String(qihuiParameters[\"ma3\"] ?? 20), selected: isMASelected()"],["TargetItem(title: \"5\", selected: true","TargetItem(title: String(qihuiParameters[\"vol1\"] ?? 5), selected: true"],["TargetItem(title: \"10\", selected: true","TargetItem(title: String(qihuiParameters[\"vol2\"] ?? 10), selected: true"],["bollN: 20,","bollN: qihuiParameters[\"bollN\"] ?? 20,"],["bollP: 2,","bollP: qihuiParameters[\"bollP\"] ?? 2,"],["macdS: 12,","macdS: qihuiParameters[\"macdS\"] ?? 12,"],["macdL: 26,","macdL: qihuiParameters[\"macdL\"] ?? 26,"],["macdM: 9,","macdM: qihuiParameters[\"macdM\"] ?? 9,"],["kdjN: 9,","kdjN: qihuiParameters[\"kdjN\"] ?? 9,"],["kdjM1: 3,","kdjM1: qihuiParameters[\"kdjM1\"] ?? 3,"],["kdjM2: 3,","kdjM2: qihuiParameters[\"kdjM2\"] ?? 3,"],["TargetItem(title: \"6\", selected: isRSISelected()","TargetItem(title: String(qihuiParameters[\"rsi1\"] ?? 6), selected: isRSISelected()"],["TargetItem(title: \"12\", selected: isRSISelected()","TargetItem(title: String(qihuiParameters[\"rsi2\"] ?? 12), selected: isRSISelected()"],["TargetItem(title: \"24\", selected: isRSISelected()","TargetItem(title: String(qihuiParameters[\"rsi3\"] ?? 24), selected: isRSISelected()"],["TargetItem(title: \"14\", selected: isWRSelected()","TargetItem(title: String(qihuiParameters[\"wr\"] ?? 14), selected: isWRSelected()"]]:
    if tail.count(old)!=1: raise RuntimeError("parameter patch mismatch: "+old)
    tail=tail.replace(old,new,1)
(files/"QihuiNativeDemoCodec.swift").write_text(head+tail+helpers)
PY
