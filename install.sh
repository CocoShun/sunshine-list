#!/usr/bin/env bash
# sunshine-game-sync 一键安装脚本
#
#   bash install.sh              # 安装 / 升级
#   bash install.sh --uninstall  # 卸载
#   bash install.sh --help       # 全部参数
#
# 全部装到用户目录，不需要 sudo：
#   ~/.local/bin/sunshine-game-sync        主程序
#   ~/.local/bin/sunshine-open-details     非 Steam 游戏：导航到详情页 + 自动按 A
#   ~/.local/bin/sunshine-auto-confirm     按 A 并确认 Steam 真的拉起了游戏
#   ~/.local/bin/sunshine-send-pad         虚拟手柄（游戏模式下键盘事件无效）
#   ~/.local/bin/sunshine-send-key         虚拟键盘（调试用）
#   ~/.local/bin/sunshine-game-launch      直启包装器（保留，当前条目未使用）
#   ~/.config/sunshine-game-sync/          config.json / secret.json(0600)
#   ~/.local/share/sunshine-game-sync/     state.json / art / backups
#   ~/.config/systemd/user/sunshine-game-sync.service
#
# 无人值守安装可用环境变量提供凭据（配合 --skip-verify）：
#   SGS_USER=sunshine SGS_PASS='...' bash install.sh --yes --skip-verify
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_SRC="$ROOT/bin"

if [ -z "${HOME:-}" ]; then
    printf 'HOME 未设置，无法定位安装目录\n' >&2
    exit 1
fi

BIN_DIR="$HOME/.local/bin"
CFG_DIR="$HOME/.config/sunshine-game-sync"
DATA_DIR="$HOME/.local/share/sunshine-game-sync"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT="$UNIT_DIR/sunshine-game-sync.service"
WANTS_LINK="$UNIT_DIR/graphical-session.target.wants/sunshine-game-sync.service"
SECRET="$CFG_DIR/secret.json"
CONFIG="$CFG_DIR/config.json"

ASSUME_YES=0
UNINSTALL=0
NO_SYNC=0
KEEP_URL=0
SKIP_VERIFY=0
FORCE_PORT=""
ADD_ENTRIES=()

BIN_FILES=(
    sunshine-game-sync
    sunshine-open-details
    sunshine-auto-confirm
    sunshine-send-pad
    sunshine-send-key
    sunshine-game-launch
)

# 颜色只在终端输出时启用，重定向到日志不会混入转义字符
if [ -t 1 ]; then
    c_red=$'\033[31m'; c_grn=$'\033[32m'; c_ylw=$'\033[33m'; c_dim=$'\033[2m'; c_off=$'\033[0m'
else
    c_red=''; c_grn=''; c_ylw=''; c_dim=''; c_off=''
fi
say()  { printf '%s\n' "$*"; }
ok()   { printf '%s✔%s %s\n' "$c_grn" "$c_off" "$*"; }
warn() { printf '%s!%s %s\n' "$c_ylw" "$c_off" "$*" >&2; }
die()  { printf '%s✘%s %s\n' "$c_red" "$c_off" "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
sunshine-game-sync 一键安装脚本

用法：
  bash install.sh               安装 / 升级
  bash install.sh --uninstall   卸载
  bash install.sh --help        显示本帮助

参数：
  -y, --yes          所有询问一律回答「是」（不会跳过 Sunshine 凭据）
      --no-sync      跳过安装器里的首次同步（默认会强制同步一次；服务启动后仍会自动同步）
      --port=N       手动指定 Sunshine 的 port（Web 界面是 port+1）
      --keep-url     升级时保留 config.json 里已有的 api.base_url
      --skip-verify  写入凭据但不去 Sunshine 校验（凭据仍须提供）
      --add=名称     把 Steam 里已添加的 non-Steam 游戏按名字纳入同步（可重复，忽略大小写）
                     flatpak / AppImage / .desktop 这类被自动规则跳过的条目就用它加回来
      --uninstall    卸载

装好后可用：
  sunshine-game-sync --list-shortcuts   列出 Steam 的 non-Steam 快捷方式及是否会被同步
  sunshine-game-sync --add "名称"       之后再加条目，不用重跑安装
  sunshine-game-sync --once             立刻同步一次

无人值守（没有交互终端）时用环境变量提供凭据：
  SGS_USER=sunshine SGS_PASS='密码' bash install.sh --yes --skip-verify

安装位置（全部在用户目录，不需要 sudo）：
  ~/.local/bin/                      主程序与辅助脚本
  ~/.config/sunshine-game-sync/      config.json / secret.json(0600)
  ~/.local/share/sunshine-game-sync/ state.json / art / backups
  ~/.config/systemd/user/sunshine-game-sync.service
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -y|--yes)        ASSUME_YES=1; shift ;;
        --uninstall)     UNINSTALL=1; shift ;;
        --no-sync)       NO_SYNC=1; shift ;;
        --keep-url)      KEEP_URL=1; shift ;;
        --skip-verify)   SKIP_VERIFY=1; shift ;;
        --port=*)        FORCE_PORT="${1#*=}"; shift ;;
        --add=*)         ADD_ENTRIES+=("${1#*=}"); shift ;;
        --add)
            [ $# -ge 2 ] || die "--add 需要一个名称，例如 --add=RetroDECK"
            ADD_ENTRIES+=("$2"); shift 2 ;;
        -h|--help)       usage; exit 0 ;;
        *)               die "未知参数：$1（--help 看用法）" ;;
    esac
