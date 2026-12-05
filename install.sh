#!/usr/bin/env bash
set -euo pipefail
repo=Howaboutcoffee/moga-releases
etc=/etc/moga
app=/opt/moga
die() { echo "$*" >&2; exit 1; }
(( EUID == 0 )) || die '请使用 root 安装 Moga'
[[ $(uname -s) == Linux ]] || die '需要 Linux'
case $(uname -m) in x86_64) arch=amd64;; aarch64|arm64) arch=arm64;; *) die '支持 amd64 和 arm64';; esac
command -v systemctl >/dev/null || die '需要 systemd'
for tool in curl python3 tar sha256sum flock; do
    if ! command -v "$tool" >/dev/null; then
        if command -v apt-get >/dev/null; then apt-get update && apt-get install -y curl python3 tar coreutils util-linux ca-certificates
        elif command -v dnf >/dev/null; then dnf install -y curl python3 tar coreutils util-linux ca-certificates
        else die "缺少依赖 $tool"; fi
        break
    fi
done
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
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
if [[ -z $version ]]; then
    if [[ $channel == dev ]]; then
        version=$(get "https://api.github.com/repos/$repo/releases?per_page=100" | python3 -c 'import json,sys;print(next(r["tag_name"] for r in json.load(sys.stdin) if r["prerelease"] and not r["draft"]))')
    else
        version=$(get "https://api.github.com/repos/$repo/releases/latest" | python3 -c 'import json,sys;print(json.load(sys.stdin)["tag_name"])')
    fi
fi
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]] || die '发行版本无效'
url="https://github.com/$repo/releases/download/$version"
cd "$work"
get "$url/SHA256SUMS" -o SHA256SUMS
fetch_asset() {
    local asset=$1 sum
    sum=$(awk -v name="$asset" '$2==name {print $1}' SHA256SUMS)
    [[ $sum =~ ^[a-f0-9]{64}$ ]] || die "缺少 $asset 校验值"
    get "$url/$asset" -o "$asset"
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
tar -xzf "$archive" --no-same-owner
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
if [[ ! -e $etc/moga.conf && ! -L $etc/moga.conf ]]; then
    if [[ -f $etc/soga.conf ]]; then ln -s soga.conf "$etc/moga.conf"
    else install -m600 "$dest/templates/moga.conf" "$etc/moga.conf"; fi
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
systemctl daemon-reload
default=moga
if [[ -f $etc/soga.conf && $etc/moga.conf -ef $etc/soga.conf ]]; then default=soga; fi
if (( ${#kv[@]} )); then /usr/bin/moga config "$default" "${kv[@]}"; fi
while read -r unit _; do
    [[ $unit == moga@?*.service ]] || continue
    systemctl restart "$unit"
done <<< "$running"
if ! compgen -G '/etc/moga-canary/*.conf' >/dev/null; then
    systemctl enable "moga@$default.service"
    if (( ${#kv[@]} )); then systemctl start "moga@$default.service"; fi
fi
echo "Moga $version 已安装。输入 moga 管理实例。"

