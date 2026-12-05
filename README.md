# Sunshine 游戏列表自动同步

当前版本 **1.0.5**（2026-12-04）。把 **Steam 里"已安装"的游戏**（含 Unifideck 装的第三方游戏、RomM 装的 ROM、手动添加的非 Steam 快捷方式）自动同步到 **Sunshine 的游戏列表**，每个游戏都有封面。新增或删除游戏后几秒内自动更新，不需要重启 Sunshine。

- 常驻一个用户级 systemd 服务，监听 Steam / Unifideck / RomM 的数据目录（inotify，4 秒去抖）+ 5 分钟兜底轮询
- 封面统一生成 600×900 PNG（前景完整显示 + 同图模糊铺底），来自 Steam grid、商店图、RomM 自带封面，绝不修改 Steam 的图片目录
- 通过 Sunshine 的 HTTP API 热更新，Sunshine 是 `apps.json` 的唯一写入者，脚本不直接编辑该文件
- 你原有的手工条目（Desktop、MoonDeckStream、USBIP 等）原样保留，只增删脚本自己导入的游戏

---

## 环境要求

| 项 | 要求 |
|---|---|
| 系统 | Bazzite / SteamOS / 任意带 systemd 的 Linux 桌面（脚本只用用户级权限，不需要 sudo） |
| Sunshine | 已安装并能在 Web 界面登录（默认 <https://主机:47990>） |
| Python | `python3` + `Pillow`（安装脚本会检测，缺失时询问是否用 pip 装） |
| Steam | 游戏模式或桌面模式均可，需有 `~/.local/share/Steam` |

可选：`Unifideck` 插件（第三方商店游戏）、`romm-tender` 插件（RomM 同步的 ROM）、手动添加到 Steam 的非 Steam 快捷方式。

## 安装

把 `sunshine-game-sync-install.sh` 传到目标机器，然后：

```bash
bash sunshine-game-sync-install.sh
```

也可以从源码包安装（内容与单文件安装包完全一致，方便改代码后重打包）：

```bash
tar xf sunshine-game-sync-src-1.0.5.tar.gz && cd sunshine-game-sync-1.0.5
bash install.sh
```

改完代码后用 `bash pack.sh` 重新生成 `dist/sunshine-game-sync-install.sh`。

安装过程会做这些事：

1. 检查 `python3` 和 `Pillow`（缺 Pillow 会问你是否现在装）；
2. 从 `~/.config/sunshine/sunshine.conf`（flatpak 版是 `~/.var/app/dev.lizardbyte.app.Sunshine/config/sunshine/`）的 `port=` 推断 Web 地址（HTTPS = port+1，默认 47990）；
3. **要求输入 Sunshine Web 的用户名和密码**并当场验证（已经装过且密码有效时会直接沿用，不再打扰；没有交互终端时用 `SGS_USER`/`SGS_PASS` 环境变量提供）；
4. 把可执行文件装到 `~/.local/bin`，配置写到 `~/.config/sunshine-game-sync`（`secret.json` 权限 0600）；
5. 跑一次 `--dry-run` 给你看要加/删什么，确认后**强制执行一次同步**（`--once --force`）：即使此刻正在串流也会立即写入并应用，不再被"暂缓同步"挡住；
6. 最后注册并启动 systemd 用户服务 `sunshine-game-sync.service`（放在同步之后，避免服务抢先同步把预览变成"未变"），此后后台自动同步。

常用参数：

```bash
bash install.sh --yes            # 所有询问一律回答是（凭据仍要提供）
bash install.sh --no-sync        # 跳过安装器里的这次同步（服务启动后仍会自动同步一次）
bash install.sh --port=47890     # 手动指定 Sunshine 的 port（HTTPS 用 port+1）
bash install.sh --keep-url       # 升级时保留 config.json 里已有的 api.base_url
bash install.sh --skip-verify    # 写入凭据但不校验（无 GUI/无人值守时配合环境变量用）
bash install.sh --add "RetroDECK" --add "shadPS4.AppImage"   # 手动纳入 non-Steam 游戏（可重复）
bash install.sh --uninstall      # 卸载
SGS_USER=sunshine SGS_PASS='密码' bash install.sh --yes --skip-verify   # 完全无人值守
```

> 忘记 Sunshine 密码：`sunshine --creds 用户名 新密码` 重设后再安装。

## 安装完怎么用

装好后**不需要额外操作**：在 Moonlight 里点游戏即可。

- 真 Steam 游戏 → 直接拉起，画面正常；
- 非 Steam 快捷方式（Unifideck / RomM / 手动添加）→ 先"回首页 → 进该游戏详情页"，再自动"按 A"开始，等几秒就进游戏。先回首页这一步是必须的：已经停在同一张详情页上时，再导航到同一页是空操作，焦点可能停在别处（比如页面被滚到了下半部分），这时按 A 什么都不会发生。

