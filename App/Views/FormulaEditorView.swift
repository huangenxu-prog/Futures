import SwiftUI
import UIKit
import TradingChart

struct FormulaEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.qihuiInPageStack) private var inPageStack
    @FocusState private var focusedField: String?
    @State var draft: FormulaDefinition
    let onSave: (FormulaDefinition) -> Void
    var market: PineChartSnapshot? = nil
    @State private var previewModel: TradingChartModel?
    @State private var metadata: PinePlotFrame.Metadata?
    @State private var checking = false
    var onExit: (() -> Void)? = nil
    @State private var result: String?
    @State private var passed = false
    @State private var showHelp = false
    @State private var showColors = false
    @State private var errorRange: NSRange?
    @State private var jump = 0
    @State private var selection = NSRange(location:0,length:0)
    @State private var insertion = 0
    @State private var command = ""
    @State private var commandID = 0
    @State private var showFind = false
    @State private var query = ""
    @State private var showPreview = false
    @State private var previewSource: String?
    @State private var editorHeight: CGFloat = 320

    var body: some View {
        QihuiPageStack {
            GeometryReader { viewport in
            ScrollView(.vertical) {
            VStack(alignment:.leading,spacing:12) {
                VStack(spacing:10) {
                    HStack {
                        Text("名称").foregroundStyle(MarketPalette.muted).frame(width:48,alignment:.leading)
                        TextField("指标名称",text:$draft.name).focused($focusedField,equals:"name")

                    }
                    Divider()
                    VStack(alignment:.leading,spacing:6) {
                        Text("展示位置").foregroundStyle(MarketPalette.muted)
                        Picker("展示位置",selection:Binding(get:{draft.resolvedPlacement},set:{draft.selectPlacement($0)})) {
                            Text("副图").tag(FormulaDisplayPlacement.pane)
                            Text("主图叠加").tag(FormulaDisplayPlacement.overlay)
                            Text("K线附属").tag(FormulaDisplayPlacement.attached)
                        }.pickerStyle(.segmented)
                        if draft.resolvedPlacement == .attached {
                            Text("主图叠加（K线附属）：保持K线价格轴，不参与自动缩放。")
                                .font(.caption2).foregroundStyle(MarketPalette.muted)
                        }
                    }

                }.font(.subheadline).padding(12).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
                HStack {
                    Text("公式编辑").font(.subheadline.weight(.semibold)).foregroundStyle(MarketPalette.accent)
                    Spacer()
                    Text("Pine v5 / v6").font(.caption).foregroundStyle(MarketPalette.muted)
                }
                VStack(spacing:0) {
                HStack(spacing:14) {
                    Button { runCommand("undo") } label: { Image(systemName:"arrow.uturn.backward") }.accessibilityLabel("撤销")
                    Button { runCommand("redo") } label: { Image(systemName:"arrow.uturn.forward") }.accessibilityLabel("重做")
                    Button { showFind.toggle() } label: { Image(systemName:"magnifyingglass") }.accessibilityLabel("查找")
                    Spacer()
                    Button { dismissInput(); showHelp.toggle(); if showHelp { showColors=false } } label: { Label("函数",systemImage:"function") }
                    Button { dismissInput(); showColors.toggle(); if showColors { showHelp=false } } label: { Label("颜色",systemImage:"paintpalette") }
                }.font(.caption).buttonStyle(.plain).padding(10)
                Divider()
                if showFind { HStack { TextField("查找代码",text:$query).textFieldStyle(.roundedBorder); Button("下一个") { findNext() } }.padding(8) }
                ZStack(alignment:.topLeading) {
                    NativeFormulaTextView(text:$draft.source,errorRange:errorRange,jump:jump,selection:$selection,insertion:insertion,command:command,commandID:commandID,contentHeight:$editorHeight)
                    if draft.source.isEmpty {
                        Text("在此粘贴 TradingView 指标源码").font(.system(size:13)).foregroundStyle(.secondary)
                            .padding(.top,8).padding(.leading,38).allowsHitTesting(false)
                    }
                }.frame(maxWidth:.infinity).frame(height:max(320,editorHeight)).clipped()
                Divider()
                HStack {
                    if let result {
                        Button { if errorRange != nil { jump += 1 } } label: { Text(result).font(.caption).foregroundStyle(passed ? Color.green : Color.red) }.buttonStyle(.plain)
                    } else { Text("尚未检查").font(.caption).foregroundStyle(MarketPalette.muted) }
                    Spacer(); Text("\(draft.source.components(separatedBy:.newlines).count) 行").font(.caption.monospacedDigit()).foregroundStyle(MarketPalette.muted)
                }.padding(10)
                }.background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).stroke(Color.primary.opacity(0.12),lineWidth:1))
                Button("检查公式") { dismissInput(); validate() }.font(.subheadline.weight(.semibold)).foregroundStyle(MarketPalette.accent)
                if showColors {
                    HStack(spacing:12) {
                        ForEach(["FF4545","20C6C8","D77DFF","FFFF00","4C8DFF","FFFFFF","FF00FF"],id:\.self) { hex in
                            Button {
                                insert(colorToken(hex))
                            } label: {
                                Circle().fill(swatch(hex)).frame(width:30,height:30)
                                    .overlay(Circle().stroke(Color.white.opacity(0.25),lineWidth:1))
                            }.buttonStyle(.plain).accessibilityLabel("插入 "+colorToken(hex))
                        }
                    }.frame(maxWidth:.infinity).padding(.vertical,8)
                }
                Button { showHelp.toggle(); if showHelp { showColors=false } } label: {
                    HStack { Text("语法说明"); Spacer(); Image(systemName:showHelp ? "chevron.up" : "chevron.down") }.padding(12).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
                }.buttonStyle(.plain)
                if showHelp {
                    ScrollView {
                        VStack(alignment:.leading,spacing:8) {
                    Text("以 //@version=5 或 //@version=6 开头，用 indicator 声明名称和绘制位置。")
                    Text("例如 plot(ta.ema(close, 20), title=\"EMA\", color=color.yellow, linewidth=2)")
                    Text("input 定义的参数在检查通过后可以调整。")
                        }.font(.caption).foregroundStyle(MarketPalette.muted).frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(maxHeight:150)
                }
                if let metadata {
                    ForEach(metadata.inputs) { input in
                        HStack {
                            Text(input.name)
                            Spacer()
                            TextField(input.type, text: parameterBinding(input))
                                .multilineTextAlignment(.trailing)
                                .autocorrectionDisabled()
                        }
                    }
                }
                Button { dismissInput(); if showPreview { showPreview=false } else { validate(preview:true) } } label: {
                    HStack { Text("效果预览"); Spacer(); Image(systemName:showPreview ? "chevron.up" : "chevron.down") }.padding(12).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
                }
                if showPreview, let previewModel {
                    TradingChartView(model:previewModel).frame(height:draft.overlay ? 150 : 250)
                }
            }
            .frame(width:max(0,viewport.size.width-32),alignment:.leading)
            .padding(16)
            }
            }
            .background(MarketPalette.background.ignoresSafeArea())
            .scrollDismissesKeyboard(.immediately)
            .onSubmit { dismissInput() }
            .navigationTitle("编辑公式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement:.keyboard) {
                    Spacer()
                    Button("完成") { dismissInput() }.fontWeight(.semibold)
                }
                if !inPageStack {
                    ToolbarItem(placement:.cancellationAction) { Button("取消") { dismissInput(); dismiss() } }
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存") {
                        dismissInput()
                        validate(save:true)
                    }
                    .disabled(checking || draft.source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of:draft.compilationIdentity) { _,_ in result = nil; errorRange = nil; showPreview = false }
            .onChange(of:draft.source) { _,_ in metadata=nil;draft.parameters=nil }
            .onChange(of:draft.displayPlacement) { _,_ in showPreview=false;previewModel=nil }
        }
    }

    private func colorToken(_ hex:String) -> String { "#"+hex }

    private func parameterBinding(_ input: PinePlotFrame.Metadata.Input) -> Binding<String> {
        func existing() -> [String:Any] {
            guard let raw=draft.parameters, let data=raw.data(using:.utf8) else { return [:] }
            return (try? JSONSerialization.jsonObject(with:data) as? [String:Any]) ?? [:]
        }
        return Binding(get:{
            if let value=existing()[input.id] { return String(describing:value) }
            if let value=input.defval?.bool { return value ? "true" : "false" }
            if let value=input.defval?.number { return String(value) }
            return input.defval?.text ?? ""
        },set:{ text in
            var inputs=existing()
            switch input.type {
            case "int","time": inputs[input.id]=Int(text) as Any? ?? text
            case "float","price": inputs[input.id]=Double(text) as Any? ?? text
            case "bool": inputs[input.id]=Bool(text.lowercased()) as Any? ?? text
            default: inputs[input.id]=text
            }
            if let data=try? JSONSerialization.data(withJSONObject:inputs,options:.sortedKeys) {
                draft.parameters=String(decoding:data,as:UTF8.self)
            }
        })
    }
    private func runCommand(_ value:String) { command=value;commandID += 1 }
    private func findNext() {
        guard !query.isEmpty else { return }
        let source=draft.source as NSString
        let start=min(NSMaxRange(selection),source.length)
        var found=source.range(of:query,options:.caseInsensitive,range:NSRange(location:start,length:source.length-start))
        if found.location == NSNotFound { found=source.range(of:query,options:.caseInsensitive) }
        if found.location != NSNotFound { selection=found;insertion += 1 }
    }

    private func swatch(_ hex:String) -> Color {
        let n = UInt32(hex,radix:16) ?? 0
        return Color(red:Double((n >> 16)&255)/255,green:Double((n >> 8)&255)/255,blue:Double(n&255)/255)
    }

    private func insert(_ value:String) {
        let source = draft.source as NSString
        let start = min(selection.location,source.length)
        let length = min(selection.length,source.length-start)
        draft.source = source.replacingCharacters(in:NSRange(location:start,length:length),with:value)
        selection = NSRange(location:start+value.utf16.count,length:0)
        insertion += 1
        showColors = false
    }

    private func dismissInput() {
        focusedField = nil
        IndicatorKeyboard.dismiss()
    }

    private func validate(save:Bool=false,preview:Bool=false) {
        guard !checking else { return }
        guard let market, !market.bars.isEmpty else {
            passed=false; result="请从有真实K线的合约页进入，检查或预览此指标。"; return
        }
        let formula=draft
        checking=true
        Task { @MainActor in
            defer { checking=false }
            do {
                let request=try market.request(for:formula)
                let frame=try await PineFormulaRuntime.shared.evaluate(request)
                guard draft.compilationIdentity==formula.compilationIdentity else { return }
                guard let info=frame.metadata else { throw PineRuntimeFailure(message:"无法读取指标声明") }
                metadata=info
                if draft.displayPlacement == nil { draft.overlay=info.overlay }
                let placement=draft.resolvedPlacement
                if draft.name=="自定义指标" || draft.name.isEmpty { draft.name=info.title }
                passed=true; result="检查通过 · "+info.title
                if preview {
                    let axis=Dictionary(uniqueKeysWithValues:request.bars.enumerated().map { ($0.element.openTime,Date(timeIntervalSince1970:Double($0.offset * market.period))) })
                    let output=await Task.detached {
                        PineTradingChartAdapter.output(frame:frame,bars:request.bars,axis:axis,participatesInAutoscale:placement.participatesInAutoscale)
                    }.value
                    guard draft.compilationIdentity==formula.compilationIdentity else { return }
                    let chart=TradingChartModel(style:.candles,configuration:TradingChartConfiguration())
                    let interval=ChartInterval(seconds:Double(market.period))
                    let candles=request.bars.compactMap { bar -> Candle? in
                        guard let time=axis[bar.openTime] else { return nil }
                        return Candle(time:time,open:bar.open,high:bar.high,low:bar.low,close:bar.close,volume:bar.volume)
                    }
                    chart.setSeries(ChartSeries(candles:candles,interval:interval))
                    chart.indicators=[PinePrecomputedTradingIndicator(id:formula.id.uuidString,displayName:draft.name,placement:placement.isOverlay ? .overlay:.pane,output:output)]
                    previewModel=chart;showPreview=true
                    if let warning=output.statusText {result=warning}
                }
                if save {
                    draft.selectPlacement(draft.resolvedPlacement)
                    draft.pine=true
                    onSave(draft)
                    if let onExit {onExit()} else {dismiss()}
                }
            } catch {
                if draft.compilationIdentity==formula.compilationIdentity {passed=false;result=error.localizedDescription}
            }
        }
    }

}

