# 四平台公式兼容迁移（test 当前基准，阶段1）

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
