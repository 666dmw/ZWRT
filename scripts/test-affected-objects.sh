#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
root=$PWD
z=$root/zwrt
p=$z/feeds/packages
t=$z/feeds/telephony
k=$root/linux
fetch(){
  local d=$1 sum=$2 url
  shift 2
  mkdir -p "$d"
  for url in "$@"; do
    if curl --retry 2 --max-time 120 -fsSL "$url" -o "$d.tar" &&
       echo "$sum  $d.tar" | sha256sum -c -; then
      tar xf "$d.tar" --strip-components=1 -C "$d"
      return
    fi
  done
  echo "::error::cannot fetch $d"; return 1
}
apply_series(){
  local x
  for x in "$2"/*.patch; do
    [[ -f $x ]] || continue
    patch -s -d "$1" -p1 --batch --forward < "$x" || { echo "failed $x"; return 1; }
  done
}
fetch linux 0b4e36affa68dcfe85fee4575e1760060fbf5d47b1794d63f9509c1a5dcc34ae https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.9.tar.xz https://sources.openwrt.org/linux-7.3.9.tar.xz
export ARCH=arm64 LLVM=1
make -s -C "$k" defconfig
"$k/scripts/config" --file "$k/.config" -e NETFILTER -e NETFILTER_ADVANCED -e NF_CONNTRACK -e NF_NAT -e NF_CONNTRACK_EVENTS -e NF_CONNTRACK_MARK -e NF_CONNTRACK_ZONES -e NF_CONNTRACK_LABELS -e NETFILTER_XTABLES -e IP_NF_IPTABLES -e STREAM_PARSER -e AF_KCM -e DEBUG_FS -e BCMA -e SSB -e SSB_BLOCKIO -e BCMA_BLOCKIO -e TRACING -e FTRACE -e WLAN -e MODULES -e USB -e PCI
make -s -C "$k" olddefconfig
make -s -C "$k" -j4 modules_prepare
buildobj(){
  local dir=$1
  shift
  make -C "$k" -j4 -k M="$root/$dir" "$@"
}
oslec(){
  cp -r "$t/libs/oslec/src" oslec
  buildobj oslec echo.o
  for sym in oslec_update oslec_create oslec_free; do
    llvm-nm oslec/echo.o | grep -E " T $sym$"
  done
}
dahdi(){
  fetch dahdi b1344d61b86f68ae3fb774b76657216c6bf3cca89e04bfc6c93dbefccc88c654 https://github.com/asterisk/dahdi-linux/releases/download/v3.4.0/dahdi-linux-3.4.0.tar.gz https://sources.openwrt.org/dahdi-linux-3.4.0.tar.gz
  apply_series dahdi "$t/libs/dahdi-linux/patches"
  install -Dm644 "$t/libs/dahdi-linux/files/oslec.h" dahdi/drivers/staging/echo/oslec.h
  buildobj dahdi/drivers/dahdi DAHDI_BUILD_ALL=m DAHDI_INCLUDE="$root/dahdi/include" dahdi_echocan_oslec.o dahdi_dummy.o
}
oaf(){
  fetch oaf 336148a035bbf3c18ee2b390fa77a3f139b3c9cdc80d276f946c4f136cd89360 https://codeload.github.com/destan19/OpenAppFilter/tar.gz/569f93bfd56afc3ae8c21f13fc973926ff6629a5
  printf 'include %s/scripts/sr1010-kmods/oaf.mk\nall:\n\t$(SR1010/PrepareOAF)\n' "$z" | make -f - TOPDIR="$z" PKG_BUILD_DIR="$root/oaf"
  grep -F 'cJSON_CreateNull(void)' oaf/oaf/src/cJSON.c
  buildobj oaf/oaf/src oaf.o
}
ovpn(){
  fetch ovpn 8e7e719d7f24c841722420133a218ab763250a8cc24945159c67f58d8b4afb67 https://build.openvpn.net/downloads/releases/ovpn-backports-7.3.0.2026111400.tar.gz https://swupdate.openvpn.net/community/releases/ovpn-backports-7.3.0.2026111400.tar.gz
  apply_series ovpn "$p/kernel/ovpn-dco/patches"
  buildobj ovpn/drivers/net/ovpn CONFIG_OVPN=m NOSTDINC_FLAGS="-I$root/ovpn/include -I$root/ovpn/compat-include -include $root/ovpn/linux-compat.h" ovpn.o
  llvm-strings ovpn/drivers/net/ovpn/main.o | grep -F 'version=ovpn-net-next/main-7.3.0-rc2-173a0e0'
}
rtsp(){
  fetch xt e22efc25b7bbb3436d1b7cdc309b1857ea933f7e5c7d88fbe6951a1e3e582a80 https://inai.de/files/xtables-addons/xtables-addons-3.31.tar.zst https://sources.openwrt.org/xtables-addons-3.31.tar.zst
  apply_series xt "$p/net/xtables-addons/patches"
  buildobj xt/extensions/rtsp nf_conntrack_rtsp.o nf_nat_rtsp.o
}
wifi(){
  fetch bp 6c73e62e94ac5c8fcf3c7494a3692744cc4dd3dfe8da2a22539639ef7f39c70e https://github.com/openwrt/backports/releases/download/backports-v6.18.67/backports-6.18.67.tar.zst https://sources.openwrt.org/backports-6.18.67.tar.zst
  patch -s -d linux -p1 < "$z/scripts/sr1010-kmods/b43-blockio.patch"
  make -s -C "$k" olddefconfig
  make -s -C "$k" -j4 modules_prepare
  for dir in build subsys ath ath5k ath9k ath10k ath11k ath12k rt2x00 mt7601u mwl brcm rtl; do
    apply_series bp "$z/package/kernel/mac80211/patches/$dir"
  done
  rm -rf bp/include/linux/{ssb,bcma} bp/include/net/bluetooth
  rm -f bp/include/linux/{cordic,crc8,eeprom_93cx6,wl12xx,mhi}.h bp/include/net/ieee80211.h bp/backport-include/linux/bcm47xx_nvram.h
  echo test > bp/compat_version
  export BACKPORT_DIR="$root/bp" KLIB_BUILD="$k"
  touch bp/.config
  make -C bp allmodconfig
  make -C bp backport-include/backport/autoconf.h
  # allmodconfig does not select B43 debugfs on this test kernel.
  # Compile it as a module with the same bus and debug options it requires.
  grep '^CPTCFG_B43' bp/.config || true
  for sym in B43_BCMA B43_SSB B43_DEBUG; do
    if ! grep -q "^#define CPTCFG_$sym " bp/backport-include/backport/autoconf.h; then
      echo "#define CPTCFG_$sym 1" >> bp/backport-include/backport/autoconf.h
    fi
  done
  local d=drivers/net/wireless
  buildobj bp CPTCFG_B43=m CPTCFG_B43_DEBUG=y CPTCFG_B43_BCMA=y CPTCFG_B43_SSB=y --eval '-include $(BACKPORT_DIR)/.config' net/mac80211/trace.o "$d/intel/iwlwifi/dvm/main.o" "$d/intel/iwlwifi/pcie/gen1_2/trans.o" "$d/ath/carl9170/debug.o" "$d/broadcom/b43/debugfs.o" "$d/broadcom/b43legacy/debugfs.o" "$d/ti/wl1251/acx.o"
}
failed=()
for group in oslec dahdi oaf ovpn rtsp wifi; do
  echo "::group::$group"
  set +e
  (set -e; "$group")
  rc=$?
  set -e
  echo "::endgroup::"
  if ((rc)); then failed+=("$group"); echo "::error::$group check failed"; else echo "PASS $group"; fi
done
echo "Failed groups: ${failed[*]:-none}"
test "${#failed[@]}" = 0
