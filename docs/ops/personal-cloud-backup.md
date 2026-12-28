# 2026-12-28 20:17：更新为自动同步

663的恢复码方案已被用户取消；后续版本复用既有私人交易网关访问密钥（不新增任何密码），已登录设备后台自动同步，本地照旧。重装时只使用原交易网关密钥恢复。部署使用 `server/personal_config/deploy_existing.py`，现网独立依赖已安装而原服务已回滚，不再运行下文663恢复码部署。

# 个人配置腾讯云备份（2026-12-28）

用户明确「全部」「那你构建一个版本，哈哈哈！可以云端备份的」。个人配置包括自选、指标、主题、画线、周期/图表偏好、行情访问密钥和天勤/银河账户资料。仅设置页手动备份及恢复，非行情/下单服务，不新增交易功能。应用本地 AES-GCM 加密完整快照；64位十六进制高熵恢复码只由用户保管，授权令牌与加密密钥分别使用带域区分的 SHA256 派生，服务端只持授权令牌与密文。禁止提交真实恢复码、令牌、交易账户到公开仓库；不记录请求体。环境新建独立服务，不修改 qihui-trade、qihui-gateway 或其运行文件。恢复需退出交易，恢复凭据强制标记已退出，需用户主动重新登录。服务器设置 GET/PUT 条件头避免新安装覆盖历史；写入原子替换并保留上一版。

## 安装前迁移限制
旧版没有云备份入口，重签并行安装不共享原 App 沙盒/钥匙串，必须保持旧版，尽量使用原签名团队同一 Bundle ID 覆盖安装备份版；若不能覆盖，先通过合法设备备份提取偏好文件或在旧 App 手动记录配置。**新安装的空白 App 不会自动找回未曾上传的数据**。如旧签名不可用，账户资料需在新 App 首次输入。不要为迁移而删除旧 App。

## 独立服务部署（用户执行；尚未部署）

1. 将已验收 `server/personal_config/app.py` 放在 `/opt/qihui-personal-config/app.py`，单独安装 `fastapi uvicorn` (可复用已安装环境但不修改既有交易环境)。新建系统用户 `qihui-config`、存储目录 `/var/lib/qihui-personal-config`（700）。
2. 在腾讯云本机生成随机恢复码 `secrets.token_hex(32)`；保存在私人密码管理器，仅在期汇设置输入。派生服务授权值 `hashlib.sha256(b'qihui-config-authorization-v1:'+code.encode()).hexdigest()`。只保存派生授权到 root 读写 `/etc/qihui-personal-config.env`（600），变量 `QIHUI_CONFIG_TOKEN`、`QIHUI_CONFIG_DIR=/var/lib/qihui-personal-config`。勿将恢复码或授权令牌贴回聊天或提交 Git。
3. 独立 systemd 服务启动 `python -m uvicorn app:create_app --factory --host 127.0.0.1 --port 8767 --workers 1 --no-access-log`，使用专用服务用户，配置 EnvironmentFile 及 WorkingDirectory。先 `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8767/v1/personal-config` 验证未认证返回401。保持市场/交易两个服务 PID 不变。
4. 在当前 HTTPS 应用实际使用的 nginx server 块加入精确 `location = /v1/personal-config { client_max_body_size 16m; proxy_pass http://127.0.0.1:8767; proxy_set_header Authorization $http_authorization; proxy_set_header If-Match $http_if_match; proxy_set_header If-None-Match $http_if_none_match; }`。先 `nginx -t` 后 reload（不重启行情或交易服务）。保留现有网关配置及备份，仅新路径。实际部署前读取现网路由确认目标位置和端口未占用。生产部署需要用户执行并核实结果；本文不是部署成功证明。
5. 在具备现有配置的期汇备份版内打开 设置 → 云端备份、输入恢复码，备份成功后才允许新安装恢复。新安装输入同一恢复码，点从云端恢复，明确同意本地替换，完全退出并重新打开。账号仅预填，手动登录。实盘或待处理交易时不进行恢复。
