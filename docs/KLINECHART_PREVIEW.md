# 2026-12-14 用户决定：Vela + KLineChart

生产目标 Vela（默认）+ KLineChart 10.1.1（验收后切换第二引擎）。Lightweight Charts 冻结在 rebuild/lightweight-preview @ 21a0ed89be95c3ef854ef58e7993cf6206926ca4，保留全部代码，不继续开发；旧原生候选也保留历史。独立分支 rebuild/klinechart-preview 基准 0de8e52a0d2134a498806513996e0116fc67c221，不改变当前 IPA 构建或生产部署。

- 官方 setDataLoader / subscribeBar / unsubscribeBar；只转字段与时间单位。原生指标/画线/交互由组件负责。PineTS 0.14.0 计算原始 BRT，不重写指标，不修改上游。
- 首批实验仅验证真实包、K线初始化、末根与新根、BRT 原始脚本执行、原生曲线和截图。测试行情为合成固定样本，不代表实盘。渐变、标签、蜡烛、表格、动态颜色、历史分页及移动端完整验收仍待完成，不能当作生产候选通过。
- 不恢复旧 KLineChart 候选或绕过原生产门禁。生产接入须显式调整引擎允许清单，且通过完整回归。禁止未经授权增设缓存、调度或交易规则。