private struct NativeFormulaTextView: UIViewRepresentable {
    @Binding var text: String
    let errorRange: NSRange?
    let jump: Int
    @Binding var selection: NSRange
    let insertion: Int
    let command:String
    let commandID:Int
    @Binding var contentHeight: CGFloat
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let view = FormulaGutterTextView()
        view.isScrollEnabled = false
        view.textContainer.widthTracksTextView = true
        view.textContainer.heightTracksTextView = false
        view.textContainer.lineBreakMode = .byCharWrapping
        view.setContentHuggingPriority(.defaultLow,for:.horizontal)
        view.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        view.alwaysBounceHorizontal = false
        view.showsHorizontalScrollIndicator = false
        view.textContainerInset.left=35
        view.backgroundColor = .clear
        view.font = .monospacedSystemFont(ofSize:13,weight:.regular)
        view.textColor = .label
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.delegate = context.coordinator
        view.accessibilityLabel = "公式源码"
        view.text = text
        view.onHeightChanged = { height in context.coordinator.reportHeight(height) }
        return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let height = uiView.sizeThatFits(CGSize(width:width,height:CGFloat.greatestFiniteMagnitude)).height
        return CGSize(width:width,height:max(320,ceil(height)))
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.markedTextRange != nil { return }
        if view.text != text { view.text = text }
        if context.coordinator.lastInsertion != insertion {
            context.coordinator.lastInsertion = insertion
            if NSMaxRange(selection) <= view.textStorage.length { view.selectedRange = selection; view.scrollRangeToVisible(selection) }
        }
        context.coordinator.paint(view)
        if let gutter=view as? FormulaGutterTextView { gutter.errorRange=errorRange; gutter.setNeedsDisplay() }
        if context.coordinator.lastCommand != commandID {
            context.coordinator.lastCommand=commandID
            if command=="undo" { view.undoManager?.undo() } else if command=="redo" { view.undoManager?.redo() }
        }
        if context.coordinator.lastJump != jump {
            context.coordinator.lastJump = jump
            if let range = errorRange, NSMaxRange(range) <= view.textStorage.length {
                view.scrollRangeToVisible(range)
            }
        }
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: NativeFormulaTextView
        var lastJump = 0
        var lastInsertion = 0
        var lastCommand = 0
        func reportHeight(_ height:CGFloat) {
            guard height.isFinite, height > 0 else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, abs(self.parent.contentHeight-height)>1 else { return }
                self.parent.contentHeight=height
            }
        }
        var paintedText: String?
        var paintedRange: NSRange?
        init(_ parent: NativeFormulaTextView) { self.parent = parent }
        func textViewDidChangeSelection(_ view:UITextView) {
            guard view.markedTextRange == nil else { return }
            let range = view.selectedRange
            if parent.selection != range { parent.selection = range }
        }
        func textViewDidChange(_ view: UITextView) {
            guard view.markedTextRange == nil else { return }
            parent.text = view.text ?? ""
            paint(view,editing:true)
            view.setNeedsDisplay()
        }
        func paint(_ view: UITextView,editing:Bool = false) {
            let source = view.text ?? ""
            let range = editing ? nil : parent.errorRange
            guard paintedText != source || paintedRange != range else { return }
            paintedText = source; paintedRange = range
            let storage = view.textStorage
            let full = NSRange(location:0,length:storage.length)
            guard full.length > 0 else { return }
            storage.beginEditing()
            storage.setAttributes([.font:UIFont.monospacedSystemFont(ofSize:13,weight:.regular),.foregroundColor:UIColor.label],range:full)
            let rules: [(String,UIColor)] = [
                (#"\b[A-Za-z_][A-Za-z_0-9]*(?=\s*\()"#,.systemTeal),
                (#"\b(?:COLOR[A-Za-z0-9]+|LINETHICK[0-9]+|FONTSIZE[0-9]+|DOT|DASHLINE|NODRAW)\b"#,.systemPurple),
                (#"\b[0-9]+(?:\.[0-9]+)?\b"#,.systemOrange),
                (#"'[^'\n]*'|"[^"\n]*""#,.systemYellow),
                (#"//[^\n]*|\{[^}]*\}"#,.secondaryLabel)
            ]
            for (pattern,color) in rules {
                guard let regex = try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive]) else { continue }
                for match in regex.matches(in:source,range:full) {
                    storage.addAttribute(.foregroundColor,value:color,range:match.range)
                }
            }
            if let range, range.location <= full.length, NSMaxRange(range) <= full.length {
                let visible = range.length == 0 && range.location > 0 ? NSRange(location:range.location-1,length:1) : range
                if visible.length > 0 {
                    storage.addAttributes([.foregroundColor:UIColor.systemRed,.underlineColor:UIColor.systemRed,.underlineStyle:NSUnderlineStyle.single.rawValue,.backgroundColor:UIColor.systemRed.withAlphaComponent(0.12)],range:visible)
                }
            }
            storage.endEditing()
            view.typingAttributes = [.font:UIFont.monospacedSystemFont(ofSize:13,weight:.regular),.foregroundColor:UIColor.label]
        }
    }
}

private final class FormulaGutterTextView: UITextView {
    var errorRange:NSRange?
    var onHeightChanged: ((CGFloat)->Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let height = ceil(sizeThatFits(CGSize(width:bounds.width,height:CGFloat.greatestFiniteMagnitude)).height)
        onHeightChanged?(height)
    }
    override func draw(_ rect:CGRect) {
        super.draw(rect)
        let source=(text ?? "") as NSString
        let font=UIFont.monospacedSystemFont(ofSize:11,weight:.regular)
        let manager=layoutManager
        manager.ensureLayout(for:textContainer)
        var line=1, offset=0
        repeat {
            let range=source.lineRange(for:NSRange(location:offset,length:0))
            let glyph=manager.glyphIndexForCharacter(at:min(offset,max(0,source.length-1)))
            let y:CGFloat
            if manager.numberOfGlyphs>0, glyph<manager.numberOfGlyphs {
                y=manager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil).minY+textContainerInset.top
            } else { y=textContainerInset.top }
            let bad=errorRange.map { NSIntersectionRange($0,range).length>0 || ($0.length==0 && NSLocationInRange($0.location,range)) } ?? false
            let attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:bad ? UIColor.systemRed : UIColor.secondaryLabel]
            let label="\(line)" as NSString
            label.draw(at:CGPoint(x: max(2,29-label.size(withAttributes:attributes).width),y:y+2),withAttributes:attributes)
            if NSMaxRange(range)<=offset || NSMaxRange(range)>=source.length { break }
            offset=NSMaxRange(range);line += 1
        } while offset<source.length
    }
}
