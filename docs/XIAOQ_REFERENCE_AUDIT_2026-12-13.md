# 早期小Q 1.19.9 与期汇逐项对照（2026-12-13）

## 证据基准

用户要求重新研究小Q并对比。官方历史项目索引 https://shinnytech.github.io/ 将 shinny-futures-ios 列作 DIFF 开源移动终端。原 GitHub 仓库 shinnytech/shinny-futures-ios 当前 REST 404；rongkai878、Aiqerd、tianhm 三份历史副本的 master 实际均为 f43809c8779d39ad92a458cc90713f5d55f44b2b，2019-06-25，提交说明1.19.9。README 明确对应 App Store 快期小Q。GitHub 许可证 GPL-3.0。此处研究设计，不复制 GPL 实现，不声称是当代商业版源码，不尝试旧网关地址。
期汇对照基准：`42b9ba2de466b5a50cf567b9a7649699b9144164`（rebuild/ipad-adaptive）。本轮只研究、记录，不修改运行源码。

## 可定位的对照

| 项目 | 小Q实际证据 | 期汇当前证据 | 结论 |
|---|---|---|---|
| 24行订阅窗口 | [CommonConstants](https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Model/CommonConstants.swift) MAX_SUBSCRIBE_QUOTES=24；[QuoteTableViewController 302–343](https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Controller/QuoteTableViewController.swift#L302-L343) 从首可见行取24项、组合腿另扩展；同列表不重复发送 | [LightMarketView 198–211](https://github.com/huangenxu-prog/Futures/blob/42b9ba2de466b5a50cf567b9a7649699b9144164/App/Views/LightMarketView.swift#L198-L211) 默认首挂载24行并集实际可见行，排序/搜索全候选 | 已直接确认参考原则及数值，保留；不是全局报价上限 |
| 初始200根 | CommonConstants VIEW_WIDTH=200；[BaseChartViewController 92–103](https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Controller/BaseChartViewController.swift#L92-L103) 只请求当前合约/周期 | KlineStartupMerge.initialCount=200 | 已直接确认，保留 |
| 历史扩展 | [KlineViewController 165–173](https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Controller/KlineViewController.swift#L165-L173) 到达左缘且拖动条件满足时 viewWidth+=100 | [bridge.js 260–293](https://github.com/huangenxu-prog/Futures/blob/42b9ba2de466b5a50cf567b9a7649699b9144164/ChartAssets/Vela/bridge.js#L260-L293) Vela setMarket 深度倍增、historyComplete | 同为按需扩展，不是相同算法；不能用旧+100直接替换 Vela 深度目标 |
| 增量绘图 | KlineViewController 189–242 根据 left/right/last_id 更新末根或追加左右数据 | TqSdk ValidatedSerialWindow / SSE 增量 / Vela | 原则一致，继续成熟组件负责；不移植旧 Charts/均线 |
| 生命周期 | [BaseChartViewController 68–88](https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Controller/BaseChartViewController.swift#L68-L88) 可见页订阅通知，离页移除；[KlinePageViewController](https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Controller/KlinePageViewController.swift) lazy 五个周期控制器 | [InstrumentDetailView 93–201](https://github.com/huangenxu-prog/Futures/blob/42b9ba2de466b5a50cf567b9a7649699b9144164/App/Views/InstrumentDetailView.swift#L93-L201) 当前合约及相邻±1 host，按活跃页衔接 | 原则一致，但三页缓存不是小Q原值；测量再调整，暂缓交互整改 |
| 网络 | [MainViewController 28–129](https://github.com/rongkai878/shinny-futures-ios/blob/f43809c8779d39ad92a458cc90713f5d55f44b2b/shinnyfutures/Controller/MainViewController.swift#L28-L129) 行情/交易分别 WebSocket，解析后 peek_message，重连恢复已记订阅；173–195 心跳15秒，超20秒重连 | TqSdk原生DIFF、FastAPI HTTP/SSE、URLSession/EventSource | 传输层不同；不重写DIFF，不照搬心跳或旧地址，不自动重发交易指令 |
| 滚动 | QuoteTableViewController 260–282 和388–419 拖动暂停列表刷新、结束订阅，DeepDiff 更新行 | SwiftUI按需订阅/等值去重 | 可参考原生滚动状态与差异更新，但不新增手势仲裁、刷新节流；需设备测量 |
| 自选900秒周期预热、16批次、48上限 | 本次核查上述早期源文件未找到这些策略证据 | 900仍存在；16/48已删 | 16/48不得恢复；900继续追溯，不能冒称小Q依据 |
| 1200/5000/10000 | 本次未确认小Q常驻或历史总量对应值 | 12-06历史审计说明1200常驻/5000目标；SDK10000 | 期汇/SDK架构决策，不是小Q参数；5000最低目标与客户端10000请求需另审查 |

旧小Q的24指订阅窗口，不是通用硬上限；其200为初始图表请求，旧图表可视最大200与期汇首屏200并非同一约束。旧+100是扩大全量 DIFF 订阅宽度；期汇倍增是 Vela 所需总历史深度，实际请求由Vela分配，两者不可直接按数值优劣排序。

## 后续重点（不含暂缓的交互修复）

1. 900秒预热循环：服务端是否已经常驻订阅且对同集合幂等；重新审查定时重试的必要性和失败/断线语义。
2. 真实历史请求深度：客户端固定请求10000、服务端CHART_DEPTH=5000与Vela实际需求，审查是否过度加载，保留免费SDK真实性与已确认首屏200。
3. 仅活跃页接收行情、相邻页缓存实际资源占用、重复订阅与数据传输、首次完整/后续增量衔接。
4. 继续B01–B08及参数、授权审计；不复制旧GPL代码，不恢复旧引擎、回测、订单账本、16/48等限制。

边界：未完整扫描所有历史源码及Android/网页终端，无法证明某数字在全部版本不存在；尚未证明本次找到的 SHA 就是过去助手实际使用的参考提交；已证实相同实现及24/200。无新源码构建、运行性能测量或部署。交互失败按用户决定暂缓修复、不豁免验收。
