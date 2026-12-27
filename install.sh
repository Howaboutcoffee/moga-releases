#!/usr/bin/env bash
set -euo pipefail
repo=Howaboutcoffee/moga-releases
etc=/etc/moga
app=/opt/moga
_color_out=0; _color_err=0
if [[ -z ${NO_COLOR:-} && ${TERM:-} != dumb ]]; then
    if [[ -t 1 || ${CLICOLOR_FORCE:-0} == 1 ]]; then _color_out=1; fi
    if [[ -t 2 || ${CLICOLOR_FORCE:-0} == 1 ]]; then _color_err=1; fi
fi
use_color() { (( _color_out )); }
use_color_err() { (( _color_err )); }
green() { if use_color; then printf '\033[0;32m%s\033[0m' "$*"; else printf '%s' "$*"; fi; }
yellow() { if use_color; then printf '\033[0;33m%s\033[0m' "$*"; else printf '%s' "$*"; fi; }
err_red() { if use_color_err; then printf '\033[0;31m%s\033[0m' "$*"; else printf '%s' "$*"; fi; }
die() { printf '%s\n' "$(err_red "错误: $*")" >&2; exit 1; }
(( EUID == 0 )) || die '必须使用 root 用户运行'
[[ $(uname -s) == Linux ]] || die '需要 Linux'
case $(uname -m) in x86_64) arch=amd64;; aarch64|arm64) arch=arm64;; *) die '支持 amd64 和 arm64';; esac
printf '  架构: %s\n  开始安装\n' "$(green "$arch")"
echo '  检查安装依赖'
command -v systemctl >/dev/null || die '未检测到 systemctl，请确认运行在 systemd 系发行版'
required=(curl wget tar socat python3 sha256sum flock crontab openssl)
missing=()
for tool in "${required[@]}"; do
    if command -v "$tool" >/dev/null; then printf '  %s %s\n' "$tool" "$(green '已安装')"
    else printf '  %s %s\n' "$tool" "$(yellow '缺少')"; missing+=("$tool"); fi
