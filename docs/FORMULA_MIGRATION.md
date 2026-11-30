# 历史档案：四平台公式兼容迁移（已终止）

**本文件以下各阶段仅为旧设计的历史记录，不是当前使用说明。** 重建分支已改为 Lua 5.4.9 + TA-Lib；四平台兼容和旧 Swift 解释器不再提供。当前运行入口、限制与交接请见 [REBUILD_HANDOFF.md](REBUILD_HANDOFF.md)。


历史参考：69fd67c5b706b8b619044827692b621bd0d8bffe（只读取，不修改）。其 docs/FORMULA_COMPATIBILITY.md、公共样本结果与函数实现属于旧基准，不能计为当前版本验收。当前引擎有旧版缺少的递归求值、错误位置、暖机估算、点线、确认线段与稳定总体标准差，禁止整文件回退。

| 模块 | 本轮处置 |
|---|---|
| SQRT、POW、EXP、LN、LOG、SIGN、FLOOR、CEILING、INTPART、SIN、COS、TAN | 增量移植纯数值求值函数 |
| BETWEEN | 含边界，允许端点反向；不改变既有 RANGE |
| STD、STDP、VAR、VARP | 原生 STD 为总体标准差；需先建立显式平台语义，禁止用旧方差算法替换 |
| EMA、SMA、HHV、LLV、SUM、COUNT | 预热、动态窗口、缺值语义需分平台核对 |
| 颜色、STICKLINE、STICK、DRAWNUMBER | 独立绘图映射，保留现有渲染及原生样式 |
| 平台选择、参数表、保存、执行、策略回测 | 尚未迁移；必须统一程序构造路径 |
| 未来函数、外部数据、交易指令 | 不支持；保持沙盒 |

参考：通达信官方函数表 https://help.tdx.com.cn/gspt/docs/markdown/redword/functionlist.html （数学函数和 BETWEEN 本轮重新核对）。同花顺期货通完整函数规范未取得；文华和期货通语义尚未重新核对。数学函数单元测试使用独立常数期望与缺值、溢出、非法定义域、参数数目及历史前缀检查，不等同终端导出逐根对拍。阶段1尚未提供四平台选择入口。

## 阶段2：显式编译平台与固定窗口统计（未接入UI）

- 阶段1构建失败：新增测试用 H 覆盖保留的 HIGH 别名；修正测试变量名（数学和定义域两处），不放宽检查。
- FormulaProgram(source, platform:) 默认 native；原生 STD 保留总体分母及原双栈中心矩算法。TDX STD/VAR 样本分母，STDP/VARP 总体分母；仅固定正整数窗口，未实现官方支持的变量 N。窗口未满、缺值或样本 N=1 返回 nil。
- 文华固定 EMA 按可用根数预热，复核 WH8 手册示例 6、7、8、9 -> 8；变量周期、SMA、其他窗口及缺值端行为未完整验证。文华统计函数未取得足够定义证据，暂拒绝；期货通统计同样拒绝。导入编译器仅允许阶段性已迁移函数，拒绝未验证调用，尚未提供完整导入能力。禁止将此阶段开放给普通用户；后续统一定义、编辑、预览、图表、回测构造入口。
- 官方资料：https://help.tdx.com.cn/gspt/docs/markdown/redword/functionlist.html 和 https://www.wenhua.com.cn/guide/wh8/view7_2.html 。尚无终端逐根导出。

## 阶段3：文华动态窗口及序列函数（未接入UI）

- WH8 官方金融统计/逻辑判断文档重新核对：HHV/LLV/HV/LV/SUM/COUNT 支持变量周期 N、N=0 全部有效历史及不足窗口；HV/LV 不含当前根。MA 要求满窗，N=0 返回空；EVERY/EXIST 窗口不足或 N 缺值返回0。BARSLASTCOUNT 连续非零，BARSSINCE 首次成立以来距离。接入经核对的 BETWEEN、IFELSE、CROSS/CROSSUP/CROSSDOWN、BARSLAST、FILTER 既有实现。
- 极值复用当前稀疏表；变量总和/计数/平均/逻辑窗口复用前缀思想，O(n)；不合成缺失值。内部缺值窗口返回 nil（平台原终端缺值处理未完整对拍）；0周期从首个有效输入开始，暖机估算请求现有上限而非无限历史。周期动态值非法返回 nil，逻辑函数不足/空周期按文档返回0。SMA 权重在短窗口时的终端细节、动态 EMA、HHVBARS/LLVBARS（文档当前根示例矛盾）、文华统计、绘图与全链路仍待验证，不放行未实现部分。
- 官方参考 https://www.wenhua.com.cn/guide/wh8/view7_2.html 、https://www.wenhua.com.cn/guide/wh8/view7_4.html 。新增固定/变量/零窗口、历史前缀、缺值、非单调极值、原生满窗回归测试；未获得原终端数据。

## 阶段4：绘图颜色及柱线参数迁移（未接入UI）

- 上一阶段 CI 失败原因为新增测试局部变量 gaps 重复声明，修复命名 whGapOutputs，不删除断言。
- 原生 COLOR 命名色及 RGB 十六进制保持原样；通达信 COLOR 六位按 BGR 转换（官方 RGB 说明和教材佐证），期货通沿用历史分支 BGR 及柱线0～10 约定（公开样例支持，未获完整正式规范/终端对拍，属暂定）；文华支持8种命名色及常量 RGB(0～255)，拒绝未验证的六位 COLOR 语法。
- TDX STICKLINE 宽0～4 映射既有0～10，实心0、实线空心1；-1虚线空心和2/3特殊柱明确拒绝。WH STICKLINE 第4参数为颜色，默认映射整柱宽；STICK 第4宽、第5颜色，官方0～9中的0～3映射，超过3的跨柱宽暂拒绝；非零常量空心。实际屏幕宽度是现有渲染器近似，不保证像素等同。DRAWTEXT 复用已有文字模型。文华 NODRAW 保留仅数值输出。DRAWNUMBER、匿名输出、图标库、未来绘图仍未迁移，不改变现有渲染器或原生样式。
- 官方参考 https://help.tdx.com.cn/gspt/docs/markdown/redword/functionlist.html 与 https://www.wenhua.com.cn/guide/wh8/view7_6.html ；BGR 教材 https://www.tup.tsinghua.edu.cn/upload/books/yz/102418-01.pdf （公式编辑器颜色描述）；同花顺公开样例 https://poi.10jqka.com.cn/store/formula/detail/indexid/9540 ，仅股票公式平台，不能替代期货通规范。自动化覆盖色值、柱起止、宽度、实空、文字条件、拒绝未支持样式。未完成真机及终端视觉验证。

## 阶段5：公式来源、参数、运行入口

- FormulaDefinition 可选 platform / parameters，旧 JSON 默认 native；参数独立常量环境，不在正文前拼接代码，保留错误位置。参数表最多1024字节/32项，只接受有限数值，拒绝重复及行情变量冲突。
- 编辑器现有公式来源标签改为四平台选择，外部公式参数行，检查、保存前检查、图表预览及运行统一 definition.program()，编译身份包含平台/参数/正文。切换平台或参数使预览失效，颜色插入根据选择转换；组合指标依然原生。策略中心选择已保存指标时，信号列表、暖机、映射执行统一使用保存的编译上下文；旧原生手写策略路径不变，外部语义变化使旧信号映射失效。新增通达信及期货通 MA/EMA/SMA 等常用函数与基本逻辑子集，期货通语义仍暂定。未开放完整平台函数覆盖；原平台导出逐根验证、真机界面验收、旧 IPA 降级保全仍待完成。