新增/卸载游戏后，服务会在几秒内更新列表；Moonlight 的封面有缓存，**重连一次**才会看到新封面。

## 命令速查

```bash
sunshine-game-sync --status        # 看纳管了哪些游戏、封面来源、是否与 Sunshine 一致
sunshine-game-sync --dry-run       # 只算不写，显示"新增/更新/移除/未变"
sunshine-game-sync --once          # 立刻同步一次
sunshine-game-sync --watch         # 前台常驻（服务里用的就是这个）
sunshine-game-sync --remove-all    # 把脚本导入的条目从 Sunshine 全部移除（手工条目不动）
sunshine-game-sync --list-shortcuts # 列出 Steam 的 non-Steam 快捷方式（flatpak/AppImage…）及是否会被纳入
sunshine-game-sync --add 名字       # 手动纳入某个 non-Steam 快捷方式（精确名，忽略大小写，可多次）
sunshine-game-sync --exclude 名字  # 排除某个游戏（名字 / appid / key 都行，可多次）
sunshine-game-sync --exclude-list  # 看当前排除名单
sunshine-game-sync --unexclude 名字
sunshine-game-sync passwd          # 改保存的 Sunshine 密码
sunshine-game-sync --auto-confirm off   # 关闭"详情页自动按 A"（on 打开，status 查看）
systemctl --user status sunshine-game-sync      # 服务状态
journalctl --user -u sunshine-game-sync -f      # 实时日志
```

## 配置

`~/.config/sunshine-game-sync/config.json`（首次安装只写 `api.base_url`，其余项缺省时用内置默认值，改完重启服务生效）：

```jsonc
{
  "api": { "base_url": "https://127.0.0.1:47990", "timeout": 15 },
  "sources": {
    "steam":     { "enabled": true, "exclude_appids": [], "exclude_name_regex": "", "include_appids": [] },
    "unifideck": { "enabled": true, "exclude_name_regex": "" },
    "romm":      { "enabled": true },
    "manual":    { "enabled": true, "deny_name_regex": "", "include_name_regex": "", "include_names": [] }
  },
  "exclude": { "names": [], "name_regex": [], "appids": [], "keys": [] },
  "art":   { "width": 600, "height": 900, "blur_radius": 40, "background_brightness": 0.85, "allow_download": true },
  "watch": { "debounce_seconds": 4, "poll_seconds": 300, "defer_while_streaming": true, "stream_retry_seconds": 5 },
  "naming": { "prefix": "" }
}
```

- `sources.*.enabled`：关掉某个来源，它导入的条目会在下次同步时被移除。
- `art.allow_download`：没有本地封面时是否允许从网络抓图（关掉就只用本地图与占位图）。
- `naming.prefix`：给导入的游戏名加前缀，便于和手工条目区分。
- `watch.defer_while_streaming`：正在串流时暂缓写入（默认开）。见下面 FAQ"串流中装/删游戏会断流"。
- `sources.manual.include_names`：精确纳入的名字列表（忽略大小写），由 `--add` 写入。它和 `include_name_regex` 一样，会绕过"看起来不像游戏"的判断和 `deny_name_regex` 黑名单。

### 手动纳入 non-Steam 游戏（flatpak / AppImage）

在 Steam 里"添加非 Steam 游戏"的条目，如果启动程序是 flatpak、AppImage、`.desktop` 这类，自动规则可能判定"不像游戏"而跳过（`Exe` 不是 `.exe`、也不在 `/games/` 下）。两条路把它加回来：

```bash
sunshine-game-sync --list-shortcuts          # 先看名字和当前判定（✔ 纳入 / ✘ 跳过）
sunshine-game-sync --add "shadPS4.AppImage"  # 按名字登记（精确匹配，忽略大小写）
sunshine-game-sync --once                    # 立刻同步一次
```

- 这些条目和其它 non-Steam 游戏一样：**经 Steam 详情页启动**（先回首页 → 进详情页 → 自动按 A），不会绕过 Steam 直启，否则游戏模式下窗口会被大屏盖住；
- `--add` 只写配置，不动 Sunshine；`--once` 才落地。重装时也可以 `bash install.sh --add "名字"` 一步到位；
- 名字就是 Steam 快捷方式的显示名（`--list-shortcuts` 第二列），改名后要重新 `--add` 新名字或同步配置；
- 想批量用正则：`sources.manual.include_name_regex`（如 `"^(RetroDECK|Ryujinx|rpcs3|shadPS4.*)$"`）。

排除某个游戏更推荐用命令行（会自动写进 `exclude` 并立即生效）：