done
if (( ${#missing[@]} )); then
    printf '  %s\n' "$(yellow "安装基础依赖: ${missing[*]}")"
    if command -v apt-get >/dev/null; then apt-get update && apt-get install -y curl wget tar socat python3 coreutils util-linux ca-certificates openssl cron
    elif command -v dnf >/dev/null; then dnf install -y curl wget tar socat python3 coreutils util-linux ca-certificates openssl cronie
    else die "无法自动安装基础依赖，请先安装: ${missing[*]}"; fi
    for tool in "${missing[@]}"; do command -v "$tool" >/dev/null || die "缺少依赖 $tool"; done
fi
work=$(mktemp -d)
dl_pid=
cleanup() {
    if [[ -n ${dl_pid:-} ]]; then kill "$dl_pid" 2>/dev/null || true; fi
    rm -rf -- "$work"
}
trap cleanup EXIT
if command -v acme.sh >/dev/null || [[ -x /root/.acme.sh/acme.sh ]]; then
    printf '  acme.sh %s\n' "$(green '已安装')"
else
    printf '  %s\n' "$(yellow '安装 acme.sh 3.1.7 ...')"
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
branch_label=$channel
case $channel in stable) branch_label=稳定版;; dev) branch_label=开发版;; esac
requested=${version:-最新版}
if [[ -z $version ]]; then
    printf '  查询 GitHub release 信息（分支: %s）...\n' "$(yellow "$branch_label")"
    if [[ $channel == dev ]]; then
        version=$(get "https://api.github.com/repos/$repo/releases?per_page=100" | python3 -c 'import json,sys;print(next(r["tag_name"] for r in json.load(sys.stdin) if not r["draft"]))')
    else
        version=$(get "https://api.github.com/repos/$repo/releases/latest" | python3 -c 'import json,sys;print(json.load(sys.stdin)["tag_name"])')
    fi
fi
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]] || die '发行版本无效'
if [[ $mode == self-update ]]; then printf '  正在更新 moga 管理脚本 %s ...\n' "$(green "$version")"
elif [[ $requested == 最新版 ]]; then printf '  %s\n' "$(green "安装 moga 最新版 ($version)")"
else printf '  %s\n' "$(green "安装 moga $version ($arch)")"; fi
url="https://github.com/$repo/releases/download/$version"
cd "$work"
get "$url/SHA256SUMS" -o SHA256SUMS
fetch_asset() {
    local asset=$1 sum hdr=$work/.headers total=0 cur=0 pct=0 rc=0
    sum=$(awk -v name="$asset" '$2==name {print $1}' SHA256SUMS)
    [[ $sum =~ ^[a-f0-9]{64}$ ]] || die "缺少 $asset 校验值"
    printf '  下载 %s\n' "$asset"
    rm -f -- "$hdr" "$asset"
    curl --proto '=https' --tlsv1.2 -fLsS --retry 3 -D "$hdr" "$url/$asset" -o "$asset" &
    dl_pid=$!
    while kill -0 "$dl_pid" 2>/dev/null; do
        if [[ -r $hdr ]]; then
            total=$(awk -F: 'tolower($1)=="content-length"{gsub(/[^0-9]/,"",$2); v=$2} END{print v+0}' "$hdr" 2>/dev/null || echo 0)
        fi
        if [[ -f $asset ]] && (( total > 0 )) && use_color; then
            cur=$(wc -c < "$asset" 2>/dev/null || echo 0)
            pct=$(( cur * 100 / total ))
            (( pct <= 100 )) || pct=100
            printf '\r  下载中 %d%% (%d/%d KB)' "$pct" "$((cur / 1024))" "$((total / 1024))"
        fi
        sleep 0.2
    done
    wait "$dl_pid" || rc=$?
    dl_pid=
    (( rc == 0 )) || die "下载 $asset 失败"
    cur=$(wc -c < "$asset" 2>/dev/null || echo 0)
    if (( total < cur )); then total=$cur; fi
    if use_color; then
        printf '\r  下载中 100%% (%d/%d KB)\n' "$((cur / 1024))" "$((total / 1024))"
    else
        printf '  下载中 100%% (%d/%d KB)\n' "$((cur / 1024))" "$((total / 1024))"
    fi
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
    for extra in moga-panel-agent moga-panel-bootstrap moga-panel-package; do
        if awk -v name="$extra" '$2==name {found=1} END {exit !found}' SHA256SUMS; then
            fetch_asset "$extra"
            install -Dm644 "$extra" "/usr/lib/moga-management/$extra"
        fi
    done
    install -Dm644 install.sh /usr/lib/moga-management/install.sh
    tmpcli=$(mktemp /usr/bin/.moga.XXXXXXXX)
    install -m755 moga "$tmpcli" && mv -Tf "$tmpcli" /usr/bin/moga
    printf '  %s\n' "$(green "管理脚本已更新到 $version，请重新运行")"
    exit
fi
archive=moga-linux-$arch.tar.gz
fetch_asset "$archive"
printf '  解压 %s\n' "$archive"
tar -xzvf "$archive" --no-same-owner
[[ $(cat moga/VERSION) == "$version" ]] || die '包内版本不符'
MOGA_SAFE_INSTALL=1 moga/native/moga-manager -version >/dev/null
install -d -m755 "$app/releases" "$etc"
# Each version is immutable; switch the ordinary service only after all files are staged.
dest=$app/releases/$version
if [[ -d $dest ]]; then
    diff -qr moga "$dest" >/dev/null || die '现有同版本内容不同'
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
previous=$(readlink -f "$app/current" || true)
if [[ -n $running ]]; then
    [[ -x $previous/native/moga-manager ]] || die '无法定位旧版本，取消升级'
    while read -r unit _; do
        [[ $unit == moga@?*.service ]] || continue
        name=${unit#moga@}
        timeout 60 "$dest/native/moga-manager" check --service -c "$etc/${name%.service}.conf" >/dev/null ||
            die "$unit 配置、授权或面板预检失败，保留原版本"
    done <<< "$running"
fi
link=$(mktemp -d "$app/.link.XXXXXXXX")
ln -s "$dest" "$link/current"
mv -Tf "$link/current" "$app/current"; rmdir "$link"
install -Dm644 "$dest/bin/moga-admin" /usr/lib/moga-management/moga-admin
for extra in moga-panel-agent moga-panel-bootstrap moga-panel-package; do
    if [[ -f $dest/bin/$extra ]]; then
        install -Dm644 "$dest/bin/$extra" "/usr/lib/moga-management/$extra"
    fi
done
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
restart_instances() {
    local unit pid
    while read -r unit _; do
        [[ $unit == moga@?*.service ]] || continue
        printf '  正在重启运行中的实例: %s\n' "$unit"
        systemctl restart "$unit" || return 1
        pid=$(systemctl show -p MainPID --value "$unit") || return 1
        sleep 5
        systemctl is-active --quiet "$unit" && [[ $pid =~ ^[1-9][0-9]*$ && $pid == "$(systemctl show -p MainPID --value "$unit")" ]] || return 1
    done <<< "$running"
}
if ! restart_instances; then
    link=$(mktemp -d "$app/.rollback.XXXXXXXX")
    ln -s "$previous" "$link/current"
    mv -Tf "$link/current" "$app/current"; rmdir "$link"
    install -Dm644 "$previous/moga@.service" "$unitdir/moga@.service"
    systemctl daemon-reload
    restart_instances || die '旧版本重启失败，请立即检查服务'
    die '新版本启动失败，已回退运行时和服务单元'
fi
if ! compgen -G '/etc/moga-canary/*.conf' >/dev/null; then
    systemctl enable moga.service
    if (( ${#kv[@]} )); then systemctl start "moga@$default.service"; fi
    printf '  %s\n' "$(green "moga $version 安装完成，已设置开机自启（moga.service → moga@$default.service）")"
else
    printf '  %s\n' "$(green "moga $version 安装完成。本机有受保护实例，其自启由节点保护服务管理。")"
fi
if $fresh && (( ${#kv[@]} == 0 )); then
    printf '%s\n' "$(yellow '全新安装，请先配置必要的内容')"
    printf '  用 %s 设置节点参数和 moga_key，然后运行 %s\n' "$(yellow "sudoedit $etc/$default.conf")" "$(green "sudo moga start $default")"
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
  moga log [实例] [-f] [-n 行数] 查看日志（默认 1000 行，加 -f 持续输出）
  moga config [实例] [k=v ...]   查看或修改配置
  moga update [版本]             更新 Moga
  moga uninstall                 完全卸载
  moga self-update [版本]        更新管理脚本
  moga panel-agent [操作]        管理 Moga Panel Agent（接入/升级/卸载/状态）
  moga version                   显示版本
USAGE

