#!/usr/bin/env bash
set -euo pipefail
repo=Howaboutcoffee/moga-releases
etc=/etc/moga
app=/opt/moga
die() { echo "$*" >&2; exit 1; }
(( EUID == 0 )) || die '请使用 root 安装 Moga'
[[ $(uname -s) == Linux ]] || die '需要 Linux'
case $(uname -m) in x86_64) arch=amd64;; aarch64|arm64) arch=arm64;; *) die '支持 amd64 和 arm64';; esac
printf '架构: %s\n开始安装\n' "$arch"
echo '检查安装依赖'
command -v systemctl >/dev/null || die '需要 systemd'
required=(curl wget tar socat python3 sha256sum flock crontab openssl)
missing=()
for tool in "${required[@]}"; do
    if command -v "$tool" >/dev/null; then echo "  $tool 已安装"
    else echo "  $tool 缺少"; missing+=("$tool"); fi
done
if (( ${#missing[@]} )); then
    echo "正在安装所需依赖: ${missing[*]}"
    if command -v apt-get >/dev/null; then apt-get update && apt-get install -y curl wget tar socat python3 coreutils util-linux ca-certificates openssl cron
    elif command -v dnf >/dev/null; then dnf install -y curl wget tar socat python3 coreutils util-linux ca-certificates openssl cronie
    else die "请先安装: ${missing[*]}"; fi
    for tool in "${missing[@]}"; do command -v "$tool" >/dev/null || die "缺少依赖 $tool"; done
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
if command -v acme.sh >/dev/null || [[ -x /root/.acme.sh/acme.sh ]]; then
    echo '  acme.sh 已安装'
else
    echo '  正在安装 acme.sh 3.1.7'
    curl --proto '=https' -fLsS --retry 3 https://codeload.github.com/acmesh-official/acme.sh/tar.gz/refs/tags/3.1.7 -o "$work/acme.tar.gz"
    (cd "$work" && echo '1b674f31aab8844e0ed770d4a5907a777d259f58b476c5f9334cc846832081e7  acme.tar.gz' | sha256sum -c - &&
        tar xzf acme.tar.gz && cd acme.sh-3.1.7 && bash acme.sh --install --home /root/.acme.sh)
    /root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
fi
channel=stable
[[ ! -f $etc/.channel ]] || read -r channel < "$etc/.channel"
version=; mode=install; kv=()
for arg in "$@"; do
    case $arg in
        --self-update) mode=self-update;;
        --channel=stable|--channel=dev) channel=${arg#*=};;
        *=*) kv+=("$arg");;
        *) [[ -z $version ]] || die '只能指定一个版本'; version=v${arg#v};;
    esac
done
get() { curl --proto '=https' --tlsv1.2 -fsSL --retry 3 "$@"; }
requested=${version:-最新版}
if [[ -z $version ]]; then
    if [[ $channel == dev ]]; then
        version=$(get "https://api.github.com/repos/$repo/releases?per_page=100" | python3 -c 'import json,sys;print(next(r["tag_name"] for r in json.load(sys.stdin) if not r["draft"]))')
    else
        version=$(get "https://api.github.com/repos/$repo/releases/latest" | python3 -c 'import json,sys;print(json.load(sys.stdin)["tag_name"])')
    fi
fi
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]] || die '发行版本无效'
if [[ $mode == self-update ]]; then echo "开始更新 moga 管理脚本 $version"
elif [[ $requested == 最新版 ]]; then echo "开始安装 moga 最新版（$version）"
else echo "开始安装 moga $version"; fi
url="https://github.com/$repo/releases/download/$version"
cd "$work"
get "$url/SHA256SUMS" -o SHA256SUMS
fetch_asset() {
    local asset=$1 sum
    sum=$(awk -v name="$asset" '$2==name {print $1}' SHA256SUMS)
    [[ $sum =~ ^[a-f0-9]{64}$ ]] || die "缺少 $asset 校验值"
    echo "下载 $asset"
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --progress-bar "$url/$asset" -o "$asset"
    printf '%s  %s\n' "$sum" "$asset" | sha256sum -c -
}
exec 9>/run/lock/moga-install.lock
flock -x 9
if [[ $mode == self-update ]]; then
    fetch_asset moga
    fetch_asset moga-admin
    fetch_asset install.sh
    bash -n moga install.sh
    install -Dm644 moga-admin /usr/lib/moga-management/moga-admin
    install -Dm644 install.sh /usr/lib/moga-management/install.sh
    tmpcli=$(mktemp /usr/bin/.moga.XXXXXXXX)
    install -m755 moga "$tmpcli" && mv -Tf "$tmpcli" /usr/bin/moga
    exit