done

if [ "$UNINSTALL" = 1 ] && [ ${#ADD_ENTRIES[@]} -gt 0 ]; then
    die "--add 不能和 --uninstall 一起用"
fi

# ask "问题" [y|n] —— 第二参数是回车时的默认值，缺省 y
ask() {
    local def="${2:-y}" hint="[Y/n]" reply
    [ "$ASSUME_YES" = 1 ] && return 0
    [ "$def" = n ] && hint="[y/N]"
    if ! read -r -p "$1 $hint " reply; then
        reply=""
    fi
    [ -n "$reply" ] || reply="$def"
    case "$reply" in [yY]*) return 0 ;; *) return 1 ;; esac
}

have_user_systemd() { systemctl --user show-environment >/dev/null 2>&1; }

# --------------------------------------------------------------------------- #
# 卸载
# --------------------------------------------------------------------------- #
if [ "$UNINSTALL" = 1 ]; then
    say "== 卸载 sunshine-game-sync =="
    if ! command -v systemctl >/dev/null 2>&1; then
        warn "没有 systemctl，跳过停止服务"
    elif ! have_user_systemd; then
        warn "连不上用户级 systemd，无法停止服务；如果服务还在跑，注销/重启后才会消失"
    elif [ -f "$UNIT" ]; then
        systemctl --user disable --now sunshine-game-sync.service 2>/dev/null || true
        ok "已停止并禁用服务"
    fi

    if [ -x "$BIN_DIR/sunshine-game-sync" ] && [ -f "$SECRET" ]; then
        if ask "要从 Sunshine 里移除脚本导入的游戏条目吗？"; then
            "$BIN_DIR/sunshine-game-sync" --remove-all || warn "移除失败，可稍后手动清理"
        fi
    fi

    rm -f "$UNIT" "$WANTS_LINK"
    if command -v systemctl >/dev/null 2>&1 && have_user_systemd; then
        systemctl --user daemon-reload 2>/dev/null || true
    fi
    ok "已删除 systemd 单元"

    for f in "${BIN_FILES[@]}"; do rm -f "$BIN_DIR/$f"; done
    rmdir "$BIN_DIR" 2>/dev/null || true
    ok "已删除 $BIN_DIR 下的脚本"

    if ask "要删除配置（含保存的密码）吗？" n; then
        rm -rf "$CFG_DIR"; ok "已删除 $CFG_DIR"
    fi
    if ask "要删除封面缓存和备份吗？" n; then
        rm -rf "$DATA_DIR"; ok "已删除 $DATA_DIR"
    fi

    say ""
    say "卸载完成。Sunshine 里保留下来的条目可以在 Web 管理界面手动删。"
    exit 0
fi

# --------------------------------------------------------------------------- #
# 安装
# --------------------------------------------------------------------------- #
say "== 安装 sunshine-game-sync =="
[ -d "$BIN_SRC" ] || die "找不到 $BIN_SRC（请在解压后的目录里运行本脚本）"

command -v systemctl >/dev/null || die "需要 systemd"
PY="$(command -v python3 || true)"
[ -n "$PY" ] || die "需要 python3"

# 没有用户级 systemd 总线时，后面 daemon-reload/enable 必然失败。提前说清楚，
# 免得文件已经写了一半才在一个看不懂的 systemd 报错上退出。
have_user_systemd || die "连不上用户级 systemd（user manager 没在运行，或缺 XDG_RUNTIME_DIR/DBUS_SESSION_BUS_ADDRESS）。
  请在桌面会话的终端里运行；或用 loginctl enable-linger $USER 后重新登录再试。"

