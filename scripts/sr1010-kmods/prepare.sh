#!/usr/bin/env bash
# Run inside the disposable ZWRT checkout, after updating feeds and before
# installing their symlinks. Keep LuCI, routing and unrelated packages pinned.
set -euo pipefail
export LC_ALL=C
patchdir=scripts/sr1010-kmods
report=$1
# Keep the dependency generator local to this disposable SR1010 build.
if ! grep -Fq 'my $negation;' scripts/package-metadata.pl; then
  patch -p1 --batch --forward < "$patchdir/metadata.patch"
fi
overlay_feed() {
  local feed=$1 expected=$2 rev=$3
  shift 3
  local repo=feeds/$feed
  if [[ $(git -C "$repo" rev-parse HEAD) != "$expected" ]]; then
    echo "::error::Review $feed kernel package compatibility before changing its pinned snapshot"
    return 1
  fi
  if ! git -C "$repo" cat-file -e "$rev^{commit}" 2>/dev/null; then
    git -C "$repo" fetch --no-tags --depth=1 origin "$rev"
    test "$(git -C "$repo" rev-parse FETCH_HEAD)" = "$rev"
  fi
  git -C "$repo" restore --source="$rev" --worktree -- "$@"
  printf '%s overlay %s %s\n' "$feed" "$rev" "$*" >> "$report"
  for path in "$@"; do test -s "$repo/$path/Makefile"; done
}
overlay_feed packages 3f37537ae8f410bd300852330a0e540d71c70a95 \
  1b1c520da8b5249c6c902e42bf6685c21c5e4d55 \
  kernel/fibocom-qmi-wwan kernel/quectel-qmi-wwan kernel/ovpn-dco \
  kernel/v4l2loopback net/jool net/xtables-addons
overlay_feed telephony c58ec5a6703966dcccb53d0919698c8aba3a9ef5 \
  06feffc2c154993f555b43756ef7db6dd7e58225 \
  libs/dahdi-linux libs/oslec net/rtpengine

for driver in fibocom quectel; do
  grep -qF 'hrtimer_setup(' feeds/packages/kernel/"$driver"-qmi-wwan/patches/*.patch
done
grep -qF 'ccflags-y' feeds/telephony/libs/dahdi-linux/patches/211-*.patch
grep -qF 'ccflags-y' feeds/telephony/net/rtpengine/patches/105-*.patch

patch_for() {
  test -d "$2"
  install -Dm644 "$patchdir/$1.patch" "$2/patches/990-sr1010-$1.patch"
}
for driver in nat46 r8101 r8152; do patch_for "$driver" "package/kernel/$driver"; done
# Build the echo provider before DAHDI, even if only the base driver is requested.
grep -q "EXPORT_SYMBOL_GPL(oslec_update)" feeds/telephony/libs/oslec/src/echo.c
sed -i '/^PKG_EXTMOD_SUBDIRS:=drivers\/dahdi/aPKG_BUILD_DEPENDS+=oslec' feeds/telephony/libs/dahdi-linux/Makefile
grep -Fxq "PKG_BUILD_DEPENDS+=oslec" feeds/telephony/libs/dahdi-linux/Makefile
patch_for dahdi feeds/telephony/libs/dahdi-linux
patch_for ovpn-version feeds/packages/kernel/ovpn-dco
patch_for rtsp feeds/packages/net/xtables-addons
patch_for xtables feeds/packages/net/xtables-addons

# mac80211 runs its own PatchDir sequence. The ath9k handler was introduced
# by OpenWrt patch 548. b43 needs BLOCKIO in the native bus modules, too.
wifi=package/kernel/mac80211/patches
# The old-kernel workaround reintroduces debugfs_real_fops in three drivers.
# Keep upstream debugfs_get_aux on 7.3. This is a disposable checkout.
grep -Fq debugfs_real_fops "$wifi/build/400-restore-old-debugfs_fops.patch"
unlink "$wifi/build/400-restore-old-debugfs_fops.patch"
install -m644 "$patchdir/wifi73.patch" "$wifi/build/990-sr1010-wifi73.patch"
install -m644 "$patchdir/ath9k.patch" "$wifi/ath9k/990-sr1010-gpio.patch"
install -m644 "$patchdir/rtl8723bs.patch" "$wifi/rtl/990-sr1010-aes-api.patch"
install -m644 "$patchdir/b43-blockio.patch" target/linux/zte/patches-7.3/991-sr1010-b43-blockio.patch

oaf=feeds/packages/net/open-app-filter/Makefile
sed -i '/^define KernelPackage\/oaf$/iinclude $(TOPDIR)/scripts/sr1010-kmods/oaf.mk' "$oaf"
grep -Fxq 'include $(TOPDIR)/scripts/sr1010-kmods/oaf.mk' "$oaf"

# The initial feed indexes describe the old package versions.
./scripts/feeds update -i packages telephony
