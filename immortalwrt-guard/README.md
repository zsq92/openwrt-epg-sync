# ImmortalWrt EPG Guard（经验分支）

本目录是 `guard-experience` 分支的实操产出，配套完整复盘见 [EXPERIENCE.md](EXPERIENCE.md)。

**适用环境**：ImmortalWrt / OpenWrt + `rtp2httpd` + `python3` 未安装（无 `coreutils-stat`）。
**零新增依赖**：仅用系统自带 `sh / awk / curl / gzip / md5sum / base64`。

| 文件 | 说明 |
|---|---|
| `EXPERIENCE.md` | 完整项目经验：环境核实、设计取舍、阈值、验证记录、踩坑清单、复用步骤 |
| `rtp2httpd-epg-guard` | 门禁主脚本，部署到 `/usr/bin/rtp2httpd-epg-guard` |
| `epg-service.conf` | 阈值与 GitHub 目标配置样例（部署到 `/etc/rtp2httpd/epg-service.conf`，按需改 `REPO` / `BRANCH`） |
| `epg-sync.sh` | 手动触发脚本，部署到 `/usr/bin/epg-sync`，内部跑 `guard force` |

快速上手：

```sh
# 1. 放置脚本
cp rtp2httpd-epg-guard /usr/bin/ && chmod 755 /usr/bin/rtp2httpd-epg-guard
cp epg-service.conf /etc/rtp2httpd/ && chmod 644 /etc/rtp2httpd/epg-service.conf
cp epg-sync.sh /usr/bin/epg-sync && chmod 755 /usr/bin/epg-sync

# 2. 放置仅目标仓库 Contents:write 权限的 PAT（本分支不含 token）
#    chmod 600 /etc/rtp2httpd/epg-github.token

# 3. 替换 cron
sed -i 's|^30 4 \* \* \* /usr/bin/rtp2httpd-epg-update$|*/30 * * * * /usr/bin/rtp2httpd-epg-guard|' /etc/crontabs/root
/etc/init.d/cron restart

# 4. 首次全链路验证与日常诊断
epg-sync
rtp2httpd-epg-guard status
```

> 不含任何 PAT、SSH 密码或内网设备凭据；`epg-sync.sh` 为路由侧脚本，Windows 侧一键调用请自行按需配置 SSH。
