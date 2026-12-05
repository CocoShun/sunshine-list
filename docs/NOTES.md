# sunshine-game-sync

把 lg 上「已安装」的游戏自动同步到 Sunshine 的应用列表，并给每个游戏生成 600×900 封面。

- 主机：lg（Bazzite，Steam Game Mode）
- 代码位置（lg）：`/var/home/lg/.local/bin/sunshine-game-sync`
- 本机源码副本：`/var/home/unraid/Documents/sunshine-list/sunshine-game-sync`

## 数据来源与「已安装」判定

| 来源 | 判定方式 |
| --- | --- |
| Steam | `<库>/steamapps/appmanifest_*.acf` 中 `StateFlags & 4` 且 `SizeOnDisk > 0`，并按 appid/名称黑名单剔除 Proton、Steam Linux Runtime、Steamworks 等工具 |
| Unifideck | `shortcuts.vdf` 中 `Exe` 指向 `unifideck-launcher`、且 `tags` 里没有 `Not Installed`；跳过 `ACTION=auth` 的商店登录器（Battle.net / Ubisoft Connect 等） |
| RomM | `romm_sync.db` 的 `rom_installs` 关联 `roms`，要求 ROM 文件存在且 `launchable=1`（读库前先复制 db/-wal/-shm，避免锁） |
| 手动 non-Steam | `shortcuts.vdf` 里其余快捷方式：`Exe` 以 `.exe` 结尾或路径含 `/games/` 视为游戏；`flatpak` / `.AppImage` / 名称命中启动器黑名单（Chrome、Heroic、RetroDECK、Ryujinx、rpcs3、shadPS4、kyty、wiliwili…）的一律不收 |

启动命令分两类：

```
# 真 Steam 游戏：Steam 自己拉起并隐藏大屏，画面正常
steam steam://rungameid/<unsigned appid>

# 非 Steam 快捷方式（unifideck / RomM / 手动添加）：导航到详情页 + 自动按手柄 A
/home/lg/.local/bin/sunshine-open-details <unsigned appid>
```

`sunshine-open-details` 做的事：`steam steam://nav/games/details/<id>` 让大屏落到该游戏详情页，
再由一个 systemd 定时器（独立 cgroup，不会被 Sunshine 的进程回收带走）调用
`sunshine-send-pad a` 按一次手柄 A——代替玩家"按 A 开始"。按下后扫 `console_log.txt` 里本次新增的
`GameAction [AppID <id>]`，没出现才补按一次（最多 2 次、间隔 12 秒）。

⚠️ 不要改成"多次快速重试"：Steam 启动过程中 A 键等价于 Stop，多按会把刚起来的游戏顶掉并重开，
表现就是"游戏重复启动"（2026-12-01 实测踩过）。

注意：游戏模式下 **键盘回车没用**（注入的 KEY_ENTER 能到 libinput，但 Steam 大屏毫无反应），
必须用虚拟手柄的 BTN_SOUTH；`sunshine-send-key` 只对 X11 程序有效，留作调试用。

为什么非 Steam 不能直启：这台机器的 Steam 客户端用 `steam://rungameid` 唤起非 Steam 快捷方式会报
`steamid.cpp (696) : Unknown GameID type`（快捷方式 appid 全部带 bit31），`steam -applaunch` 又会被截成
24 位；而绕过 Steam 直启时进程和窗口都能起来，但 Bazzite 游戏模式下 gamescope 只显示 Steam 客户端自己
放行的画面，外部窗口永远被大屏盖住（实测设置 `GAMESCOPECTRL_BASELAYER_*` / `STEAM_GAME` 属性均无效）。
所以非 Steam 条目改成"点一下 → 大屏落到游戏详情页（Play 已高亮）→ 手柄按 A 开始"。

应用条目带 `"auto-detach": true`：Steam 把请求转交给已运行的客户端后立即退出，Sunshine 的 5 秒「graceful exit → 视为 detached」机制会保持串流会话不被关闭。

## 排除特定游戏

