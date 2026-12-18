#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
rev=$UPSTREAM_REV
id="$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
version="r${GITHUB_RUN_ID}-${rev:0:10}"
base=$(pwd)
out=$base/artifacts
required=(luci-theme-argon luci-app-lxc lxc luci-app-dae dae nlbwmon zte-fwslot zte-sr1010-shared-overlay luci-app-zte-fwslot kmod-zte-npu kmod-zte-fnoffload kmod-zte-rtl8372n luci-app-zte-sqm luci-app-cpufreq luci-app-zte-mesh luci-app-flowproxy mwan3 luci-app-mwan3 luci-app-upnp luci-app-ddns luci-app-nlbwmon iperf3 smartdns luci-app-smartdns luci-app-waninfo luci-app-wol luci-app-wechatpush luci-app-netspeedtest luci-app-xlnetacc zram-swap kmod-zram fwupdate luci-app-fwupdate)
# One or more APKs for every source which failed in run 6, including all
# three failing mac80211 drivers. Do not allow a fix to drop their selection.
checks=(usb-net-qmi-wwan-fibocom usb-net-qmi-wwan-quectel oaf ovpn-backports
  v4l2loopback jool-netfilter dahdi dahdi-dummy ipt-rtpengine nat46 r8101
  usb-net-rtl8152-vendor mac80211 ath9k rtl8723bs b43 ipt-lua ipt-account)
