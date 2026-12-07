# Phase 28：生产服务切换记录

日期：2026-12-07。依据用户提供的SSH部署及随后健康检查截图，不是助手直接访问服务器所得。

候选服务端提交：a5f42257a1902e30eb9d5bd595aca88c3fbfeacd；网关CI #252通过。部署清单17项，实际替换15个Python模块，未重新安装两份依赖清单。用户明确要求直接更新两服务，并说明没有交易操作。

## 部署后观测

- 部署输出：DEPLOY_OK market、DEPLOY_OK trade、ALL_DEPLOY_OK；原代码备份目录位于 /var/backups/qihui-phase28-*（具体目录以服务器原始输出为准）。
- 行情：tracked=424、ready=424、main_warmed=420、sdk_sessions=1、errors=0、warm_all_main=true、serial_history_enabled=true、startup_wait_seconds=null、live_depth=1200。
- 目录：89品种、862合约、无目录错误；主力报价84/89，仍缺5品种。重启前435个订阅包含按需请求，重启后424不是同一订阅集合，不能据此推断行情丢失。
- 交易：mode=live、protocol_version=1、maintenance=false、session_active=false、snapshot_ready=false；重启后尚未登录，实际柜台未验收。
- Nginx、账户配置、历史数据库及委托账本不在此次替换范围内。没有执行真实下单或银期划转。
- 本轮尚未独立重新获取运行文件哈希；部署脚本报告替换及启动成功。实际网络性能、回测真实负载及真机验收尚未完成。

## 客户端交付

唯一允许构建分支 rebuild/pinets-pilot。客户端模拟器编译 #6 已通过；iOS Device IPA 工作流仅生成未签名IPA。待用户授权后执行统一构建；安装签名后验证登录、行情、历史、回测及交易只读数据，不发送测试订单。
