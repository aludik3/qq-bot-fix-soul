# hermes-qqbot-fix-soul-offline

Hermes QQ Bot "灵魂不在线" 一键诊断与修复工具

## 适用环境

- Hermes Agent >= v0.13.0
- Linux (systemd user mode)
- WSL2 (Ubuntu) 已测试

## 快速开始

```bash
# 克隆仓库
git clone https://github.com/yourname/hermes-qqbot-fix-soul-offline.git
cd hermes-qqbot-fix-soul-offline

# 运行诊断
chmod +x diagnose.sh
./diagnose.sh

# 一键修复（需要确认）
chmod +x fix.sh
./fix.sh
```

## 文件说明

| 文件 | 用途 |
|------|------|
| `diagnose.sh` | 诊断脚本，检查 gateway 状态、日志、配置 |
| `fix.sh` | 修复脚本，自动修复常见问题 |
| `hermes-gateway.service` | systemd 服务模板（含 ExecStop 修复） |
| `gateway-stop-helper.py` | ExecStop helper 脚本，避免循环调用 |
| `TROUBLESHOOTING.md` | 详细排障手册 |
| `fix-soul-offline-v0.2.md` | 完整修复手册（v0.2 版本） |

## 问题现象

QQ 端提示：「该机器人的'灵魂'不在线，请检查它的主机服务部署环境」

机器人掉线，消息无法收发，但 Gateway 进程看起来还活着。

## 根因

两个已知 bug 叠加：

1. **网络波动时重连逻辑漏捕异常** — 适配器任务静默退出，无日志
2. **重连耗尽后静默退出** — 连续重连 100 次后 return，不通知 GatewayRunner

参考: https://www.caprompt.com/news/1514

## 修复策略

| 层级 | 手段 | 作用 |
|------|------|------|
| 进程级 | systemd `Restart=always` | 崩溃秒级自动拉起 |
| 关机处理 | systemd `ExecStop` + helper 脚本 | 关机时正常退出，避免误重启 |
| 兜底 | crontab 健康检查 | 防止静默假活 |
| 代理 | QQ API 直连 | 减少网络波动触发 |

## v0.1 → v0.2 对比

v0.1 的 ExecStop 方案有两个致命缺陷：

| 问题 | v0.1 方案 | v0.2 方案 |
|------|-----------|-----------|
| 循环调用 | `ExecStop=hermes gateway stop` — stop 内部调 `systemctl stop`，ExecStop 本身就是 systemd stop 的一部分，形成循环 → gateway 仍以 exit code 1 退出 | `ExecStop=gateway-stop-helper.py` — 直接写 marker + 发 SIGTERM，不经过 hermes gateway stop |
| 配置被覆盖 | 直接编辑 `hermes-gateway.service` 加 ExecStop，下次 `hermes gateway install` 就被覆盖 | 用 systemd drop-in override（`.d/execstop.conf`），不会被覆盖 |

## v0.2 更新内容

- 修复 ExecStop 循环调用问题（使用 helper 脚本替代 `hermes gateway stop`）
- 添加 systemd drop-in override 文件，防止被 `hermes gateway install` 覆盖
- 完善踩坑记录和排查步骤

## License

MIT