三种写法，命中任意一条就不会出现在 Sunshine 里（已在列表里的会在下次同步时被移除）：

```bash
sunshine-game-sync --exclude "PRAGMATA"      # 按名字（可重复）
sunshine-game-sync --exclude 3446167282      # 按 appid（Steam appid 或快捷方式的无符号 appid）
sunshine-game-sync --exclude "shortcut:3446167282"   # 按内部 key
sunshine-game-sync --unexclude "PRAGMATA"    # 撤销
sunshine-game-sync --exclude-list            # 查看当前名单
```

也可以直接编辑 `~/.config/sunshine-game-sync/config.json` 的 `exclude` 段：

```json
"exclude": {
  "names": ["PRAGMATA"],
  "name_regex": ["^Demo ", "Playtest$"],
  "appids": [],
  "keys": []
}
```

名字按「去重后、加前缀前」的原始名称匹配，大小写不敏感。

## 封面

优先级：Steam `grid/<appid>p.*`（用户在 Steam 里改封面就改这里，脚本会跟随更新）→ 快捷方式自定义 icon → `grid/<appid>_icon.*` → `grid/<appid>.*` → 来源自带（Steam 本地 `librarycache`、Steam CDN、RomM `covers/<rom_id>.png`）→ 占位图。

输出统一 600×900 PNG：前景等比完整放入，剩余部分用同一张图放大 + 高斯模糊 + 亮度 0.85 铺满。文件位于 `~/.local/share/sunshine-game-sync/art/`，**不会写入 Steam 的 grid 目录**。

## 同步方式

全程走 Sunshine REST API（`https://127.0.0.1:47891`），不直接写 `apps.json`：

- `GET /api/apps` 取现状
- 新增 `POST /api/apps`（index = -1）、更新 `POST /api/apps`（真实 index）、删除 `DELETE /api/apps/<index>`
- 每次写之前把 `~/.config/sunshine/apps.json` 备份到 `~/.local/share/sunshine-game-sync/backups/`，保留 5 份

以应用名为键管理；同名但不在纳管清单里的条目只「认领」不覆盖。

## 实时监听

systemd 用户服务 `sunshine-game-sync.service`（`WantedBy=graphical-session.target`）：

- inotify 监听：各 Steam 库的 `steamapps`、`steamapps/common`、`userdata/141504788/config`、`config/grid`、unifideck 数据目录、romm-tender 数据目录
- 4 秒去抖；另有 300 秒兜底全量重扫

## 常用命令（在 lg 上）

```bash
sunshine-game-sync --dry-run     # 只看计划，不改任何东西
sunshine-game-sync --once        # 立刻同步一次
sunshine-game-sync --status      # 查看纳管条目与 Sunshine 现状
sunshine-game-sync --remove-all  # 删除脚本创建的全部条目（保留配置）
sunshine-game-sync --remove-all --purge   # 连 state/art/secret 一起删
sunshine-game-sync passwd        # 更新 Sunshine Web 密码
sunshine-game-sync --exclude-list           # 排除名单
sunshine-game-sync --exclude "游戏名"        # 加入排除
sunshine-game-sync --unexclude "游戏名"      # 移出排除
systemctl --user {status,restart,stop} sunshine-game-sync.service
journalctl --user -u sunshine-game-sync.service -f
```

## 配置文件

- `~/.config/sunshine-game-sync/config.json`：API 地址、来源开关、排除名单、封面参数、监听节流
- `~/.config/sunshine-game-sync/secret.json`（0600）：Sunshine Web 的用户名/密码（Sunshine 只支持单账号，沿用现有 Web 凭据）
- `~/.local/share/sunshine-game-sync/state.json`：纳管清单（应用名 → 来源、命令、封面指纹）

## 回滚

```bash
systemctl --user disable --now sunshine-game-sync.service
sunshine-game-sync --remove-all
cp ~/.local/share/sunshine-game-sync/backups/apps.json.<时间戳>.bak ~/.config/sunshine/apps.json
systemctl --user restart app-dev.lizardbyte.app.Sunshine.service
```
