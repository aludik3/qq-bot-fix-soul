#!/usr/bin/env bash
#
# hermes-qqbot fix script
# 一键修复 Hermes QQ Bot "灵魂不在线" 问题
#

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

info() { echo -e "${GREEN}[✓]${NC} $*"; }
warn() { echo -e "${YELLOW}[!]${NC} $*"; }
error() { echo -e "${RED}[✗]${NC} $*"; }
step() { echo -e "\n${CYAN}>>> $*${NC}"; }

confirm() {
    local msg="$1"
    echo -en "${YELLOW}$msg [y/N] ${NC}"
    read -r reply
    [[ "$reply" =~ ^[Yy]$ ]]
}

HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
SERVICE_FILE="$HOME/.config/systemd/user/hermes-gateway.service"

# --------------------------------------------------------------------------
# 检查前置条件
# --------------------------------------------------------------------------
step "检查前置条件"

if ! command -v hermes &>/dev/null; then
    error "Hermes 未安装，请先安装 Hermes Agent"
    exit 1
fi

if ! command -v systemctl &>/dev/null; then
    error "systemd 不可用"
    exit 1
fi

info "前置条件满足"

# --------------------------------------------------------------------------
# 1. 停止现有 Gateway
# --------------------------------------------------------------------------
step "1. 停止现有 Gateway"

if systemctl --user is-active hermes-gateway &>/dev/null; then
    if confirm "是否停止当前运行的 hermes-gateway?"; then
        systemctl --user stop hermes-gateway
        info "Gateway 已停止"
    else
        warn "跳过停止操作"
    fi
else
    info "Gateway 未在运行"
fi

# --------------------------------------------------------------------------
# 2. 安装/更新 systemd 服务
# --------------------------------------------------------------------------
step "2. 安装/更新 systemd 服务"

if confirm "是否运行 hermes gateway install 更新服务配置?"; then
    hermes gateway install
    info "服务配置已更新"
else
    warn "跳过服务安装"
fi

# --------------------------------------------------------------------------
# 3. 添加 ExecStop 修复（关机问题）
# --------------------------------------------------------------------------
step "3. 修复关机重启问题"

if [[ -f "$SERVICE_FILE" ]]; then
    if grep -q "ExecStop" "$SERVICE_FILE"; then
        info "ExecStop 已配置，跳过"
    else
        if confirm "是否添加 ExecStop 配置（防止关机时误重启）?"; then
            # 找到 ExecStart 行，在其后添加 ExecStop
            HERMES_BIN=$(grep "ExecStart=" "$SERVICE_FILE" | sed 's/ExecStart=//' | awk '{print $1}')
            
            if [[ -n "$HERMES_BIN" ]]; then
                # 使用 sed 在 ExecStart 后添加 ExecStop
                sed -i "/^ExecStart=/a ExecStop=$HERMES_BIN -m hermes_cli.main gateway stop" "$SERVICE_FILE"
                info "ExecStop 已添加"
            else
                warn "无法自动检测 hermes 路径，请手动编辑 $SERVICE_FILE"
            fi
        fi
    fi
else
    error "服务文件不存在: $SERVICE_FILE"
    echo "请先运行 hermes gateway install"
fi

# --------------------------------------------------------------------------
# 4. 重载并启动服务
# --------------------------------------------------------------------------
step "4. 重载并启动服务"

if confirm "是否重载 systemd 配置并启动 Gateway?"; then
    systemctl --user daemon-reload
    systemctl --user enable hermes-gateway
    systemctl --user start hermes-gateway
    sleep 3
    
    if systemctl --user is-active hermes-gateway &>/dev/null; then
        info "Gateway 启动成功"
        systemctl --user status hermes-gateway --no-pager | head -5
    else
        error "Gateway 启动失败"
        echo "查看日志: journalctl --user -u hermes-gateway --since '1 min ago'"
    fi
fi

# --------------------------------------------------------------------------
# 5. 配置健康检查 crontab
# --------------------------------------------------------------------------
step "5. 配置健康检查 (可选)"

if confirm "是否添加 crontab 健康检查（每 5 分钟）?"; then
    CRON_CMD="*/5 * * * * curl -sf http://localhost:16648/health || systemctl --user restart hermes-gateway"
    
    if crontab -l 2>/dev/null | grep -q "hermes-gateway"; then
        info "crontab 中已存在 hermes-gateway 健康检查"
    else
        (crontab -l 2>/dev/null; echo "$CRON_CMD") | crontab -
        info "健康检查已添加到 crontab"
    fi
fi

# --------------------------------------------------------------------------
# 6. 验证修复
# --------------------------------------------------------------------------
step "6. 验证修复"

echo ""
echo "检查清单："
echo ""

# 检查服务状态
if systemctl --user is-active hermes-gateway &>/dev/null; then
    info "✓ 服务正在运行"
else
    error "✗ 服务未运行"
fi

# 检查 ExecStop
if [[ -f "$SERVICE_FILE" ]] && grep -q "ExecStop" "$SERVICE_FILE"; then
    info "✓ ExecStop 已配置"
else
    warn "✗ ExecStop 未配置"
fi

# 检查 QQ 连接
sleep 2
LOG_FILE="$HERMES_HOME/logs/gateway.log"
if [[ -f "$LOG_FILE" ]]; then
    if strings "$LOG_FILE" | tail -20 | grep -q "QQBot.*Ready"; then
        info "✓ QQ Bot 连接成功"
    else
        warn "✗ QQ Bot 连接状态未知"
    fi
fi

# --------------------------------------------------------------------------
# 总结
# --------------------------------------------------------------------------
echo ""
divider() { echo -e "${YELLOW}────────────────────────────────────────${NC}"; }
divider
echo ""
info "修复完成！"
echo ""
echo "后续操作："
echo "  1. 给 QQ Bot 发条消息测试"
echo "  2. 查看实时日志: journalctl --user -u hermes-gateway -f"
echo "  3. 如果仍有问题，运行 ./diagnose.sh 进一步诊断"
echo ""
divider
