#!/usr/bin/env bash
# CI only. Run from the fresh zwrt checkout with the workspace as its parent.
set -euo pipefail
export LC_ALL=C
cache="$GITHUB_WORKSPACE/sr-cache"
[[ $PWD == "$GITHUB_WORKSPACE/zwrt" ]]
mkdir -p "$cache"

note() {
  echo "$*"
  printf '%s\n' "- $*" >> "$GITHUB_STEP_SUMMARY"
}

# Feed indexes and worktrees are rebuilt. Store only Git objects, never
# credentials, hooks, refs, working-tree patches, or the checkout's .git.
feed_objects() {
  local mode=$1 name=$2 repo=$3 remote=$4 pin=$5 dest
  [[ $name =~ ^[a-zA-Z0-9_-]+$ && $pin =~ ^[0-9a-f]{40}$ ]] || return 0
  dest="$cache/inputs/git/$name"
  if [[ $mode == freeze ]]; then
    mkdir -p "$dest"
    cp -a "$repo/.git/objects" "$dest/"
    if [[ -f $repo/.git/shallow ]]; then cp "$repo/.git/shallow" "$dest/"; fi
  elif [[ -d $dest/objects && ! -e $repo ]]; then
    local tmp
    tmp=$(mktemp -d "$cache/feed-XXXXXX")
    if git init -q "$tmp" &&
       git -C "$tmp" remote add origin "$remote" &&
       cp -a "$dest/objects" "$tmp/.git/" &&
       { [[ ! -f $dest/shallow ]] || cp "$dest/shallow" "$tmp/.git/shallow"; } &&
       git -C "$tmp" checkout -q --detach "$pin" &&
       [[ $(git -C "$tmp" rev-parse HEAD) == "$pin" ]]; then
      mkdir -p "$(dirname "$repo")"
      mv "$tmp" "$repo"
      echo "Reused Git objects for $name at $pin"
    else
      echo "::warning::Cannot restore $name, using normal fetch"
    fi
  fi
}

feeds() {
  local kind name url apps
  while read -r kind name url || [[ -n $kind ]]; do
    [[ $kind == src-git && $url == *^* ]] || continue
    feed_objects "$1" "$name" "feeds/$name" "${url%%^*}" "${url##*^}"
  done < feeds.conf.default
  apps=$(sed -n 's/^apps_rev=//p' scripts/sr1010-full.sh)
  feed_objects "$1" luci-apps "$GITHUB_WORKSPACE/luci-apps" https://github.com/666dmw/luci-apps.git "$apps"
}