```bash
sunshine-game-sync --exclude "Silent Hill 2"   # 按名字
sunshine-game-sync --exclude 3911305810        # 按 appid
sunshine-game-sync --exclude unifideck:epic:253cd6fdf0404daaa451a8520c85910e  # 按 key
```

## 封面规则

按优先级取第一张可用的图，然后统一渲染成 600×900：

1. `~/.local/share/Steam/userdata/<id>/config/grid/<appid>p.png|jpg|webp`（竖版封面，你在 Steam 里换图标会立刻被用上）
2. 快捷方式的 `icon` 字段
3. `grid/<appid>_icon.*`
4. `grid/<appid>.*`（横版图，居中裁切）
5. 来源自带：Steam `appcache/librarycache/<appid>/library_600x900.jpg`、商店 CDN、RomM 的 `covers/<rom_id>.png`
6. 占位图：深色渐变 + 居中游戏名

输出放在 `~/.local/share/sunshine-game-sync/art/`，**不会**写 Steam 的 grid 目录，也不动你手工条目的封面。

## 目录结构

```
~/.local/bin/sunshine-game-sync          主程序（Python）
~/.local/bin/sunshine-open-details       非 Steam：导航详情页 + 自动按 A
~/.local/bin/sunshine-auto-confirm       按 A 并确认游戏真的被拉起
~/.local/bin/sunshine-send-pad           虚拟手柄（游戏模式下键盘事件进不了 Steam）
~/.local/bin/sunshine-send-key           虚拟键盘（调试用）
~/.local/bin/sunshine-game-launch        直启包装器（保留，当前未使用）
~/.config/sunshine-game-sync/config.json 配置
~/.config/sunshine-game-sync/secret.json 凭据（0600）
~/.config/sunshine-game-sync/auto-confirm 自动按 A 开关（on / off，缺失=on）
~/.local/share/sunshine-game-sync/state.json   纳管清单
~/.local/share/sunshine-game-sync/art/         生成的封面
~/.local/share/sunshine-game-sync/backups/     改 apps.json 前的备份（保留 5 份）
~/.config/systemd/user/sunshine-game-sync.service
```

## 常见问题

**安装时提示验证失败 / 运行时 401**
密码不对或端口不对。确认浏览器能打开 `https://<主机>:<port+1>` 并登录；也可 `sunshine-game-sync passwd` 重设，或用 `--port=` 指定端口。Sunshine 默认 `port=47989`，Web 在 `47990`。

**改完游戏没出现在 Moonlight 里**
先 `sunshine-game-sync --status` 看服务是否同步成功；再重连 Moonlight（封面有缓存）。服务日志：`journalctl --user -u sunshine-game-sync -f`。

**非 Steam 游戏点开后停在详情页**
详情页出现后要等 3 秒自动按 A，个别机器加载慢可在环境变量里调：在服务文件里加 `Environment=SUNSHINE_OPEN_DELAY=5`，然后 `systemctl --user daemon-reload && systemctl --user restart sunshine-game-sync`。

**RomM 游戏装了但没出现在列表里**
romm-tender 某个版本起把数据目录从 `~/homebrew/data/romm-tender` 搬到了 `~/.local/share/romm-tender`，旧目录会留在原地但不再更新。1.0.4 起脚本会两个目录都看、按 `romm_sync.db` 的修改时间挑最新的那个；要强制指定用 `SGS_ROMM_DATA=/path`。判断依据仍是 `rom_installs`（ROM 文件存在且 launchable=1）。

**不想自动按 A**
有些游戏你更愿意自己在详情页上按：`sunshine-game-sync --auto-confirm off` 关掉（之后打开的非 Steam 游戏只停在详情页），`--auto-confirm on` 打开，`--auto-confirm status` 查看。开关存在 `~/.config/sunshine-game-sync/auto-confirm`，只影响之后新打开的游戏，不用重启服务。

**点 A 却启动了"上次游玩"的游戏**
Steam 空闲久了会进待机展示画面（游戏美术图轮播）。在这张画面上按 A 只会把它唤醒，并顺带激活首页默认聚焦的"上次游玩"磁贴——所以会启动不相干的游戏。1.0.2 起改成：先用 1 像素鼠标移动唤醒（不改焦点、不滚动页面），再"回首页 → 进详情页"，最后按 A；连续按之前一定会先看 console_log 有没有 GameAction，最多按 3 次。

