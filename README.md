# Moga Linux 发行

这里提供 Moga 安装入口和公开发行包。支持 Linux amd64、arm64，要求 systemd 和 glibc 2.35 或更新版本。可安装版本见 [Releases](https://github.com/Howaboutcoffee/moga-releases/releases)。

安装包可直接下载，无需 GitHub Token。

```sh
curl -fsSLo install-moga.sh https://raw.githubusercontent.com/Howaboutcoffee/moga-releases/main/install.sh && sudo bash ./install-moga.sh
```

安装器校验 SHA256SUMS。首次安装后，用 `sudoedit /etc/moga/moga.conf` 填写面板配置和私下收到的专属 Key（`moga_key` 或 `soga_key`），保存后运行 `sudo moga start`。凭据也可由服务环境中的 `MOGA_KEY` 或 `SOGA_KEY` 提供。请将含 Key 的配置权限设为 0600。

输入 `moga` 打开管理菜单，或用 `moga list` 查看实例运行状态、自启状态和配置文件路径。

默认实例由 `moga.service` 管理。命名实例使用 `moga@实例名.service`。安装末尾会列出管理命令。