check_image() {
  local dir=bin/targets/zte/zx279133 name
  shopt -s nullglob
  local bins=("$dir"/*-zte_zxslc-sr1010-squashfs-sysupgrade.bin)
  local manifests=("$dir"/*.manifest)
  local wrong=("$dir"/*sr1010-max*.bin)
  [[ ${#bins[@]} == 1 && ${#wrong[@]} == 0 && ${#manifests[@]} == 1 ]] || { echo 'Wrong device, layout or manifest count'; return 1; }
  [[ -s ${bins[0]} && $(stat -c %s "${bins[0]}") -lt 41812501 ]] || return 1
  for name in "${required[@]}"; do
    grep -E "^${name} - " "${manifests[0]}" || { echo "Missing $name"; return 1; }
  done
  if grep -E '^(luci-app-passwall|prism|luci-app-prism|dockerd|docker|ksmbd-server|samba4-server) - ' "${manifests[0]}"; then return 1; fi
  mkdir "$out"
  cp "${bins[0]}" "$out/sr1010-dual-$version.bin"
  cp "${manifests[0]}" "$base/revisions.txt" "$base/options.txt" "$out/"
  find bin -type f \( -name 'luci-app-flowproxy-*.apk' -o -name 'luci-i18n-flowproxy-zh-cn-*.apk' \) -exec cp {} "$out/" \;
  local flow=("$out"/luci-app-flowproxy-*.apk)
  [[ ${#flow[@]} == 1 && -s ${flow[0]} ]]
  test -s "$dir/packages/packages.adb"
  local modules=("$dir"/packages/kmod-*.apk)
  (( ${#modules[@]} > 100 )) || { echo 'Incomplete kmod collection'; exit 1; }
  staging_dir/host/bin/apk adbdump --format json "$dir/packages/packages.adb" > "$base/index.json"
  # Normalize the ABI suffix of packages such as kmod-mac80211 using the
  # same parser as package/Makefile before testing for exact package names.
  python3 scripts/make-index-json.py -f apk -a aarch64_cortex-a53 "$base/index.json" |
    jq -r '.packages | keys[]' > "$base/target-packages.txt"
  for name in zram "${checks[@]}"; do
    grep -Fxq "kmod-$name" "$base/target-packages.txt" || {
      echo "::error::Missing kmod-$name from signed target index"
      return 1
    }
  done
  cp "$base/target-packages.txt" "$out/"
  tar -czf "$out/zx279133-packages.tar.gz" -C "$dir" packages
  cp "$base/configs/full.config" "$out/"
  cp "files/etc/apk/repositories.d/sr1010.list" "$out/"
  (cd "$out"; sha256sum -- * > SHA256SUMS; sha256sum -c SHA256SUMS)
}
cd zwrt
phase=${1:-all}
case "$phase" in
  all|configure|build) ;;
  *) echo "Expected all, configure, or build" >&2; exit 2 ;;
esac

configure_sr1010() {
printf '%s\n' "$version" > version
test "$(./scripts/getver.sh)" = "$version"
mkdir -p files/etc/apk/repositories.d files/etc/uci-defaults
printf 'https://raw.githubusercontent.com/%s/kmods-%s/packages/packages.adb\n' "$GITHUB_REPOSITORY" "$id" > files/etc/apk/repositories.d/sr1010.list
sed -i "s|cnjn/immortalwrt|$GITHUB_REPOSITORY|g" package/utils/fwupdate/files/fwupdate.{config,uc}
cat > files/etc/uci-defaults/99-sr1010-full <<'INIT'
#!/bin/sh
uci set system.@system[0].zram_size_mb='128'
uci commit system
uci set fwupdate.main.repo='666dmw/ZWRT'
uci commit fwupdate
exit 0
INIT
chmod +x files/etc/uci-defaults/99-sr1010-full
test -f target/linux/zte/image/routers.mk
df -h .
clang --print-targets | grep -w bpf
echo "ZWRT $rev" > "$base/revisions.txt"
./scripts/feeds update -a
if grep -Fqx 'KERNEL_PATCHVER:=7.3' target/linux/zte/Makefile; then
  bash scripts/sr1010-kmods/prepare.sh "$base/revisions.txt"
fi
./scripts/feeds install -a
# Pin the three portable LuCI packages together, ahead of namesakes in feeds.
apps_rev=76ed2baa9d6d6218e404b617e12dd463688616d8
apps="$base/luci-apps"
if ! git -C "$apps" cat-file -e "$apps_rev^{commit}" 2>/dev/null; then
  git init -q "$apps"
  git -C "$apps" fetch --depth=1 https://github.com/666dmw/luci-apps.git "$apps_rev"
fi
git -C "$apps" checkout -q --detach "$apps_rev"
test "$(git -C "$apps" rev-parse HEAD)" = "$apps_rev"
(cd "$apps" && bash tests/router.sh)
mkdir -p package/local
for pkg in luci-app-waninfo luci-app-netspeedtest luci-app-xlnetacc; do
  test -s "$apps/$pkg/Makefile"
  for link in package/feeds/*/"$pkg"; do
    if [[ -L "$link" ]]; then unlink "$link"; fi
  done
  test ! -e "package/local/$pkg"
  cp -a "$apps/$pkg" "package/local/$pkg"
done
test -s package/local/luci-app-waninfo/files/usr/bin/waninfo
test -s package/local/luci-app-netspeedtest/files/usr/libexec/rpcd/luci.netspeedtest
test -s package/local/luci-app-xlnetacc/files/root/usr/bin/xlnetacc-srcrule
echo "666dmw/luci-apps $apps_rev" >> "$base/revisions.txt"
while read -r kind feed url; do
  [[ "$kind" == src-git ]] || continue
  actual=$(git -C "feeds/$feed" rev-parse HEAD)
  echo "$feed $actual" >> "$base/revisions.txt"
  [[ "$url" != *'^'* || "${url##*^}" == "$actual" ]] || exit 1
done < feeds.conf.default
# The full kmod feed includes packages outside the default SR1010 image.
# The sync job brings in fxfall/ZWRT #294 (IIO, network drivers, DMA-BUF,
# polynomial and other Linux 7.3 fixes). Check the dependency before the long build.
if grep -Fqx 'KERNEL_PATCHVER:=7.3' target/linux/zte/Makefile; then
  sed -n '/^define KernelPackage\/iio-bme680$/,/^endef$/p' package/kernel/linux/modules/iio.mk |
    grep -F '+kmod-industrialio-triggered-buffer' || {
      echo '::error::Sync fxfall/ZWRT next with the BME680 fix from #294 before building'
      exit 1
    }

  # ZTE supplies tun.ko from kmod-npu-tun. The package ordering code needs
  # the real provider name when building from an empty staging directory (#305).
  sed -i 's/DEPENDS:=+kmod-tun +kmod-vhost$/DEPENDS:=+TARGET_zte:kmod-npu-tun +!TARGET_zte:kmod-tun +kmod-vhost/' \
    package/kernel/linux/modules/virt.mk

  # Apply to the pinned netatop module, never to the userspace daemon.
  netatop=feeds/packages/admin/netatop
  if grep -Fqx 'PKG_VERSION:=3.1' "$netatop/Makefile" &&
     ! grep -qsE '^-.*strncpy\(tip->command' "$netatop"/patches/*.patch; then
    install -Dm644 scripts/sr1010-netatop.patch "$netatop/patches/995-sr1010-kernel-string.patch"
  fi

  # Use the newer PF_RING driver and its matching patches without moving
  # the pinned packages feed. 8.6.1 predates netif_get_flags and sockaddr_unsized.
  pf_rev=818a306b3f4805c442aa5dab9d0a35ff508dc15d
  if ! git -C feeds/packages cat-file -e "$pf_rev^{commit}" 2>/dev/null; then
    git -C feeds/packages fetch --no-tags --depth=1 https://github.com/immortalwrt/packages.git "$pf_rev"
    test "$(git -C feeds/packages rev-parse FETCH_HEAD)" = "$pf_rev"
  fi
  mkdir package/local/libpfring
  git -C feeds/packages archive "${pf_rev}:libs/libpfring" | tar -x -C package/local/libpfring
  grep -Fx 'PKG_VERSION:=9.4.0' package/local/libpfring/Makefile
  if [[ -L package/feeds/packages/libpfring ]]; then unlink package/feeds/packages/libpfring; fi
  echo "immortalwrt/packages:libs/libpfring $pf_rev" >> "$base/revisions.txt"
  sed -i 's/\.remove_new[[:space:]]*=[[:space:]]*ubootenv_remove,/.remove = ubootenv_remove,/' \
    package/kernel/ubootenv-nvram/src/ubootenv-nvram.c
fi
# Keep the userspace library needed by builds that pull in libatm.
# Linux 7.3 removed UAPI headers for the legacy ATM test tools.
python3 - <<'PY'
from pathlib import Path
p=Path("package/network/utils/linux-atm/Makefile")
s=p.read_text()
needle='\t$(call Build/Configure/Default)'
assert s.count(needle)==1
p.write_text(s.replace(needle,needle+"""\n\tprintf '\\nSUBDIRS := include lib\\n' >> $(PKG_BUILD_DIR)/src/Makefile"""))
PY
cp "$base/configs/full.config" .config
# Argon 3 bundles its own settings page.
test -s feeds/luci/themes/luci-theme-argon/root/usr/share/luci/menu.d/luci-app-argon-config.json
make defconfig
if [[ -d package/local/libpfring ]]; then
  grep -E '^Source-Makefile: (.*/)?local/libpfring/Makefile$' tmp/.packageinfo
fi
for pkg in luci-app-waninfo luci-app-netspeedtest luci-app-xlnetacc; do
  grep -E "^Source-Makefile: (.*\/)?local/$pkg/Makefile$" tmp/.packageinfo
done
grep -Fx CONFIG_ALL_KMODS=y .config
for driver in "${checks[@]}"; do
  grep -Ex "CONFIG_PACKAGE_kmod-${driver}=[ym]" .config || {
    echo "::error::kmod-$driver is no longer selected"
    exit 1
  }
done
grep -Fx CONFIG_SIGNED_PACKAGES=y .config
grep -Fx CONFIG_KERNEL_DEBUG_INFO_BTF=y .config
grep -Fx CONFIG_KERNEL_BPF_EVENTS=y .config
grep -Fx CONFIG_TARGET_zte_zx279133_DEVICE_zte_zxslc-sr1010=y .config
grep -Fx CONFIG_TARGET_ROOTFS_SQUASHFS=y .config
grep -Fx 'CONFIG_TARGET_PREINIT_IP="192.168.2.1"' .config
grep -Fx CONFIG_TARGET_DEFAULT_LAN_IP_FROM_PREINIT=y .config
if grep -E 'sr1010-max=y|^CONFIG_PACKAGE_(atm-.*|br2684ctl)=[ym]' .config; then exit 1; fi
missing=0
for name in "${required[@]}"; do
  grep -Fx "CONFIG_PACKAGE_$name=y" .config || { echo "::error::Missing $name"; missing=1; }
done
test "$missing" = 0
for name in luci-app-wechatpush luci-theme-argon luci-app-xlnetacc luci-app-netspeedtest; do
  if grep -Fxq "CONFIG_PACKAGE_$name=y" .config; then echo "$name selected"; else echo "$name not selected"; fi
done | tee "$base/options.txt"
}

