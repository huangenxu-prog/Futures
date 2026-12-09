# 期汇 3.0 行情网关部署与回滚

行情候选源码为 `f047b62a8ddb00f0225d53c5a9e90d730d32ae09`。服务依赖锁定 TqSdk 3.10.6。此文档供隔离联调及后续生产切换使用。

## 核对正在运行的生产服务

在服务器上用候选源码中的只读预检收集现有进程、入口、源码 Git blob、配置项是否存在和代理参数。保留结果作为切换基准。

```sh
sudo python3 server/rebuild/ops/production_preflight.py
sudo systemctl show qihui-rebuild-market.service \
  -p FragmentPath -p DropInPaths -p MainPID -p WorkingDirectory
```

用预检返回的实际 Python 路径执行 `python -m pip show tqsdk`，核对版本及依赖入口。确认 systemd 原始 unit、有效 drop-in、当前 release 路径、归档数据库和反向代理的实际绑定。任一信息与预检不符时，暂停切换并按现状重新生成部署清单。仓库的历史脚本内含旧制品哈希及路径，仅用于其对应版本。

## 独立制品和联调

在已经拉取授权分支的干净 checkout 中执行。制品包含网关源码、依赖声明、验收脚本和 systemd 模板。

```sh
release=f047b62a8ddb00f0225d53c5a9e90d730d32ae09
git cat-file -e "$release^{commit}"
git archive --format=tar.gz -o "qihui-market-$release.tar.gz" "$release" server/rebuild server/trade_gateway.py
sha256sum "qihui-market-$release.tar.gz"
```

在隔离主机按校验值解包至独立 release 目录及虚拟环境，安装 `server/rebuild/requirements.txt` 与 `requirements-backtest.txt`，执行 `pip check` 后配置行情凭据与独立归档。依据实际隔离目录调整 unit 模板的路径和服务标识。仅启动隔离行情服务，验收端口默认为 18765。

```sh
python3 server/rebuild/ops/accept_market.py --port 18765 \
  --symbols CZCE.MA701 SHFE.ag2702 --periods 300 900
```

样例合约应替换为隔离环境已授权并订阅的合约。验收脚本从环境读取 `QIHUI_MARKET_ACCESS_KEY`。用真实行情另外核对初帧、当前 K 线更新、新 K 线、开仓和收盘持仓量、历史分页、掉线恢复及历史归档。核对真实行情断线前后的窗口时，记录源时间戳和 K 线 ID，确认较早历史修正是否经重新订阅读回。

## 生产切换及回滚

以预检确认的生产 unit 和生效配置拟定切换。将候选放入独立目录，保留原 release、原 unit/drop-in 以及当前归档库的可恢复备份。通过该 unit 已采用的发布机制切换入口，仅重启行情 unit。核对健康检查、HTTP/SSE、归档写入及行情刷新，并比对交易 unit 的 PID 和健康状态。部署前应填入预检确认的原路径、候选路径和实际回滚入口。

回滚时恢复已保存的原入口及对应 unit/drop-in，执行 `systemctl daemon-reload` 并仅重启 `qihui-rebuild-market.service`，再跑原版本健康检查和行情验证。行情代码回滚应保留实时归档数据。只有独立确认数据库不兼容时，才另行处理数据库恢复。仓库通用 `rollback.sh` 适用于无外部 drop-in 的隔离发布，生产采用带 drop-in 的部署时使用该部署专用回滚流程。