# --- Pillow ---
if ! "$PY" -c 'import PIL' >/dev/null 2>&1; then
    warn "缺少 Pillow（$PY -c 'import PIL' 失败）"
    if ask "现在用 pip 安装 Pillow 到用户目录？"; then
        if ! "$PY" -m pip install --user --break-system-packages pillow; then
            warn "带 --break-system-packages 安装失败（旧版 pip 不认这个参数），再试一次"
            "$PY" -m pip install --user pillow \
                || die "Pillow 安装失败。请用系统包管理器安装（dnf/apt 装 python3-pillow），或手动 pip 安装后重试"
        fi
    else
        die "没有 Pillow 无法生成封面，已中止"
    fi
fi
ok "python3 + Pillow 就绪（$PY）"

# --- 探测 Sunshine 配置 / 端口 ---
# flatpak 版把配置放在 ~/.var/app/<id>/config 下，两个位置都要找
CONF_FILE=""
if [ -z "$FORCE_PORT" ]; then
    for dir in "${SGS_SUNSHINE_DIR:-}" \
               "$HOME/.config/sunshine" \
               "$HOME/.var/app/dev.lizardbyte.app.Sunshine/config/sunshine"; do
        [ -n "$dir" ] || continue
        if [ -f "$dir/sunshine.conf" ]; then
            CONF_FILE="$dir/sunshine.conf"
            break
        fi
    done
    if [ -z "$CONF_FILE" ]; then
        warn "没找到 sunshine.conf（找过 ~/.config/sunshine 和 flatpak 的 ~/.var/app/...）"
        warn "将按默认端口 47989 探测；如果改过端口，请用 --port=<port> 指定"
    fi
fi

DETECTED_PORT=""
if [ -n "$CONF_FILE" ]; then
    DETECTED_PORT="$(sed -n 's/^[[:space:]]*port[[:space:]]*=[[:space:]]*\([0-9]\+\).*/\1/p' "$CONF_FILE" | tail -1)"
fi

# 端口必须校验：算术展开会把非数字当变量名（set -u 直接退出），
# 前导 0 会触发 "value too great for base"，而 a[$(cmd)] 这类输入会执行命令替换。
if [ -n "$FORCE_PORT" ]; then
    case "$FORCE_PORT" in
        *[!0-9]*) die "--port 必须是数字，例如 --port=47989" ;;
    esac
    PORT=$((10#$FORCE_PORT))
    PORT_SRC="由 --port 指定"
elif [ -n "$DETECTED_PORT" ]; then
    PORT=$((10#$DETECTED_PORT))
    PORT_SRC="取自 $CONF_FILE"
else
    PORT=47989
    PORT_SRC="Sunshine 默认值"
fi
{ [ "$PORT" -ge 1 ] && [ "$PORT" -le 65534 ]; } || die "端口 $PORT 超出范围"
BASE_URL="https://127.0.0.1:$((PORT + 1))"
say "${c_dim}Sunshine Web 地址：$BASE_URL（port=$PORT，$PORT_SRC；HTTPS = port+1）${c_off}"

probe() {  # probe <user> <pass> → 0 可用，2/3/4/5 见 probe_reason
    SGS_USER="$1" SGS_PASS="$2" SGS_URL="$BASE_URL" "$PY" - <<'PY'
import base64, os, ssl, sys, urllib.error, urllib.request
user, pw, url = os.environ["SGS_USER"], os.environ["SGS_PASS"], os.environ["SGS_URL"]
token = base64.b64encode(f"{user}:{pw}".encode()).decode()
req = urllib.request.Request(url.rstrip("/") + "/api/apps",
                             headers={"Authorization": "Basic " + token, "Accept": "application/json"})
ctx = ssl._create_unverified_context()
try:
    with urllib.request.urlopen(req, context=ctx, timeout=10) as r:
        sys.exit(0 if r.status == 200 else 3)
except urllib.error.HTTPError as e:
    sys.exit(0 if e.code == 200 else (2 if e.code in (401, 403) else 4))
except Exception:
    sys.exit(5)
PY
}

probe_reason() {
    case "${1:-}" in
        0) printf '成功' ;;
        1) printf '校验进程异常退出' ;;
        2) printf '用户名或密码不对（HTTP 401/403）' ;;
        3) printf 'API 返回了非 200 状态' ;;
        4) printf 'API 返回了异常状态（404/5xx？）' ;;
        5) printf '连不上 %s（Sunshine 没在运行，或端口不对）' "$BASE_URL" ;;
        *) printf '未知错误（退出码 %s）' "${1:-?}" ;;
    esac
}