if [[ $phase != build ]]; then
  configure_sr1010
  if [[ $phase == configure ]]; then exit 0; fi
else
  test -s .config
  test "$(cat version)" = "$version"
fi
jobs=$(nproc)
if ((jobs>8)); then jobs=8; fi
unset IGNORE_ERRORS
if [[ $phase == all ]]; then
  make -j6 download || make -j1 V=s download
fi
# Keep collecting independent failures, but never ignore a module error.
# Preserve the first failing logs; a second serial make used to overwrite them.
if ! make -k -j"$jobs" BUILD_LOG=1; then
  mkdir -p "$base/failed-packages"
  if [[ -s logs/package/error.txt ]]; then
    cat logs/package/error.txt
    while read -r pkg; do
      [[ $pkg == package/* && $pkg != *..* && -d logs/$pkg ]] || continue
      cp -R --parents "logs/$pkg" "$base/failed-packages/"
      find "logs/$pkg" -name '*compile.txt' -exec \
        grep -HE -A2 '(^ERROR: |^Package .* is missing dependencies|: (fatal )?error: |^make.*\*\*\*)' {} + |
        cut -c1-420 | sed -n '1,22p' || true
    done < <(awk '$1=="ERROR:" {print $2}' logs/package/error.txt | sort -u)
  fi
  exit 1
fi
grep -F "$version" build_dir/target-*/root-*/etc/openwrt_release
check_image
