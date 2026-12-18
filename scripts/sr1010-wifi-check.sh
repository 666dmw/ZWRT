#!/usr/bin/env bash
# Isolated ARM64 compile check only. No firmware, signing, or release.
set -euo pipefail
export LC_ALL=C
z=$(pwd)
root=$(mktemp -d "$RUNNER_TEMP/zwrt-wireless.XXXXXXXX")
k=$root/linux
cd "$root"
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

export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
aarch64-linux-gnu-gcc --version
patch -s -d linux -p1 < "$z/scripts/sr1010-kmods/b43-blockio.patch"
make -s -C "$k" defconfig
"$k/scripts/config" --file "$k/.config" -e PTP_1588_CLOCK -e PCI -e WLAN -e NET -e USB -e DEBUG_FS -e FTRACE -e MODULES -e BCMA -e SSB -e SPI -e MMC -e CRC7 -e FW_LOADER
make -s -C "$k" olddefconfig
make -s -C "$k" -j4 modules_prepare

# Replicate the wireless patch selection in scripts/sr1010-kmods/prepare.sh.
cd "$z"
patchdir=scripts/sr1010-kmods
wifi=package/kernel/mac80211/patches
grep -Fq debugfs_real_fops "$wifi/build/400-restore-old-debugfs_fops.patch"
unlink "$wifi/build/400-restore-old-debugfs_fops.patch"
install -m644 "$patchdir/wifi73.patch" "$wifi/build/990-sr1010-wifi73.patch"
install -m644 "$patchdir/ath9k.patch" "$wifi/ath9k/990-sr1010-gpio.patch"
install -m644 "$patchdir/rtl8723bs.patch" "$wifi/rtl/990-sr1010-aes-api.patch"
cd "$root"
fetch bp 6c73e62e94ac5c8fcf3c7494a3692744cc4dd3dfe8da2a22539639ef7f39c70e https://github.com/openwrt/backports/releases/download/backports-v6.18.67/backports-6.18.67.tar.zst https://sources.openwrt.org/backports-6.18.67.tar.zst
cp bp/include/linux/overflow.h overflow.orig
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

cp bp/.config "$z/wifi.config"
mod=drivers/net/wireless/intel/iwlwifi
ti=drivers/net/wireless/ti
for sym in CFG80211 MAC80211 IWLWIFI IWLDVM IWLMVM IWLMLD WLCORE WLCORE_SDIO WL12XX WL18XX; do
  grep -Fx "CPTCFG_$sym=m" bp/.config || { echo "::error::Missing $sym in backports config"; exit 1; }
done
if grep -w at_least "bp/$mod/iwl-trans.c" || grep -w sys_realtime "bp/$mod/"{mvm,mld}/ptp.c; then
  echo "::error::Old Intel identifiers still present after patching"
  exit 1
fi
targets=(net/wireless/cfg80211.o net/mac80211/mac80211.o "$mod/iwlwifi.o"
         "$mod/dvm/iwldvm.o" "$mod/mvm/iwlmvm.o" "$mod/mld/iwlmld.o"
         "$ti/wlcore/cmd.o" "$ti/wlcore/wlcore.o" "$ti/wlcore/wlcore_sdio.o"
         "$ti/wl12xx/wl12xx.o" "$ti/wl18xx/wl18xx.o")
# Kconfig emits two literal quotes for an empty optional directory. A direct
# Make include would treat those quotes as a pathname. Preserve real paths
# and leave both signed-regdb verification and the built-in keys enabled.
make_args=()
if grep -Fxq 'CPTCFG_CFG80211_EXTRA_REGDB_KEYDIR=""' bp/.config; then
  make_args+=(CPTCFG_CFG80211_EXTRA_REGDB_KEYDIR=)
fi
kbuild=(make -C "$k" -k -j4 M="$BACKPORT_DIR" --eval '-include $(BACKPORT_DIR)/.config' "${make_args[@]}")
# Reproduce the full build failure with the original header, then repeat
# the exact same compile with the only difference being the fixed header.
hdr=bp/include/linux/overflow.h
mv "$hdr" overflow.fixed
cp overflow.orig "$hdr"
if "${kbuild[@]}" "$ti/wlcore/cmd.o" > "$z/wifi-before.log" 2>&1; then
  echo '::error::The unpatched wlcore probe unexpectedly succeeded'
  exit 1
fi
if ! grep -Eq 'slab.h:.*error:.*__set_flex_counter' "$z/wifi-before.log"; then
  cat "$z/wifi-before.log"
  exit 1
fi
echo 'REPRODUCED wlcore/cmd.o: missing __set_flex_counter in slab.h'
mv overflow.fixed "$hdr"
"${kbuild[@]}" "$ti/wlcore/cmd.o"
test -s "bp/$ti/wlcore/cmd.o"
echo 'PASS wlcore/cmd.o with native overflow.h'

# Compile every module selected by backports allmodconfig. modules.order
# stops just before modpost, which needs the full kernel Module.symvers.
"${kbuild[@]}" modules.order
test -s bp/modules.order
cp bp/modules.order "$z/wifi-modules.order"
echo "Selected backports modules: $(wc -l < bp/modules.order)"
if grep -Fxq 'CPTCFG_CFG80211_USE_KERNEL_REGDB_KEYS=y' bp/.config; then
  test -s bp/net/wireless/shipped-certs.o
  echo 'PASS built-in regulatory certificates'
fi
for obj in "${targets[@]}" "$mod/iwl-trans.o" "$mod/mvm/ptp.o" "$mod/mld/ptp.o"; do
  test -s "bp/$obj"
  readelf -h "bp/$obj" | grep -Eq 'Machine:.*AArch64'
  echo "PASS AArch64 $obj"
done
echo "Total wireless objects: $(find bp -type f -name '*.o' | wc -l)"
