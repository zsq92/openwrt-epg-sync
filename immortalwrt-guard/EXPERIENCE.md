# ImmortalWrt + rtp2httpd：EPG 质量门禁落地经验

> 分支定位：本分支不替换 `openwrt-epg-sync` 的上游实现，只记录一套在 **ImmortalWrt 25.12.2 / rtp2httpd** 上已实测落地的轻量方案，供同环境复用。
> 核心思路：不部署 Python 运行时，吸收 `openwrt-epg-sync` 的三点设计，用纯 POSIX sh 给现有 EPG 更新脚本加一道「质检 + 回退 + 分发」门禁。

## 1. 环境前提（实测）

| 项目 | 实际情况 |
|---|---|
| 系统 | ImmortalWrt 25.12.2，`/overlay` 约 7.3 GB 空闲 |
| 已有工具 | `sh` / `bash`、`curl`、`wget`、`awk`、`sed`、`gzip`、`md5sum`、`sha256sum`、`base64 -w0`、`sort`、`cut`、`cron`、`logger` |
| **缺失** | `python3` / `python`、`coreutils-stat`（无 `stat`）、`coreutils-timeout`（无 `timeout`） |
| EPG 服务 | `rtp2httpd` 监听 5140，已有 `/usr/bin/rtp2httpd-epg-update`（下载 + 按 `idmap.tsv` 裁剪 + 生成 `idmap.tsv`），原 cron `30 4 * * *` |
| 上游通道 | 单通道 `https://gh-proxy.org/https://raw.githubusercontent.com/sumingyd/xml/main/epg.xml.gz` |

`openwrt-epg-sync` 的 README 要求 `python3-3.11` 全套 + `coreutils-stat` + `coreutils-timeout`。
在缺少 Python 的设备上整套搬过来，需要额外安装运行时并长期跟随其版本，收益不抵维护成本；因此**只借鉴设计，不引入运行时**。

## 2. 吸收的三点设计

| 上游 `openwrt-epg-sync` 的设计 | 本分支的轻量实现 |
|---|---|
| 数据驱动调度：按当前 EPG 剩余覆盖小时数决定要不要更新，而非机械定时 | `rtp2httpd-epg-guard` 每 30 分钟算一次 `remain`，< 48h 且距上次成功 ≥ 20h 才更新；≥ 30h 强制更新兜底 |
| 一条命令看健康度：`epgctl.py status` | `rtp2httpd-epg-guard status` 一行输出余量、节目数、基线环比、频道数、当天覆盖、文件时间、GitHub 推送状态、告警项 |
| 只增不减 + 全程降级：新增校验默认只告警不阻断，保留一键回滚 | `ENFORCE=0`，指标不达标只记 WARN；仅结构损坏强制回退；`rtp2httpd-epg-guard rollback` 一键回滚 |

## 3. 架构与文件清单

```
cron */30 * * *  ──>  rtp2httpd-epg-guard  ──>  rtp2httpd-epg-update（原脚本不改）
                            │                         │
                            ├─ 余量/间隔判断            ├─ 下载 + 裁剪 + 生成 idmap.tsv
                            ├─ 备份 epg + idmap         └─ 覆盖 /etc/rtp2httpd/epg.xml
                            ├─ 结构/指标质检
                            ├─ 崩溃自动回退 / WARN 告警
                            └─ 质检通过后 gzip 并推 GitHub
```

| 文件 | 作用 |
|---|---|
| `/usr/bin/rtp2httpd-epg-guard` | 门禁主脚本（包装原 updater，不修改其主体） |
| `/etc/rtp2httpd/epg-service.conf` | 阈值与开关 |
| `/etc/rtp2httpd/epg-github.token` | 仅该仓库 Contents 写权限的 PAT，`chmod 600`（本分支不含真实 token） |
| `/etc/rtp2httpd/epg_backups/` | 最近 3 份通过质检的 `epg.xml` + `idmap.tsv`，以及 `.baseline` / `.last_run` / `.last_push` |
| `/etc/rtp2httpd/epg-service.log` | 运行、告警、回退、推送日志，同时写 syslog |
| `/usr/bin/epg-sync` | 手动一键触发，内部执行 `rtp2httpd-epg-guard force` |

子命令：`run`（cron 默认）、`force`（跳过余量检查强制跑）、`status`（一行诊断）、`rollback`（手动回退）。

## 4. 质检规则与基线

实测基线（2026-12-29）：179 频道 / 23400 条节目 / 当天 4897 条覆盖 176 频道 / 剩余覆盖 81h。

```sh
MIN_PROGRAMMES=10000          # 节目总数下限
MIN_CHANNELS=150              # 频道数下限
MIN_TODAY_PROGRAMMES=2500     # 当天节目数下限
MIN_TODAY_CHANNELS=120        # 当天有节目的频道数下限
MAX_DROP_PERCENT=35           # 与上一版基线相比的最大跌幅 %
REFRESH_THRESHOLD_HOURS=48    # 覆盖余量低于此值才更新
MIN_INTERVAL_HOURS=20         # 两次成功更新的最小间隔
MAX_INTERVAL_HOURS=30         # 超过此间隔强制更新
KEEP_BACKUPS=3
ENFORCE=0                     # 0=只告警不阻断；1=WARN 也回退
PUSH_GITHUB=1
```