# --- 凭据：能用旧的就不打扰；环境变量优先 ---
USERNAME="sunshine"
PASSWORD=""
if [ -f "$SECRET" ]; then
    USERNAME="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("username","sunshine"))' "$SECRET" 2>/dev/null || echo sunshine)"
    PASSWORD="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("password",""))' "$SECRET" 2>/dev/null || true)"
fi
if [ -n "${SGS_USER:-}" ]; then USERNAME="$SGS_USER"; fi
if [ -n "${SGS_PASS:-}" ]; then PASSWORD="$SGS_PASS"; fi

CRED_OK=0
CRED_ERR=""
if [ -n "$PASSWORD" ]; then
    if [ "$SKIP_VERIFY" = 1 ]; then
        CRED_OK=1
        ok "使用给定的凭据（--skip-verify，未校验）"
    else
        rc=0
        probe "$USERNAME" "$PASSWORD" || rc=$?
        if [ "$rc" -eq 0 ]; then
            CRED_OK=1
            ok "凭据可用（用户 $USERNAME）"
        else
            CRED_ERR="$(probe_reason "$rc")"
        fi
    fi
fi

if [ "$CRED_OK" != 1 ]; then
    if [ ! -t 0 ]; then
        die "需要 Sunshine 凭据${CRED_ERR:+（$CRED_ERR）}，但当前不是交互终端。
  请用：SGS_USER=... SGS_PASS=... bash install.sh --yes [--skip-verify]"
    fi
    say ""
    say "需要 Sunshine Web 管理界面的登录凭据（浏览器打开 $BASE_URL 时用的账号密码）。"
    say "${c_dim}忘记密码可以运行：sunshine --creds 用户名 新密码${c_off}"
    if [ -n "$CRED_ERR" ]; then warn "已保存的凭据不可用：$CRED_ERR"; fi
    for attempt in 1 2 3; do
        if ! read -r -p "用户名 [$USERNAME]: " input_user; then die "读取用户名失败"; fi
        USERNAME="${input_user:-$USERNAME}"
        if ! read -r -s -p "密码: " PASSWORD; then die "读取密码失败"; fi
        printf '\n'
        if [ -z "$PASSWORD" ]; then warn "密码不能为空"; continue; fi
        if [ "$SKIP_VERIFY" = 1 ]; then CRED_OK=1; break; fi
        rc=0
        probe "$USERNAME" "$PASSWORD" || rc=$?
        if [ "$rc" -eq 0 ]; then CRED_OK=1; ok "凭据验证通过"; break; fi
        warn "验证失败：$(probe_reason "$rc")"
        if [ "$attempt" -eq 3 ]; then
            die "三次都失败。确认 Sunshine 正在运行、端口正确（当前 $BASE_URL）后可加 --port=<port> 重试"
        fi
        PASSWORD=""
    done
fi
[ "$CRED_OK" = 1 ] || die "没有可用的凭据，已中止"

# --- 落盘：先校验安装包完整，再动目标目录 ---
for f in "${BIN_FILES[@]}"; do
    [ -f "$BIN_SRC/$f" ] || die "安装包缺少 bin/$f"
done

mkdir -p "$BIN_DIR" "$CFG_DIR" "$DATA_DIR" "$UNIT_DIR"
for f in "${BIN_FILES[@]}"; do
    install -m 755 "$BIN_SRC/$f" "$BIN_DIR/$f"
done
ok "已安装可执行文件到 $BIN_DIR"

# 密码走环境变量而不是 argv：避免在 ps / 审计日志里出现
SGS_SECRET_USER="$USERNAME" SGS_SECRET_PASS="$PASSWORD" "$PY" - "$SECRET" <<'PY'
import json, os, sys, tempfile

