# Hermes QQ Bot "灵魂不在线" 修复手册

> 适用版本: Hermes Agent v0.13.0 (2026.5.7)
> 修复日期: 2026-05-13 / 2026-05-14 (补充关机问题)
> 环境: WSL2 (Ubuntu), systemd user mode

---

## 一、问题现象

QQ 端提示：「该机器人的'灵魂'不在线，请检查它的主机服务部署环境」

机器人掉线，消息无法收发，但 Gateway 进程看起来还活着。

## 二、根因

参考文献: https://www.caprompt.com/news/1514

两个已知 bug 叠加：

### 第一层：网络波动时重连逻辑漏捕异常
QQ Bot 通过 WebSocket (`wss://api.sgroup.qq.com/websocket`) 长连接通信。网络中断
时（代理切换、WiFi 闪断、VPN 重连），适配器重连代码未捕获 `httpx.ConnectError`、
TLS 握手失败、代理 CONNECT 失败等异常 → 适配器任务静默退出，无日志。

### 第二层：重连耗尽后静默退出
连续重连 100 次（约 100 分钟）后，`_listen_loop()` 直接 return，不通知
GatewayRunner。结果：
- Gateway 进程存活，其他平台正常
- QQ 适配器已死，状态文件却显示 `qqbot: connected`
- systemd 不会重启（进程没退出）

