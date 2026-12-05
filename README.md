# Moga Linux 发行

这里提供 Moga 安装入口和公开发行包。支持 Linux amd64、arm64，要求 systemd 和 glibc 2.35 或更新版本。可安装版本见 [Releases](https://github.com/Howaboutcoffee/moga-releases/releases)。

有稳定版 Release 后，在自己的工作目录下载并运行安装脚本：

```sh
curl -fsSLo install-moga.sh https://raw.githubusercontent.com/Howaboutcoffee/moga-releases/main/install.sh && sudo bash ./install-moga.sh
```

可在命令末尾指定版本和配置，例如 `vX.Y.Z node_id=123`。安装器校验 SHA256SUMS。安装后输入 `moga` 打开管理菜单，或用 `moga list` 查看各实例状态、开机自启和配置路径。
