#!/usr/bin/env bash
#
# hermes-qqbot diagnose script
# 诊断 Hermes QQ Bot "灵魂不在线" 问题
#

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

info() { echo -e "${GREEN}[✓]${NC} $*"; }
warn() { echo -e "${YELLOW}[!]${NC} $*"; }
error() { echo -e "${RED}[✗]${NC} $*"; }
divider() { echo -e "\n${YELLOW}--- $* ---${NC}"; }

# --------------------------------------------------------------------------
# 1. 检查 Hermes 是否安装
# --------------------------------------------------------------------------
divider "1. 检查 Hermes 安装"

if command -v hermes &>/dev/null; then
    HERMES_VERSION=$(hermes --version 2>/dev/null || echo "unknown")
    info "Hermes 已安装: $HERMES_VERSION"
    
    # 检查版本号是否 >= 0.13.0
    if [[ "$HERMES_VERSION" =~ v0\.([0-9]+) ]]; then
        MINOR=${BASH_REMATCH[1]}
        if (( MINOR >= 13 )); then
            info "版本满足要求 (>= v0.13.0)"
        else
            warn "版本可能过低，建议升级到 >= v0.13.0"
        fi
    fi
else
    error "Hermes 未安装或不在 PATH 中"
    exit 1
fi

# --------------------------------------------------------------------------
# 2. 检查 systemd 服务状态
# --------------------------------------------------------------------------
divider "2. 检查 systemd 服务"

if systemctl --user is-active hermes-gateway &>/dev/null; then
    info "hermes-gateway 服务正在运行"
    
    # 获取 PID 和运行时间
    STATUS_OUTPUT=$(systemctl --user status hermes-gateway --no-pager 2>/dev/null || true)
    echo "$STATUS_OUTPUT" | head -10
else
    error "hermes-gateway 服务未运行"
    
    # 检查是否已安装
    if systemctl --user list-unit-files | grep -q hermes-gateway; then
        warn "服务已安装但未启动，尝试: systemctl --user start hermes-gateway"
    else
        warn "服务未安装，尝试: hermes gateway install"
    fi
fi

# --------------------------------------------------------------------------
# 3. 检查 ExecStop 配置（关机修复）
# --------------------------------------------------------------------------
divider "3. 检查 ExecStop 配置"

SERVICE_FILE="$HOME/.config/systemd/user/hermes-gateway.service"
if [[ -f "$SERVICE_FILE" ]]; then
    if grep -q "ExecStop" "$SERVICE_FILE"; then
        info "ExecStop 已配置（关机正常退出）"
        grep "ExecStop" "$SERVICE_FILE"
    else
        warn "ExecStop 未配置，关机时可能触发误重启"
        echo "  修复: 在 [Service] 段添加:"
        echo "  ExecStop=$(which hermes || echo '/path/to/hermes') gateway stop"
    fi
else
    error "服务文件不存在: $SERVICE_FILE"
fi

# --------------------------------------------------------------------------
# 4. 检查 Gateway 进程
# --------------------------------------------------------------------------
divider "4. 检查 Gateway 进程"

GW_PID=$(pgrep -f "hermes_cli.main gateway run" || true)
if [[ -n "$GW_PID" ]]; then
    info "Gateway 进程运行中 (PID: $GW_PID)"
    ps -p "$GW_PID" -o pid,etime,rss,cmd --no-headers 2>/dev/null || true
else
    warn "未找到 Gateway 进程"
fi

# --------------------------------------------------------------------------
# 5. 检查 QQ Bot 连接状态
# --------------------------------------------------------------------------
divider "5. 检查 QQ Bot 连接"

HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
LOG_FILE="$HERMES_HOME/logs/gateway.log"

if [[ -f "$LOG_FILE" ]]; then
    # 检查最近的连接状态
    LAST_CONNECT=$(strings "$LOG_FILE" | grep -E "QQBot.*Ready|QQBot.*Connected" | tail -1 || true)
    LAST_ERROR=$(strings "$LOG_FILE" | grep -E "QQBot.*error|QQBot.*failed|100016" | tail -1 || true)
    
    if [[ -n "$LAST_CONNECT" ]]; then
        info "最近连接记录: $LAST_CONNECT"
    fi
    
    if [[ -n "$LAST_ERROR" ]]; then
        error "最近错误: $LAST_ERROR"
    fi
    
    # 检查是否有 C2C 消息
    LAST_MSG=$(strings "$LOG_FILE" | grep "C2C message" | tail -1 || true)
    if [[ -n "$LAST_MSG" ]]; then
        info "最近收到消息: $LAST_MSG"
    else
        warn "未找到 C2C 消息记录"
    fi
else
    warn "日志文件不存在: $LOG_FILE"
fi

# --------------------------------------------------------------------------
# 6. 检查凭证配置
# --------------------------------------------------------------------------
divider "6. 检查 QQ 凭证"

ENV_FILE="$HERMES_HOME/.env"
CONFIG_FILE="$HERMES_HOME/config.yaml"

if [[ -f "$ENV_FILE" ]]; then
    ENV_APPID=$(grep "QQ_APP_ID" "$ENV_FILE" | cut -d= -f2 || true)
    ENV_SECRET=$(grep "QQ_CLIENT_SECRET" "$ENV_FILE" | cut -d= -f2 || true)
    
    if [[ -n "$ENV_APPID" ]]; then
        info ".env 中 AppID: $ENV_APPID"
    else
        warn ".env 中未找到 QQ_APP_ID"
    fi
else
    warn ".env 文件不存在"
fi

# --------------------------------------------------------------------------
# 7. 检查关机行为
# --------------------------------------------------------------------------
divider "7. 检查关机行为"

if [[ -f "$LOG_FILE" ]]; then
    SHUTDOWN_LOG=$(strings "$LOG_FILE" | grep -E "signal-initiated|planned.*stop|Exiting with code" | tail -5 || true)
    
    if [[ -n "$SHUTDOWN_LOG" ]]; then
        echo "$SHUTDOWN_LOG"
        
        if echo "$SHUTDOWN_LOG" | grep -q "signal-initiated"; then
            warn "检测到非正常关机退出，建议添加 ExecStop 配置"
        elif echo "$SHUTDOWN_LOG" | grep -q "planned.*stop"; then
            info "关机行为正常 (planned stop)"
        fi
    else
        info "未找到关机相关日志"
    fi
fi

# --------------------------------------------------------------------------
# 8. 检查 linger 设置（WSL）
# --------------------------------------------------------------------------
divider "8. 检查 linger (WSL)"

if [[ -f /proc/version ]] && grep -qi "microsoft" /proc/version; then
    info "检测到 WSL 环境"
    
    if loginctl show-user "$(whoami)" 2>/dev/null | grep -q "Linger=yes"; then
        info "linger 已启用"
    else
        warn "linger 未启用，WSL 重启后服务可能不会自动启动"
        echo "  修复: sudo loginctl enable-linger $(whoami)"
    fi
else
    info "非 WSL 环境，跳过 linger 检查"
fi

# --------------------------------------------------------------------------
# 总结
# --------------------------------------------------------------------------
divider "诊断完成"

echo ""
echo "如果问题仍未解决，请查看详细排障手册: TROUBLESHOOTING.md"
echo "或查看日志: journalctl --user -u hermes-gateway -f"