fi
archive=moga-linux-$arch.tar.gz
fetch_asset "$archive"
echo "解压 $archive"
tar -xzvf "$archive" --no-same-owner
[[ $(cat moga/VERSION) == "$version" ]] || die '包内版本不符'
moga/native/moga-manager -version >/dev/null
install -d -m755 "$app/releases" "$etc"
# Each version is immutable; switch the ordinary service only after all files are staged.
dest=$app/releases/$version
if [[ -d $dest ]]; then
    cmp -s moga/native/moga-manager "$dest/native/moga-manager" && cmp -s moga/native/moga-core "$dest/native/moga-core" && diff -qr moga "$dest" >/dev/null || die '现有同版本内容不同'
else
    slot=$(mktemp -d "$app/releases/.install.XXXXXXXX")
    cp -a moga/. "$slot/"
    chmod 755 "$slot"
    mv -T "$slot" "$dest"
fi
for name in blockList whiteList dns.yml routes.toml geo/README; do
    [[ -e $etc/$name || -L $etc/$name ]] && continue
    install -Dm644 "$dest/templates/$name" "$etc/$name"
done
fresh=false
if [[ ! -e $etc/moga.conf && ! -L $etc/moga.conf ]]; then
    if [[ -f $etc/soga.conf ]]; then ln -s soga.conf "$etc/moga.conf"
    else install -m600 "$dest/templates/moga.conf" "$etc/moga.conf"; fresh=true; fi
fi
for name in geoip.dat geosite.dat; do
    if [[ -f $etc/$name && ! -e $etc/geo/$name && ! -L $etc/geo/$name ]]; then ln -s "../$name" "$etc/geo/$name"; fi
done
running=$(systemctl list-units --type=service --state=running --plain --no-legend 'moga@*.service')
link=$(mktemp -d "$app/.link.XXXXXXXX")
ln -s "$dest" "$link/current"
mv -Tf "$link/current" "$app/current"; rmdir "$link"
install -Dm644 "$dest/bin/moga-admin" /usr/lib/moga-management/moga-admin
install -Dm644 "$dest/install.sh" /usr/lib/moga-management/install.sh
install -Dm644 "$dest/moga@.service" /usr/lib/systemd/system/moga@.service
tmpcli=$(mktemp /usr/bin/.moga.XXXXXXXX)
install -m755 "$dest/bin/moga" "$tmpcli" && mv -Tf "$tmpcli" /usr/bin/moga
printf '%s\n' "$channel" > "$etc/.channel"
default=moga
if [[ -f $etc/soga.conf && $etc/moga.conf -ef $etc/soga.conf ]]; then default=soga; fi
# The public default name and the instance entry control the same worker and ledger.
unitdir=/usr/lib/systemd/system
cat > "$unitdir/moga.service" <<EOF
[Unit]
Description=Moga default instance
Requires=moga@$default.service
After=moga@$default.service
[Service]
Type=oneshot
ExecStart=/bin/true
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
Also=moga@$default.service
EOF
install -d "$unitdir/moga@$default.service.d"
cat > "$unitdir/moga@$default.service.d/10-moga-default.conf" <<EOF
[Unit]
Wants=moga.service
PartOf=moga.service
[Install]
Also=moga.service
EOF
systemctl daemon-reload
if (( ${#kv[@]} )); then /usr/bin/moga config "$default" "${kv[@]}"; fi
while read -r unit _; do
    [[ $unit == moga@?*.service ]] || continue
    systemctl restart "$unit"
done <<< "$running"
if ! compgen -G '/etc/moga-canary/*.conf' >/dev/null; then
    systemctl enable moga.service
    if (( ${#kv[@]} )); then systemctl start "moga@$default.service"; fi
    echo "moga $version 安装完成，已设置开机自启（moga.service → moga@$default.service）"
else
    echo "moga $version 安装完成。本机有受保护实例，其自启由节点保护服务管理。"
fi
if $fresh && (( ${#kv[@]} == 0 )); then
    echo "全新安装，请先配置必要的内容"
    echo "用 sudoedit $etc/$default.conf 设置节点参数和 moga_key，然后运行 sudo moga start $default"
fi
cat <<'USAGE'

moga 管理脚本使用方法:
  moga                           打开管理菜单
  moga list                      显示实例、运行状态、自启状态和配置路径
  moga new <实例> [k=v ...]      新增并启动实例
  moga remove <实例> [...]       删除命名实例
  moga rename <旧名> <新名>      重命名实例
  moga start [实例]              启动
  moga stop [实例]               停止
  moga restart [实例]            重启
  moga enable [实例]             设置开机自启
  moga disable [实例]            取消开机自启
  moga log [实例] [-f]           查看日志，加 -f 持续跟踪
  moga config [实例] [k=v ...]   查看或修改配置
  moga update [版本]             更新 Moga
  moga uninstall                 完全卸载
  moga self-update [版本]        更新管理脚本
  moga version                   显示版本
USAGE