path = sys.argv[1]
data = {"username": os.environ["SGS_SECRET_USER"],
        "password": os.environ["SGS_SECRET_PASS"]}
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".secret.")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False)
        fh.write("\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)
except BaseException:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise
PY
ok "已写入 $SECRET（0600）"

CONFIG_EXISTED=0
[ -f "$CONFIG" ] && CONFIG_EXISTED=1
if [ "$CONFIG_EXISTED" = 1 ] && [ "$KEEP_URL" = 1 ]; then
    ok "保留 $CONFIG 里已有的 api.base_url（--keep-url）"
else
    "$PY" - "$CONFIG" "$BASE_URL" <<'PY'
import json, os, sys, tempfile

path, url = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as fh:
        cfg = json.load(fh)
except Exception:
    cfg = {}
if not isinstance(cfg, dict):
    cfg = {}
api = cfg.get("api")
if not isinstance(api, dict):
    api = {}
    cfg["api"] = api
api["base_url"] = url
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".config.")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(cfg, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    os.replace(tmp, path)
except BaseException:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise
PY
    if [ "$CONFIG_EXISTED" = 1 ]; then
        ok "已更新 $CONFIG 的接口地址"
    else
        ok "已生成 $CONFIG（其余项用内置默认值）"
    fi
fi

# --- 手动纳入的条目（--add）：写进 sources.manual.include_names ---
if [ ${#ADD_ENTRIES[@]} -gt 0 ]; then
    for entry in "${ADD_ENTRIES[@]}"; do
        [ -n "$entry" ] || continue
        "$BIN_DIR/sunshine-game-sync" --add "$entry" || die "登记手动条目失败：$entry"
    done
    ok "已登记 ${#ADD_ENTRIES[@]} 个手动纳入的条目（详情：sunshine-game-sync --list-shortcuts）"
fi

# --- systemd 单元 ---
# python 解释器路径与安装时检查 Pillow 的那个保持一致；路径加引号以防 HOME 带空格
cat > "$UNIT" <<EOF
[Unit]
Description=Sunshine 游戏列表自动同步
Documentation=https://github.com/
After=graphical-session.target app-dev.lizardbyte.app.Sunshine.service
PartOf=graphical-session.target

[Service]
Type=simple
# 稍等桌面会话与 Sunshine 就绪
ExecStartPre=/bin/sleep 5
ExecStart="$PY" "%h/.local/bin/sunshine-game-sync" --watch
Restart=on-failure
RestartSec=10
Nice=10

[Install]
WantedBy=graphical-session.target
EOF
# 先把可能还在跑的服务停掉：服务一启动就会同步一次，会抢在下面的 dry-run 预览之前
# 把"新增"写掉，让预览永远显示"未变"。
if have_user_systemd; then
    systemctl --user stop sunshine-game-sync.service 2>/dev/null || true
fi

# --- 首次同步 ---
say ""
if [ "$NO_SYNC" = 1 ]; then
    say "跳过首次同步（--no-sync）。稍后可运行：sunshine-game-sync --dry-run / --once"
elif ask "现在把已安装的游戏同步到 Sunshine 吗？（强制，正在串流也会立即应用）"; then
    say "${c_dim}--- dry-run 预览 ---${c_off}"
    if ! "$BIN_DIR/sunshine-game-sync" --dry-run; then
        warn "dry-run 失败（见上面的报错），跳过写入；服务会在后台重试"
    elif ask "确认写入 Sunshine？（正在串流也会立即应用，可能中断当前会话）"; then
        if "$BIN_DIR/sunshine-game-sync" --once --force; then
            ok "已强制执行一次同步"
        else
            warn "同步失败（安装本身已完成，服务会在后台重试；也可稍后手动 sunshine-game-sync --once --force）"
        fi
    else
        say "已跳过手动同步（服务启动后仍会自动同步一次）；也可稍后运行：sunshine-game-sync --once"
    fi
else
    say "已跳过手动同步（服务启动后仍会自动同步一次）；也可稍后运行：sunshine-game-sync --once"
fi

# --- 注册并启动服务（放在首次同步之后，避免服务抢跑）---
say ""
systemctl --user daemon-reload || die "systemctl --user daemon-reload 失败"
if ! systemctl --user enable --now sunshine-game-sync.service; then
    warn "服务启动失败，最近日志："
    journalctl --user -u sunshine-game-sync.service -n 15 --no-pager || true
    die "安装未完成（文件已就位，修好后可 systemctl --user enable --now sunshine-game-sync.service）"
fi
sleep 2
if systemctl --user is-active --quiet sunshine-game-sync.service; then
    ok "服务已启用并运行"
else
    warn "服务没有保持运行，查看：journalctl --user -u sunshine-game-sync.service -e"
fi

say ""
say "${c_grn}安装完成${c_off}（版本 $(cat "$ROOT/VERSION" 2>/dev/null || echo dev)）"
if [ -x "$BIN_DIR/sunshine-game-sync" ]; then
    case ":${PATH:-}:" in
        *":$BIN_DIR:"*) : ;;
        *) warn "$BIN_DIR 不在 PATH 里，下面命令若提示 command not found，请写完整路径 $BIN_DIR/..." ;;
    esac
fi
say "  状态：  sunshine-game-sync --status"
say "  手动同步：sunshine-game-sync --once"
say "  移除导入：sunshine-game-sync --remove-all"
say "  卸载：  bash install.sh --uninstall"
say "          或 sunshine-game-sync --uninstall（安装包不在手边时也能卸；--purge 连配置数据一起删）"
say ""
say "提示：Moonlight 的封面有缓存，新增游戏后重连一次才会刷新。"