**secret.json 里的密码是明文，能用加密凭证吗？**
Sunshine 的 API 只认 HTTP Basic Auth，运行时必须把明文密码交出来，所以"加密"只能做到静态加密。`secret.json` 现在是 0600（只有本人可读），在这个前提下这已经是本机的主要防线。
实测过、没有收益的做法：`systemd-creds --user`（systemd 262 的用户作用域凭据，密钥由 UID+用户名+machine-id 等公开信息派生，只防误拷、不防本机读取；TPM2 只支持系统级凭据，用户级加密会报 `Selected key not available in --uid= scoped mode`）；桌面钥匙串（本机没有 keyring daemon 常驻，且用户服务可能在登录早期就启动，那时钥匙串还没解锁）。真要防"拷走备份就能用"，只能把同步改成系统级服务 + root 管理凭据 + TPM2，架构改动大、固件/安全启动更新后还会失效，默认不做。
实操建议：别把 `~/.config/sunshine-game-sync/` 纳入备份/同步/快照分享；怀疑泄露就 `sunshine --creds <用户名> <新密码>` 改掉，再重跑安装包（旧凭据探测失败会自动提示输入新密码）；脚本和日志不会打印密码。

**为什么非 Steam 游戏不能像 Steam 游戏那样直接启动？**
这个 Steam 客户端对"非 Steam 快捷方式"的 appid（带 bit31）在命令行唤不起来：`steam://rungameid/<id>` 报 `Unknown GameID type`，`steam -applaunch` 会把 id 截成 24 位报 `AppError_9`；而游戏模式下 gamescope 只显示 Steam 自己启动的画面，外部直接拉起的窗口不会显示。所以只能"导航到详情页 + 模拟按 A"，让 Steam 自己去启动。

**串流中安装/卸载游戏，客户端会瞬间断流？**
这是 Sunshine 的行为：`POST /api/apps` 与 `DELETE /api/apps/<i>` 末尾都会 `proc::refresh()`，应用列表一变化，正在运行的会话就被终止（日志里表现为同步写入的同一秒出现 `Process terminated`）；内容一模一样的重复写入同样会断。

所以 1.0.5 起做了两层防护：

- **内容一致就不写**：更新循环先比 `_app_signature()`，一致就跳过（日志打印"跳过更新（Sunshine 里内容已一致）"）；封面重新渲染只写本地 PNG，不再触发列表写入。
- **串流中暂缓写入**：`watch.defer_while_streaming`（默认开），等服务日志出现 `CLIENT DISCONNECTED` / `Process terminated` 后自动补上（每 `watch.stream_retry_seconds` 秒重试一次，默认 5 秒）；期间日志会打印"正在串流，暂缓同步 N 项"。

串流判定只看 Sunshine 日志：`CLIENT CONNECTED` 视为开始，`CLIENT DISCONNECTED` / `Process terminated` 视为结束；再用音频兜底——Sunshine 推流时会把默认 sink 切到 `sink-sunshine-stereo`，会话结束时切回本地，sink 已切回就认为结束了；日志说 connected 但超过 6 小时没有任何新事件的，按已结束处理。

1.0.4 及以前靠 `ss` 找 TCP/UDP 套接字，实测 `ss -u` 不带 `-a` 看不到 Sunshine 的 UNCONN 套接字、串流时也没有 TCP 控制连接，180 秒后就把在途会话误判成"已结束"——串流超过 3 分钟被同步掐断正是这个原因。

需要立刻生效可加 `--force`（会中断当前串流）：`sunshine-game-sync --once --force`。

**RomM 游戏启动失败**
如果日志里是 `Find emulator: no valid path found for emulator: RYUBING` 或 `Permission denied`，属于 RetroDECK 侧的模拟器/权限问题，不是本脚本；脚本只负责把它列进 Sunshine 并带上封面。

**会不会影响我原有的条目？**
不会。脚本只增删/更新 `state.json` 里记录的自己导入的条目；手工条目（Desktop、USBIP 等）只读不写。同名但不在纳管清单里的条目会被"认领"而不是覆盖。

## 卸载

```bash
bash install.sh --uninstall        # 有安装包时
sunshine-game-sync --uninstall     # 安装包丢了也能卸（装在 ~/.local/bin 的程序自带）
```

两者都会停服务、删单元与脚本，并询问是否把导入的条目从 Sunshine 移除；`--uninstall --purge` 会连同配置（含密码）与封面缓存一起删掉。不删配置时重装可直接复用凭据。

## 已知限制

- 只支持单用户、用户级 systemd 会话（Bazzite 上正好是 `graphical-session.target`）。
- 非 Steam 条目的"自动按 A"依赖注入虚拟手柄，需要当前用户在 `input` 组（Bazzite 默认满足）。
- Unifideck 在 Python 3.15 上曾因版本白名单拒绝启动（`No Python 3.10+ interpreter found`），已在本机修补；若插件升级后复发，改 `py_modules/unifideck/launcher/proton/infrastructure/selector.py` 的版本白名单即可。
