// Original Pine source, embedded as text to preserve the existing IPA resource gate.
// Vela/PineTS owns indicator calculation; no Swift indicator engine.
enum ExternalQuoteStudies {
    static let brt = #"""
// This work is licensed under CC BY-SA 4.0
// https://creativecommons.org/licenses/by-sa/4.0/
// © Uptrick
// Modified: BRT — independent regime dashboard colors
//@version=6
indicator("BRT", shorttitle="BRT", overlay=true, behind_chart=false, max_labels_count=500)

// ===== 贝叶斯引擎 =====
src = input.source(close, "数据源")
volLen = input.int(16, "波动周期", minval=5)
structureLen = input.int(8, "结构周期", minval=3)
transition = input.float(0.035, "状态转换率", minval=0.001, maxval=0.1, step=0.001)
drift = input.float(0.40, "方向漂移", minval=0.05, maxval=1.0, step=0.05)
clip = input.float(3.0, "异常值限制", minval=1.0, step=0.5)
confidence = input.float(0.75, "趋势确认阈值", minval=0.51, maxval=0.99, step=0.01)
structureThreshold = input.float(0.40, "结构确认阈值", minval=0.0, step=0.05)
confirmBars = input.int(1, "确认K线数量", minval=1)
allowNeutralExit = input.bool(false, "概率回归50%时退出趋势(转中性)")

// ===== 通道参数 =====
visualLen = input.int(13, "基线周期", minval=1)
atrLength = input.int(14, "ATR周期", minval=1)
upperMult = input.float(1.5, "上轨倍数", minval=0.1)
lowerMult = input.float(1.5, "下轨倍数", minval=0.1)
outerBandSmooth = input.int(5, "通道平滑", minval=1)
outerTransparency = input.int(70, "外侧透明度", minval=0, maxval=100)
innerTransparency = input.int(100, "内侧透明度", minval=0, maxval=100)

// ===== 显示设置 =====
showSignals = input.bool(true, "显示趋势信号")
showBandBreak = input.bool(true, "显示通道破位警示 (×)")
showTable = input.bool(true, "显示信息面板")
tablePosInput = input.string("左下", "面板位置", options=["左下", "右下", "右上", "左上"])
signalDistance = input.float(0.25, "标签距离", minval=0.05, step=0.05)
bullColor = input.color(#FF4D4F, "多头颜色")
bearColor = input.color(#00C087, "空头颜色")
neutralColor = input.color(#80828B, "中性颜色")

// ===== 贝叶斯概率（收盘确认） =====
logPrice = src > 0 ? math.log(src) : na
ret = ta.change(logPrice)
variance = ta.ema(ret * ret, volLen)
sigma = math.sqrt(math.max(nz(variance[1], variance), 1e-12))
z = math.max(-clip, math.min(clip, ret / sigma))

var float bullProb = 0.5

if barstate.isconfirmed and not na(z)
    prior = transition + (1.0 - 2.0 * transition) * bullProb
    likelihood = math.exp(2.0 * drift * z)
    numerator = prior * likelihood
    bullProb := math.max(0.000001, math.min(0.999999, numerator / (numerator + 1.0 - prior)))

bearProb = 1.0 - bullProb

// ===== 价格结构（收盘确认） =====
displacement = logPrice - logPrice[structureLen]
realizedVolatility = math.sqrt(math.sum(ret * ret, structureLen))
rawStructure = displacement / math.max(realizedVolatility, 1e-10)

var float structure = na

if barstate.isconfirmed
    structure := rawStructure

ready = bar_index >= math.max(volLen, structureLen) and not na(structure) and not na(z)

bullCondition = ready and bullProb >= confidence and structure >= structureThreshold
bearCondition = ready and bearProb >= confidence and structure <= -structureThreshold

// ===== 趋势状态机 =====
var int trend = 0
var int bullCount = 0
var int bearCount = 0

bool newLong = false
bool newShort = false

if barstate.isconfirmed
    bullCount := bullCondition ? math.min(bullCount + 1, confirmBars) : 0
    bearCount := bearCondition ? math.min(bearCount + 1, confirmBars) : 0

    if bullCount >= confirmBars and trend != 1
        trend := 1
        newLong := true
    else if bearCount >= confirmBars and trend != -1
        trend := -1
        newShort := true
    else if allowNeutralExit
        if (trend == 1 and bullProb < 0.50) or (trend == -1 and bearProb < 0.50)
            trend := 0

bullish = trend == 1
bearish = trend == -1

trendColor = bullish ? bullColor : bearish ? bearColor : neutralColor

// ===== 趋势通道（实时变化） =====
basis = math.exp(ta.ema(logPrice, visualLen))
safeATR = math.max(ta.atr(atrLength), syminfo.mintick)

smoothUpper = ta.ema(basis + safeATR * upperMult, outerBandSmooth)
smoothLower = ta.ema(basis - safeATR * lowerMult, outerBandSmooth)

upperBand = math.max(smoothUpper, basis + syminfo.mintick)
lowerBand = math.min(smoothLower, basis - syminfo.mintick)

plot(basis, "趋势基线", color=trendColor, linewidth=2)

pUpper = plot(bearish ? upperBand : na, "空头上轨", color=color.new(bearColor, 40), style=plot.style_linebr)

pLower = plot(bullish ? lowerBand : na, "多头下轨", color=color.new(bullColor, 40), style=plot.style_linebr)

pBear = plot(bearish ? basis : na, "空头填充基线", display=display.none, editable=false)

pBull = plot(bullish ? basis : na, "多头填充基线", display=display.none, editable=false)

fill(pUpper, pBear, bearish ? upperBand : na, bearish ? basis : na, color.new(bearColor, outerTransparency), color.new(bearColor, innerTransparency), fillgaps=false)

fill(pBull, pLower, bullish ? basis : na, bullish ? lowerBand : na, color.new(bullColor, innerTransparency), color.new(bullColor, outerTransparency), fillgaps=false)

// ===== 通道破位检测 =====
crossUnderLower = ta.crossunder(close, lowerBand)
crossOverUpper = ta.crossover(close, upperBand)

bullBreak = barstate.isconfirmed and bullish and not newLong and crossUnderLower
bearBreak = barstate.isconfirmed and bearish and not newShort and crossOverUpper

plotchar(showBandBreak and bullBreak ? lowerBand - safeATR * 0.15 : na, title="多头下轨破位", char="×", location=location.absolute, color=bullColor, size=size.tiny)

plotchar(showBandBreak and bearBreak ? upperBand + safeATR * 0.15 : na, title="空头上轨突破", char="×", location=location.absolute, color=bearColor, size=size.tiny)

// ===== 极简多空标签 =====
signalGap = math.max(nz(safeATR, high - low) * signalDistance, syminfo.mintick)

if showSignals and newLong
    label.new(bar_index, low - signalGap, "多", style=label.style_label_up, color=bullColor, textcolor=color.white, size=size.tiny)

if showSignals and newShort
    label.new(bar_index, high + signalGap, "空", style=label.style_label_down, color=bearColor, textcolor=color.white, size=size.tiny)

// ===== 信息面板：趋势状态 =====
string panelState = "中性 · 观望"

if bullish
    if bullCondition
        panelState := "多头 · 强势"
    else if bullProb >= 0.50 and structure >= 0
        panelState := "多头 · 弱势"
    else
        panelState := "多头 · 承压"
else if bearish
    if bearCondition
        panelState := "空头 · 强势"
    else if bearProb >= 0.50 and structure <= 0
        panelState := "空头 · 弱势"
    else
        panelState := "空头 · 承压"

stateColor = trendColor

// ===== 信息面板：概率独立配色 =====
probBull = bullProb >= bearProb
probName = probBull ? "多头概率" : "空头概率"
probValue = math.max(bullProb, bearProb)

// 55%以内为中性色，仅影响显示
probColor = probValue <= 0.55 ? neutralColor : probBull ? bullColor : bearColor

// ===== 信息面板：结构方向与强度 =====
absStructure = math.abs(structure)

structDir = structure > 0 ? "多头" : structure < 0 ? "空头" : "中性"

structGrade = absStructure < 0.40 ? "很弱" :
              absStructure < 0.80 ? "弱" :
              absStructure < 1.20 ? "一般" :
              absStructure < 1.80 ? "强" : "很强"

structureText = na(structure) ? "—" : structDir + " · " + structGrade

// 结构颜色独立于趋势及概率
structColor = na(structure) ? neutralColor : structure > 0 ? bullColor : structure < 0 ? bearColor : neutralColor

// ===== 信息面板位置 =====
tablePos = switch tablePosInput
    "左下" => position.bottom_left
    "右下" => position.bottom_right
    "右上" => position.top_right
    => position.top_left

var table panel = table.new(tablePos, 2, 3, bgcolor=color.new(color.black, 100), frame_width=0, border_width=0)

// ===== 三行独立配色 =====
f_row(int row, string name, string value, color rowColor) =>
    table.cell(panel, 0, row, name, bgcolor=row == 0 ? color.white : rowColor, text_color=row == 0 ? #222222 : color.white, text_size=size.small, text_halign=text.align_left)
    table.cell(panel, 1, row, value, bgcolor=color.new(rowColor, 18), text_color=color.white, text_size=size.small, text_halign=text.align_right)

if barstate.islast
    table.clear(panel, 0, 0, 1, 2)
    if showTable
        f_row(0, "趋势状态", panelState, stateColor)
        f_row(1, probName, str.tostring(probValue * 100, "0.0") + "%", probColor)
        f_row(2, "价格结构", structureText, structColor)

// ===== 趋势提醒 =====
alertcondition(newLong, "BRT 多", "{{ticker}} ({{interval}}) BRT 转为多头")

alertcondition(newShort, "BRT 空", "{{ticker}} ({{interval}}) BRT 转为空头")

alertcondition(newLong or newShort, "BRT 趋势切换", "{{ticker}} ({{interval}}) BRT 趋势方向切换")

alertcondition(bullBreak or bearBreak, "BRT 通道破位", "{{ticker}} ({{interval}}) BRT 价格突破趋势通道外轨")
"""# + "\n"
    static let macd = #"""
//@version=6
indicator("MACD 流焰", overlay=false)

// ===== 参数 =====
fast          = input.int(12, "快线", minval=1)
slow          = input.int(26, "慢线", minval=1)
signal        = input.int(9,  "信号线", minval=1)

showDiv       = input.bool(true, "顶底背离")
divZeroFilter = input.bool(true, "背离仅在零轴有效区触发 (DIF过滤)")
showSun       = input.bool(true, "日月信号")
showWave      = input.bool(true, "红二波")
waveRetrace   = input.float(0.35, "红二波最大回踩比例", minval=0.05, maxval=0.95, step=0.05)
waveBounce    = input.float(0.05, "红二波最小反弹增量", minval=0.01, maxval=0.50, step=0.01)
showGlow      = input.bool(true, "火焰柔光")
showBars      = input.bool(true, "火焰纹理")

// ===== MACD 计算 =====
dif  = ta.ema(close, fast) - ta.ema(close, slow)
dea  = ta.ema(dif, signal)
macd = (dif - dea) * 2

fire = macd > 0
ice  = macd < 0

// ===== 冰火配色 (外观冻结) =====
fireEdge = #FFAE45
fireBody = #FF4318
fireRoot = #A80020

iceEdge  = #65EFFF
iceBody  = #008CFF
iceRoot  = #142BD0

// ===== 渐变锚点与填充 =====
pZero = plot(0, "ZERO", color=color.new(#808080, 75), linewidth=1, display=display.pane)
pFire = plot(fire ? macd : 0, "F", color=color.new(fireBody, 100), display=display.none)
pIce  = plot(ice  ? macd : 0, "I", color=color.new(iceBody, 100),  display=display.none)

fill(pFire, pZero, math.max(macd, 0), 0, color.new(fireBody, 25), color.new(fireRoot, 100), title="Fire")
fill(pZero, pIce,  0, math.min(macd, 0), color.new(iceRoot, 100), color.new(iceBody, 25),   title="Ice")

// ===== 纹理、柔光与轮廓 =====
plot(showBars ? macd : na, "Texture", color=fire ? color.new(#FF6633, 76) : color.new(#33BBFF, 76), style=plot.style_histogram, linewidth=1, display=display.pane)
plot(showGlow ? macd : na, "Glow1",   color=fire ? color.new(fireBody, 93) : color.new(iceBody, 93), linewidth=7, display=display.pane)
plot(showGlow ? macd : na, "Glow2",   color=fire ? color.new(fireEdge, 84) : color.new(iceEdge, 84), linewidth=4, display=display.pane)
plot(macd, "MACD", color=fire ? fireEdge : iceEdge, linewidth=1)

// ===== DIF & DEA =====
plot(dif, "DIF", color=#FF9D22, linewidth=1)
plot(dea, "DEA", color=#22CFFF, linewidth=1)

// ===== 金叉死叉 (仅收盘确认) =====
jc = ta.crossover(dif, dea) and barstate.isconfirmed
sc = ta.crossunder(dif, dea) and barstate.isconfirmed

// ===== 波段极值追踪 (严格隔离交叉边界) =====
var float runH  = na
var float runL  = na
var float runMH = na
var float runML = na

var float lastH  = na
var float lastMH = na
var float lastL  = na
var float lastML = na
var bool  seenJC = false
var bool  seenSC = false

// 死叉确认：归档上一波红柱极值 (runH[1] / runMH[1])，并开启新空头波段
float prevWaveH  = nz(runH[1], high)
float prevWaveMH = nz(runMH[1], macd)
float prevWaveL  = nz(runL[1], low)
float prevWaveML = nz(runML[1], macd)

// ===== 顶底背离 (DIF 零轴过滤 + 严格波段隔离) =====
topZoneOk = not divZeroFilter or (dif > 0)
botZoneOk = not divZeroFilter or (dif < 0)

topDiv = sc and seenJC and not na(lastH) and prevWaveH > lastH and prevWaveMH < lastMH and topZoneOk
botDiv = jc and seenSC and not na(lastL) and prevWaveL < lastL and prevWaveML > lastML and botZoneOk

if sc
    if seenJC
        lastH  := prevWaveH
        lastMH := prevWaveMH
    runL  := low
    runML := macd
    seenSC := true
else
    runL  := math.min(nz(runL[1], low), low)
    runML := math.min(nz(runML[1], macd), macd)

if jc
    if seenSC
        lastL  := prevWaveL
        lastML := prevWaveML
    runH  := high
    runMH := macd
    seenJC := true
else
    runH  := math.max(nz(runH[1], high), high)
    runMH := math.max(nz(runMH[1], macd), macd)

plotshape(showDiv and topDiv ? dif : na, title="顶背离", style=shape.labeldown, location=location.absolute, color=#164C35, text="顶背离", textcolor=#66FFAA, size=size.tiny)
plotshape(showDiv and botDiv ? dif : na, title="底背离", style=shape.labelup,   location=location.absolute, color=#662233, text="底背离", textcolor=#FF8888, size=size.tiny)

// ===== 多空排列 (日月信号 - 实时显示) =====
bull = dif > dif[1] and dea > dea[1] and dif > dea and macd > macd[1] and dea > 0
bear = dif < dif[1] and dea < dea[1] and dif < dea and macd < macd[1] and dea < 0

plotchar(showSun and bull ? dif : na, title="多头排列", char="☼", location=location.absolute, color=#FFD54A, size=size.tiny)
plotchar(showSun and bear ? dif : na, title="空头排列", char="☾", location=location.absolute, color=#88DDFF, size=size.tiny)

// ===== 红二波 (本轮红柱波段峰值自适应 + 收盘确认) =====
macScale = nz(runMH[1], macd)
redWave = barstate.isconfirmed and
          macd[3] > macd[2] and
          macd[2] > macd[1] and
          macd > macd[1] and
          macd[1] > 0 and
          macScale > 0 and
          macd[1] <= macScale * waveRetrace and
          (macd - macd[1]) >= macScale * waveBounce

plotshape(showWave and redWave ? dif : na, title="红二波", style=shape.labelup, location=location.absolute, color=#805000, text="红二波", textcolor=#FFE066, size=size.tiny)

// ===== 标准 RSI & CCI (仅数据窗口显示) =====
rsiValue = ta.rsi(close, 14)

tp       = hlc3
tpMA     = ta.sma(tp, 21)
md       = ta.dev(tp, 21)
cciValue = md != 0 ? (tp - tpMA) / (0.015 * md) : na

plot(rsiValue, "RSI", color=#FF5555, display=display.data_window)
plot(cciValue, "CCI", color=#55DD88, display=display.data_window)

// ===== 收盘确认警报 =====
alertcondition(jc,      title="MACD 金叉 (收盘确认)", message="{{ticker}} ({{interval}}) 确认 MACD 金叉")
alertcondition(sc,      title="MACD 死叉 (收盘确认)", message="{{ticker}} ({{interval}}) 确认 MACD 死叉")
alertcondition(topDiv,  title="MACD 顶背离 (收盘确认)", message="{{ticker}} ({{interval}}) 确认 MACD 顶背离")
alertcondition(botDiv,  title="MACD 底背离 (收盘确认)", message="{{ticker}} ({{interval}}) 确认 MACD 底背离")
alertcondition(redWave, title="MACD 红二波 (收盘确认)", message="{{ticker}} ({{interval}}) 确认 MACD 红二波启动")
"""# + "\n"
}
