# 2026-12-14 用户决定：Vela + KLineChart

生产目标 Vela（默认）+ KLineChart 10.1.1（验收后切换第二引擎）。Lightweight Charts 冻结在 rebuild/lightweight-preview @ 21a0ed89be95c3ef854ef58e7993cf6206926ca4，保留全部代码，不继续开发；旧原生候选也保留历史。独立分支 rebuild/klinechart-preview 基准 0de8e52a0d2134a498806513996e0116fc67c221，不改变当前 IPA 构建或生产部署。

- 官方 setDataLoader / subscribeBar / unsubscribeBar；只转字段与时间单位。原生指标/画线/交互由组件负责。PineTS 0.14.0 计算原始 BRT，不重写指标，不修改上游。
- 首批实验仅验证真实包、K线初始化、末根与新根、BRT 原始脚本执行、原生曲线和截图。测试行情为合成固定样本，不代表实盘。渐变、标签、蜡烛、表格、动态颜色、历史分页及移动端完整验收仍待完成，不能当作生产候选通过。
- 不恢复旧 KLineChart 候选或绕过原生产门禁。生产接入须显式调整引擎允许清单，且通过完整回归。禁止未经授权增设缓存、调度或交易规则。

## 首轮和第二轮失败记录

- 49311814289：ubuntu-latest 已切换 Ubuntu 26.04，Playwright 1.56.1 不支持；219d1a5042a2b23b0503fe76ef75a1421e66ac2a 锁定 Ubuntu 24.04；架构 CI 49312229692 成功。
- 49312229750：Chromium/WebKit 安装、PineTS SHA256 校验均成功；测试在加载 KLineChart 旧 UMD 路径时 ENOENT，未执行图表/BRT。按官方 10.1.1 package.json 的 unpkg 字段解析浏览器入口，显式断言包版本并输出页面错误。没有改指标、图表内核或业务逻辑；第三轮结果待核验。

## 第三轮通过与视觉试验

49312644232 已通过 Chromium、WebKit、真实 PineTS 原始 BRT 执行及原生同根/新根更新；截图 artifact 16764292028。第三轮断言没有证明曲线实际呈现。依据锁定 v10.1.1 IndicatorView 源码，修正按原生 dataIndex 返回指标数组，使用原生 figure 样式及官方 draw 回调将真实填充/信号映射到轴坐标。新增非空原生指标行和可见渐变实绘断言。原始 BRT 未改，颜色来自原脚本（不是任意覆盖为红蓝）。标签和TP实现待验证，动态蜡烛/表格/历史分页/实时数值一致性仍未验收。无生产改动。