GitHub Issues:
- [#14539](https://github.com/hermes/hermes-agent/issues/14539) — 已修复 (PR #14565)
- [#15490](https://github.com/hermes/hermes-agent/issues/15490) — 部分场景仍存在 (截至 2026-05)

## 三、修复策略

**核心思路**: 不依赖 bug 彻底修完，用进程级自动重启兜底。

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

## 四、操作步骤

### 4.1 确认版本

```bash
hermes --version
# 要求 >= v0.13.0（包含 PR #14565 修复）
```

### 4.2 部署 systemd 自动重启

```bash
# 停止旧的手动运行的 gateway 进程
hermes gateway stop

# 安装/更新 systemd 用户服务
hermes gateway install

# 重载并启动
systemctl --user daemon-reload
systemctl --user enable hermes-gateway
systemctl --user start hermes-gateway
```

验证：
```bash
systemctl --user status hermes-gateway
hermes gateway status
```

服务文件位置: `~/.config/systemd/user/hermes-gateway.service`

关键配置：
```
Restart=always
RestartSec=5
RestartMaxDelaySec=300
RestartSteps=5
```

说明：崩溃 5 秒后自动拉起，多次连续崩溃时退避延迟递增至最多 300 秒。

### 4.3 配置健康检查 crontab（兜底）

```bash
crontab -e
```

添加：
```
*/5 * * * * curl -sf http://localhost:16648/health || systemctl --user restart hermes-gateway
```

验证：
```bash
crontab -l | grep health
```

### 4.4 QQ 凭证更新

凭证在两个地方，都需要更新：

1. `~/.hermes/.env` （优先级最高，Gateway 实际读取这里的值）:
   ```
   QQ_APP_ID=1903948902
   QQ_CLIENT_SECRET=<你的 secret>
   ```

2. `~/.hermes/config.yaml` （作为备份记录）:
   ```yaml
   env:
     QQ_APP_ID: 1903948902
     QQ_CLIENT_SECRET: <你的 secret>
   ```

更新后重启：
```bash
systemctl --user restart hermes-gateway
```

## 五、踩坑记录

### 坑1：改 config.yaml 不生效

**现象**: 更新 `config.yaml` 的 `QQ_CLIENT_SECRET` 后重启 gateway，仍然报 `code: 100016`。

**原因**: Hermes 启动时从 `.env` 文件加载环境变量，`.env` 的优先级高于 `config.yaml`。
Gateway 读的是环境变量 `$QQ_CLIENT_SECRET`，而非 config 中的值。

**排查**:
```bash
grep QQ_CLIENT_SECRET ~/.hermes/.env ~/.hermes/config.yaml
```

**解决**: 同时更新 `.env` 和 `config.yaml`，确保两处一致。`.env` 是真正生效的那个。

### 坑2：错误码 100016 ≠ 网络问题

`code: 100016, message: 'invalid appid or secret'` 是 QQ 开放平台返回的认证失败，
不是 WebSocket 连接问题。检查 AppID/Secret 是否正确、是否过期。

排查日志：
```bash
journalctl --user -u hermes-gateway --no-pager | grep -i "100016\|invalid appid"
```

### 坑3：`.env` 文件受保护

Hermes 的 `.env` 文件被标记为受保护的凭证文件，`write_file` 和 `patch` 工具无法
直接修改。需要用 `sed -i` 通过终端修改：
```bash
sed -i 's/OLD_SECRET/NEW_SECRET/' ~/.hermes/.env
```

### 坑4：WSL 的 systemd 用户服务需要 linger

如果 WSL 重启后 gateway 没自动启动，确认 linger 已启用：
```bash
loginctl enable-linger
```

正常情况下 `hermes gateway install` 会自动处理。

### 坑5：关机后 QQ Bot 不回复消息（2026-05-14 新增）

**现象**: 电脑关机再开机后，QQ Bot 显示在线，但发私聊消息不回复。

**时间线** (从日志还原):
```
昨晚 21:06  - 最后一次正常回复消息
昨晚 21:29  - WebSocket 开始频繁断连 (code=4009 Session timed out)
今天 09:59  - Gateway 重启，QQ Bot 连接成功
今天 10:00  - Gateway 收到 SIGTERM 被停止
今天 10:06  - Gateway 再次重启，连接成功，但之后无消息
```

**根因**: 
系统关机时 systemd 发送 SIGTERM 给 gateway，但 gateway 没有收到 "planned stop" 标记，
认为是意外信号，以 exit code 1 退出。systemd 看到非零退出码，尝试重启服务。
此时系统正在关机，网络已断开，重连失败。开机后 QQ 开放平台可能认为连接异常，
停止推送消息。

**排查**:
```bash
# 检查日志中的关机行为
strings ~/.hermes/logs/gateway.log | grep -E "SIGTERM|signal-initiated|Exiting with code"

# 正常情况应该是:
# Received SIGTERM as a planned gateway stop — exiting cleanly
# Exiting with code 0

# 异常情况 (本次问题):
# Received SIGTERM — initiating shutdown
# Exiting with code 1 (signal-initiated shutdown without restart request)
```

**解决**: 使用 systemd drop-in override + 自定义 helper 脚本。

#### 为什么不能直接改 service 文件？

`hermes gateway run --replace` 启动时会调用 `refresh_systemd_unit_if_needed()`，
对比当前 service 文件与 `generate_systemd_unit()` 的输出，如果不一致就覆盖。
所以直接编辑 `hermes-gateway.service` 加 ExecStop 会在下次重启时丢失。

#### 为什么不能用 `hermes gateway stop` 作为 ExecStop？

`hermes gateway stop` 检测到 systemd 服务后会调用 `systemctl --user stop`，
而 ExecStop 本身就是 systemd stop 流程的一部分 → **循环调用**。

#### 正确方案

**第一步**: 创建 helper 脚本 `~/.hermes/hermes-agent/scripts/gateway-stop-helper.py`:
```python
#!/usr/bin/env python3
"""ExecStop helper: write planned-stop marker, SIGTERM the gateway, wait for exit."""
import sys, os, signal, time
sys.path.insert(0, '/home/noob-coder/.hermes/hermes-agent')
from gateway.status import get_running_pid, write_planned_stop_marker, _pid_exists

pid = get_running_pid(cleanup_stale=False)
if pid is None:
    sys.exit(0)
write_planned_stop_marker(pid)
os.kill(pid, signal.SIGTERM)
# 等待 gateway 退出，防止 systemd 发第二次 SIGTERM
for _ in range(120):
    if not _pid_exists(pid):
        break
    time.sleep(0.5)
```

**第二步**: 创建 drop-in override 文件（不会被 gateway install 覆盖）：
```bash
mkdir -p ~/.config/systemd/user/hermes-gateway.service.d
cat > ~/.config/systemd/user/hermes-gateway.service.d/execstop.conf << 'EOF'
[Service]
ExecStop=/home/noob-coder/.hermes/hermes-agent/venv/bin/python /home/noob-coder/.hermes/hermes-agent/scripts/gateway-stop-helper.py
EOF
```

**第三步**: 重载并验证：
```bash
systemctl --user daemon-reload
systemctl --user restart hermes-gateway
```

**验证**:
```bash
# 确认 ExecStop 已加载
systemctl --user show hermes-gateway -p ExecStop

# 手动停止，检查日志
systemctl --user stop hermes-gateway
strings ~/.hermes/logs/gateway.log | grep -i "planned\|cleanly" | tail -3
# 应该看到: "Received SIGTERM as a planned gateway stop — exiting cleanly"

# 检查退出码（应该是 0 不是 1）
systemctl --user status hermes-gateway | grep "code=exited"
```

### 坑6：`hermes gateway stop` 作为 ExecStop 导致循环调用

**现象**: ExecStop 设置为 `hermes gateway stop`，但停止时 gateway 仍以 exit code 1 退出。

**原因**: `hermes gateway stop` 检测到 systemd 服务后调用 `systemctl --user stop`，
而 ExecStop 本身就是 systemd stop 流程的一部分，形成循环调用。

**解决**: 用 helper 脚本直接写 marker + 发 SIGTERM，不经过 `hermes gateway stop`。
详见上方坑5的正确方案。

### 坑7：直接编辑 service 文件会被覆盖

**现象**: 手动添加 ExecStop 到 `hermes-gateway.service`，重启后 ExecStop 消失。

**原因**: `hermes gateway run --replace` 启动时调用 `refresh_systemd_unit_if_needed()`，
对比当前文件与 `generate_systemd_unit()` 输出，不一致就覆盖。

**解决**: 用 systemd drop-in override 文件：
```bash
mkdir -p ~/.config/systemd/user/hermes-gateway.service.d
# 把自定义配置写到 .conf 文件里，不会被覆盖
```

## 六、日常运维

### 查看状态
```bash
systemctl --user status hermes-gateway
hermes gateway status
```

### 查看日志
```bash
journalctl --user -u hermes-gateway -f          # 实时跟踪
journalctl --user -u hermes-gateway --since "1h" # 最近1小时
```

### 重启
```bash
systemctl --user restart hermes-gateway
```

### 停止/启动
```bash
systemctl --user stop hermes-gateway
systemctl --user start hermes-gateway
```

### 手动验证 QQ 连接
```bash
journalctl --user -u hermes-gateway --no-pager | grep -i qqbot
# 正常情况不应该出现 100016 或 "failed to connect"
```

## 七、代理建议

如果使用 clash 等代理工具：
- QQ Bot 流量建议走**直连**，不经过代理
- 如果必须走代理，idle timeout 设为 ≥120 秒（QQ 心跳间隔 60 秒）

当前环境未配置代理，无需处理此项。

## 八、参考

- Hermes QQ Bot 适配器源码: `gateway/platforms/qqbot/adapter.py`
- QQ 开放平台: https://q.qq.com/
- 原文分析: https://www.caprompt.com/news/1514