**崩溃性损坏始终强制回退**（不受 `ENFORCE` 影响）：文件为空、缺 `<tv` 或 `</tv>`、频道 < 10、节目 < 1000、无 `stop` 时间。
`WARN` 只记录日志并继续分发，保证「只增不减」的降级策略。

## 5. 关键实现细节

1. **不用 `date -d "<YYYYMMDDHHMMSS>"`**：BusyBox `date` 只支持 `date -d @epoch`，不支持解析日期字符串。用 `awk` 自行把墙钟时间转成可比 epoch；当前时间与 XMLTV 时间同为 `+0800` 墙钟，时区偏移在相减时抵消。
2. **一次扫描出全部指标**：单个 `awk` 同时统计 `<channel>`、`<programme>`、当天节目、当天频道、最大 `stop`，避免多次 `grep` 扫 8 MB XML。
3. **内容比对用 `md5sum` 而非 `stat`**：绕开 BusyBox 无 `stat` 的限制；`.last_push` 记录已推送的 EPG md5，实现幂等。
4. **gzip 固定头**：`gzip -9 -n -c` 不写 mtime，保证同样内容的压缩结果可复现。
5. **大 payload 走文件**：GitHub Contents API 的 base64 约 800 KB，不能直接拼命令行，写到临时 JSON 后 `curl --data-binary @file`。
6. **epg 与 idmap 成对备份/回滚**：`rtp2httpd-playlist-update` 会依据 `idmap.tsv` 重写播放列表 `tvg-id`，只回滚 `epg.xml` 会造成映射错位。

## 6. 实测验证记录

| 场景 | 结果 |
|---|---|
| 首次强制更新 | 179 频道 / 18268 节目，质检通过并推 GitHub（615827 B），远端解压 md5 与路由 `epg.xml` 逐字节一致 |
| 余量充足时的 cron | `skip: coverage 57h >= 48h`，不重复拉取 |
| 人为调低阈值触发 WARN | 日志记 `WARN low_progs`，未回退、未中断播放，GitHub 推送因内容未变跳过 |
| `rollback` 冒烟测试 | 恢复备份并重启 rtp2httpd，`status` 回到 `OK` |
| 上游数据更新后再次 force | 179 频道 / 23400 节目 / 覆盖 81h，质检通过并推 GitHub（751831 B） |
| 手动一键脚本（路由 + Windows） | 均实测跑通，exit code 0 |

## 7. 踩坑清单

| 坑 | 表现 | 解法 |
|---|---|---|
| 中文经 plink/Windows 终端转码 | 在路由命令行直接 `grep "辽宁卫视4K"` 匹配不到，误判「该台无 EPG」 | 模式串 base64 传过去，`base64 -d > /tmp/pat && grep -f` |
| 上游更新与播放列表顺序 | 先 `playlist-update` 再 `epg-update` 会漏掉新 `tvg-id` | `epg-update` 读本地 `playlist.m3u`，须先 `epg-update` 再 `playlist-update` |
| gh-proxy.org 短时缓存 | 刚推完 GitHub，不带参数的 raw URL 仍返回旧 `epg.xml.gz` | 验证时加 `?cb=<时间戳>` 绕缓存；桌面客户端会有几分钟延迟 |
| gzip 时间戳 | 同内容每次压缩字节不同，产生无意义 diff | `gzip -9 -n` |
| 双写冲突 | 仓库原 GitHub Action 与路由 guard 同时推 `epg.xml.gz`，一天两次覆盖 | 删除 Action，保留路由 guard 为唯一写入方 |
| 台标缺失 | `tvg-logo` 指向 `raw.githubusercontent.com`，国内间歇 503；另有 3 个源文件不存在 | 台标下载到路由 `/www/logos/`，文件名哈希化，全部改本地地址（另案经验） |
| 无 Python 无 stat | `openwrt-epg-sync` 无法直接运行 | 纯 sh + md5sum 方案 |

## 8. 复用步骤

1. 确认路由已有可用的 `/usr/bin/rtp2httpd-epg-update`（或按其上游裁剪逻辑改造）。
2. 上传 `rtp2httpd-epg-guard` 到 `/usr/bin/`，`chmod 755`；上传 `epg-service.conf` 到 `/etc/rtp2httpd/`，按需调整阈值。
3. 生成仅目标仓库 `Contents: write` 权限的 PAT，存到 `/etc/rtp2httpd/epg-github.token`，`chmod 600`；不推送该 token，不在脚本里硬编码。
4. 备份原 crontab，把 `30 4 * * * /usr/bin/rtp2httpd-epg-update` 替换为 `*/30 * * * * /usr/bin/rtp2httpd-epg-guard`，重启 cron。
5. 执行 `rtp2httpd-epg-guard force` 做首次全链路验证，再用 `status` 看健康度；确认远端与本地 md5 一致后，停用任何其它会写同一目标文件的定时任务。

## 9. 已知边界

- 上游下载为单通道 `gh-proxy.org`；若它故障，guard 会告警并保留上一版 EPG（节目单不会空白），但没有直连 GitHub 的备用通道。
- 不修复 `supzhang/epg` 那类 2023 年失效的 19 个爬虫，也不提供 DIYP JSON 接口；定位是「现有可靠上游 + 本地质量门禁」。
- PAT 以明文存于路由（权限 600），需按使用周期轮换。