# Include the ABI and build inputs of each layer but not the changing OTA
# revision or a run number. Tools and compiler caches never use prefix hits.
digest() { sha256sum | cut -d ' ' -f1; }
valid_toolchain_dir() {
  [[ $1 == "$PWD/staging_dir/${1##*/}" && ${1##*/} =~ ^toolchain-aarch64[a-zA-Z0-9_.+-]*$ ]]
}

keys() {
  local host cross downloads tc enabled
  tc=$(make -s --no-print-directory val.TOOLCHAIN_DIR | tail -n 1)
  enabled=$(make -s --no-print-directory val.tools_enabled | tail -n 1)
  valid_toolchain_dir "$tc" && [[ $enabled =~ ^[yn[:space:]]+$ ]] || return 1
  host=$(
    {
      echo "$PWD $RUNNER_OS $RUNNER_ARCH ${ImageOS:-ubuntu24}"
      gcc -dumpmachine
      gcc -dumpfullversion
      dpkg-query -W gcc g++ binutils libc6 libstdc++6 make python3 libssl-dev
      git ls-tree HEAD -- Makefile rules.mk tools include config Config.in \
        scripts/sr1010-cache.sh scripts/config scripts/config.guess scripts/config.sub \
        scripts/mkhash.c scripts/sr1010-ubuntu.txt scripts/patch-specs.sh
      echo "$enabled"
      grep -E '^CONFIG_(CCACHE|TOOLS_|BUILD_|HOST_|USE_LLVM|USE_MOLD|USE_NINJA|TOOLCHAIN_|SDK|DEVEL)' .config
    } | digest
  )
  cross=$(
    {
      echo "$host $tc"
      git ls-tree HEAD -- toolchain target/linux/generic target/linux/zte
      # Include the effective target patches, including the CI overlay.
      find target/linux/zte -type f -print0 | sort -z | xargs -0 sha256sum
      grep '^CONFIG_' .config | sed '/^CONFIG_VERSION_/d'
    } | digest
  )
  downloads=$(
    {
      git ls-tree -r HEAD -- package tools toolchain include target/linux/zte \
        feeds.conf.default scripts/sr1010-full.sh scripts/sr1010-kmods |
        awk '$4 ~ /Makefile$|[.]mk$|feeds[.]conf[.]default$|[.]sh$/'
      sha256sum configs/full.config
      sed '/^ZWRT /d' ../revisions.txt
    } | digest
  )
  printf 'host=%s\ncross=%s\ndl=%s\ntc=%s\n' "$host" "$cross" "$downloads" "$tc" >> "$GITHUB_OUTPUT"
}

# Snapshots are installed outputs from the native stamp target *before*
# target/linux or package/compile. They contain neither target staging nor
# build_dir, kernel object files, APKs or image signing keys.
snapshot() {
  local kind=$1 stage=$2
  mkdir -p "$cache/$kind" || return 1
  tar -cf "$cache/$kind/installed.tar" -C "$stage" . || return 1
  (cd "$cache/$kind" && sha256sum installed.tar > SHA256SUMS)
}

host_ok() {
  local root=$1
  local stamps=("$root"/stamp/.tools_compile_*)
  [[ ${#stamps[@]} == 1 && -f ${stamps[0]} && -x $root/bin/mkhash &&
     -x $root/bin/ccache && -x $root/bin/zstd && -x $root/bin/flock ]] &&
    "$root/bin/ccache" --version >/dev/null &&
    "$root/bin/zstd" --version >/dev/null
}

cross_ok() {
  local -x GCC_HONOUR_COPTS=s STAGING_DIR="$PWD/staging_dir"
  local root=$1 cc="$1/bin/aarch64-openwrt-linux-musl-gcc"
  [[ -f $root/stamp/.toolchain_compile && -f $root/stamp/.gcc_final_installed &&
     -s $root/info.mk && -x $cc ]] &&
    [[ $("$cc" -dumpmachine) == aarch64* ]] &&
    printf '#include <stdio.h>\nint main(void){return puts("OK");}\n' |
      "$cc" -x c - -o "$cache/test-arm64" &&
    readelf -h "$cache/test-arm64" | grep -q 'AArch64'
}

reuse() {
  local kind=$1 stage=$2 hit=$3 dir="$cache/$1"
  [[ $hit == true && -f $dir/installed.tar && -f $dir/SHA256SUMS ]] || return 1
  (cd "$dir" && sha256sum -c SHA256SUMS) || return 1
  mkdir -p "$dir/unpacked" || return 1
  tar -xf "$dir/installed.tar" -C "$dir/unpacked" || return 1
  # The configure phase already created the prerequisite tools. Keep them
  # until the restored installation has passed its smoke test in place.
  if [[ -e $stage ]]; then mv "$stage" "$dir/original" || return 1; fi
  if mv "$dir/unpacked" "$stage" && "${kind}_ok" "$stage"; then
    return 0
  fi
  if [[ -e $stage ]]; then mv "$stage" "$dir/invalid" || exit 1; fi
  if [[ -e $dir/original ]]; then mv "$dir/original" "$stage" || exit 1; fi
  return 1
}

bootstrap() {
  local tc=$TC_DIR host=staging_dir/host warm_host=false warm_cross=false jobs status=0
  if ! valid_toolchain_dir "$tc"; then
    note "No compatible SDK cache key. Falling back to a native build."
    make -j6 download || make -j1 V=s download
    echo 'dl_ready=true' >> "$GITHUB_OUTPUT"
    return
  fi
  jobs=$(nproc)
  if ((jobs > 8)); then jobs=8; fi
  unset IGNORE_ERRORS
  if reuse host "$host" "$HOST_HIT"; then
    # Fresh checkouts reset source mtimes. Only refresh real, verified
    # aggregate stamps. Do not manufacture stamps for individual packages.
    mkdir -p build_dir/host/stamp
    touch -c "$host"/stamp/.tools_compile_*
    warm_host=true
    if reuse cross "$tc" "$CROSS_HIT"; then
      touch -c "$tc/stamp/.toolchain_compile"
      warm_cross=true
    fi
  fi
  note "Installed host tools reused: $warm_host. AArch64 compiler reused: $warm_cross."
  make -j6 download || make -j1 V=s download
  echo 'dl_ready=true' >> "$GITHUB_OUTPUT"
  # This is the same prerequisite used by 'make world'. OpenWrt performs
  # its usual dependency checks even on an exact cache hit.
  make -j"$jobs" BUILD_LOG=1 "$tc/stamp/.toolchain_compile" || status=$?
  # A completed host installation is still useful if GCC itself fails.
  if ! host_ok "$host"; then
    echo '::warning::Host tool validation failed, no new toolchain cache'
    return "$status"
  fi
  if [[ $HOST_HIT != true ]]; then
    if snapshot host "$host"; then echo 'host_ready=true' >> "$GITHUB_OUTPUT"
    else echo '::warning::Unable to snapshot host tools'; fi
  fi
  if ((status)); then return "$status"; fi
  if ! cross_ok "$tc"; then
    echo '::warning::Compiler validation failed, no new compiler cache'
    return 0
  fi
  if [[ $CROSS_HIT != true ]]; then
    if snapshot cross "$tc"; then echo 'cross_ready=true' >> "$GITHUB_OUTPUT"
    else echo '::warning::Unable to snapshot compiler'; fi
  fi
  note "Toolchain validation passed. GCC produced an AArch64 executable."
  echo 'verified=true' >> "$GITHUB_OUTPUT"
}

case "$1" in
  seed|freeze) feeds "$1" ;;
  keys) keys ;;
  bootstrap) bootstrap ;;
  *) exit 2 ;;
esac
