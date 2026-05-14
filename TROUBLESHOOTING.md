# 排障手册

## 问题 1：错误码 100016

**现象**: 日志中出现 `code: 100016, message: 'invalid appid or secret'`

**原因**: QQ 开放平台认证失败，AppID 或 Secret 不正确

**排查**:
```bash
# 检查凭证是否一致
grep QQ_CLIENT_SECRET ~/.hermes/.env ~/.hermes/config.yaml

# 检查日志
journalctl --user -u hermes-gateway --no-pager | grep -i "100016"
```

**解决**:
1. 登录 https://q.qq.com/ 检查凭证
2. 更新 `~/.hermes/.env` 和 `~/.hermes/config.yaml`
3. 重启: `systemctl --user restart hermes-gateway`

---

## 问题 2：关机后 QQ Bot 不回复

**现象**: 关机再开机后，QQ Bot 显示在线但不回复消息

**原因**: 关机时 systemd 发送 SIGTERM，gateway 以 exit code 1 退出，触发重启失败

**排查**:
```bash
strings ~/.hermes/logs/gateway.log | grep -E "SIGTERM|signal-initiated|Exiting with code"
```

**解决**: 添加 ExecStop 配置（详见 README.md）

---

## 问题 3：WebSocket 频繁断连

**现象**: 日志中反复出现 `WebSocket closed: code=4009`

**原因**: 网络波动或代理问题

**排查**:
```bash
strings ~/.hermes/logs/gateway.log | grep "4009" | tail -10
```

**解决**:
1. 检查网络稳定性
2. 如使用代理，设置 QQ API 直连
3. 检查代理 idle timeout >= 120 秒

---

## 问题 4：服务未自动启动

**现象**: WSL 重启后 gateway 未运行

**原因**: linger 未启用

**解决**:
```bash
sudo loginctl enable-linger $(whoami)
```

---

## 问题 5：改了配置不生效

**原因**: `.env` 优先级高于 `config.yaml`

**排查**:
```bash
grep QQ_CLIENT_SECRET ~/.hermes/.env ~/.hermes/config.yaml
```

**解决**: 同时更新两个文件，确保一致

---

## 常用命令

```bash
# 查看状态
systemctl --user status hermes-gateway

# 查看日志
journalctl --user -u hermes-gateway -f

# 重启
systemctl --user restart hermes-gateway

# 停止
systemctl --user stop hermes-gateway

# 查看 QQ 连接
journalctl --user -u hermes-gateway --no-pager | grep -i qqbot
```
