# 期汇 Phase 26：现场验收入口（只读优先）

适用仓库：huangenxu-prog/Futures；唯一候选分支：rebuild/pinets-pilot。

## 1. 已固定的版本

- 服务端候选：`a5f42257a1902e30eb9d5bd595aca88c3fbfeacd`，网关 CI #252（47791771795）通过。
- 客户端逻辑：`9b914fc09c12574ebe9c777b9e7f75fde24cc4ff`，仅模拟器编译 #6（47790063725）通过。
- 只读预检和完整性工具：`edf746f14b8b577f661fb76a5dbc821a487a8af1`，网关 CI #257（47792714744）通过。
- 17个依赖文件固定在 `server/rebuild/ops/phase19-staging-manifest.json`。不要将旧的 production-release.json 或历史单文件部署脚本视为本轮发布清单。
- 上述客户端编译不是IPA签名构建，不是设备或生产验收。

## 2. 唯一当前现场操作：获取生产只读预检

在现有期汇服务器的授权管理员 SSH 会话执行。使用固定提交下载脚本，先验证Git blob哈希，再运行；不需要输入或回传访问密钥。若仓库无法匿名下载，从已有授权Git工作副本取同一提交的脚本并核验相同哈希；不要粘贴令牌。

```bash
python3 - <<'PY'
import hashlib, urllib.request
url = "https://raw.githubusercontent.com/huangenxu-prog/Futures/edf746f14b8b577f661fb76a5dbc821a487a8af1/server/rebuild/ops/production_preflight.py"
with urllib.request.urlopen(url, timeout=30) as response:
    data = response.read(256 * 1024 + 1)
assert len(data) <= 256 * 1024, "unexpected script size"
actual = hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()
assert actual == "3e38e05a0926185a1607bb0a8c853cee1a0f7906", "script hash mismatch"
exec(compile(data, "verified_production_preflight.py", "exec"), {"__name__": "__main__"})
PY
```

预检仅检查 systemd、/proc、文件哈希、loopback健康接口及Nginx显式配置值，不启动、停止、重载或部署服务，不登录交易账户、不生成委托、不划转资金。Nginx -T仅检查/读取配置，不重载；输出的汇总值不等于各个路由的有效继承值。回传脚本输出至 READ_ONLY_PREFLIGHT_COMPLETE；如权限不足或服务不在预期路径，保留错误类型，禁止猜测路径或使用旧安装器绕过。

## 3. 离线候选树验证

仅在独立候选目录中验证，不指向运行目录：
```bash
python3 server/rebuild/ops/verify_staging.py . server/rebuild/ops/phase19-staging-manifest.json
```
期望 files=17、verified=17、ok=true。此命令须在包含上述候选依赖的仓库树执行；清单固定提交与后续开发HEAD不一定相同。CI另行验证固定版本。

## 4. 现场验收顺序（不是当前部署授权）

| 环节 | 必须取得的证据 | 失败处理 |
|---|---|---|
| 只读预检 | 两个服务PID、真实启动入口、配置文件/依赖哈希、归档及账本存在、Nginx参数 | 中止部署计划 |
| 构建候选 | 17/17、依赖版本匹配、隔离导入检查，绝不继承生产账户密码进入回测worker | 不覆盖运行目录 |
| 行情切换 | 保留原文件和权限、配置及数据库，验证交易PID不变；真实行情首屏、订阅数、五周期、历史边界 | 恢复原行情完整依赖组，不能只还原market.py |
| 交易切换 | 独立维护窗口，确认在途处理完成并备份当前代码；不得回滚或覆盖已有委托账本 | 保留原服务及真实账本，禁止自动重发订单 |
| 网络和设备 | 实际SSE重连、反代有效超时及断开传播，真机首屏/切换与持仓快照一致性 | 保持部分完成状态 |
| 回测 | 真实历史样本、固定参数复跑、并发CPU/RSS、费用模型和OHLC局限 | 禁止伪造实际柜台收益 |
| IPA | 用户另行授权后统一构建 | 未获授权不构建 |

不预设当前生产目录、活跃交易会话或有效反代超时；不运行历史 rollback.sh（它明确拒绝通用回滚被覆盖的服务单元）。现场预检之后才能形成与现有服务器相匹配的备份和回滚方案。无真实下单或划转测试；银行能力只读探针不是转账授权。

## 5. 剩余事项

原始98项登记维持57已调整、22保留、15部分完成、4未完成。4项为T05、T14、T21、C16。实际环境未验收，不能称全部完成。T05的5秒是按已核对SDK私有实现保留的本地截止，不是已经证明的柜台强制时限。
