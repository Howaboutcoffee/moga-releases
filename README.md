# Moga Linux 发行

这里提供 Moga 安装入口和公开发行包。当前版本支持 Linux amd64 和 systemd。arm64 请使用 v0.1.3。可安装版本见 [Releases](https://github.com/Howaboutcoffee/moga-releases/releases)。

安装包可直接下载，无需 GitHub Token。

```sh
curl -fsSLo install-moga.sh https://raw.githubusercontent.com/Howaboutcoffee/moga-releases/main/install.sh && sudo bash ./install-moga.sh
```

安装器校验 SHA256SUMS。首次安装后，用 `sudoedit /etc/moga/moga.conf` 填写面板配置和私下收到的专属 Key（`moga_key` 或 `soga_key`），保存后运行 `sudo moga start`。凭据也可由服务环境中的 `MOGA_KEY` 或 `SOGA_KEY` 提供。请将含 Key 的配置权限设为 0600。

输入 `moga` 打开管理菜单，或用 `moga list` 查看实例运行状态、自启状态和配置文件路径。

默认实例由 `moga.service` 管理。命名实例使用 `moga@实例名.service`。安装末尾会列出管理命令。

## Moga v0.2.0 for Linux amd64

Rust 单进程运行时，静态 musl 构建。支持 xiaov2board（metaBoard）和 xboard，节点类型限 vless、trojan、shadowsocks、hysteria、tsubasa。含 mimalloc、进程级 THP 关闭及账本 last_push_ok_at 记录。

### 从已有安装升级

- 标准 systemd 布局可在终端运行 `sudo moga`，选 1 后回车获取最新版，或运行 `sudo moga update`。需要 Bash、Python 3、systemd-run、可访问的面板和匹配的授权。若授权只在服务环境中设置，升级预检也须能读取相同凭据。
- 升级前备份配置和账本，确认没有未完成的计费批次。保留原实例名称和账本路径。升级会重启运行中的普通实例，已有连接可能中断。自定义单元、受保护实例及独立复制的可执行文件请沿用原部署流程。
- 运行中的普通实例会先执行配置、授权和面板检查。VMess、AnyTLS、Mieru、ShadowsocksR、v2ray 及未支持字段需先迁移。停用实例不会自动预检，请在启动前运行 `sudo moga check 实例名`。
- 旧安装器首次升级时，后台临时单元在安装锁释放后逐个检查进程，每实例约 5 秒。按终端提示用 journalctl 查看结果，并运行 `sudo moga list` 确认。旧安装器输出完成时检查可能尚未结束。启动检查失败会恢复旧运行时和服务模板，管理脚本保持更新。也可先运行 `sudo moga self-update` 获取同步检查。
- 此版本仅提供 amd64。arm64 请继续使用 v0.1.3，安装时显式指定 `v0.1.3`。

下载后可使用 `sha256sum -c SHA256SUMS --ignore-missing` 校验下载的文件。
