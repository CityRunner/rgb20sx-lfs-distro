#!/usr/bin/env bash
# build-kernel.sh -- build a mainline kernel for the Powkiddy RGB20SX.
#
#   defconfig  +  config/rgb20sx.config  ->  olddefconfig  ->  symbol check
#   -> Image, rk3566-powkiddy-rgb20sx.dtb, modules (staged, stripped)
#
# Usage:
#   scripts/build-kernel.sh                 # fetch (first run) + build
#   KSRC=/path/to/linux scripts/build-kernel.sh   # use an existing tree,
#                                           # e.g. the LFS book's tarball
#   STRICT=1 scripts/build-kernel.sh        # stop if any symbol was dropped
#   EXTRA_FRAGMENT=my.config scripts/build-kernel.sh  # add your own options
#
# Output in $OUT/kernel/: Image, the DTB, config, modules/ (lib/modules/...)
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx-lfs.env
. "$KIT/config/rgb20sx-lfs.env"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

FRAG="$KIT/config/rgb20sx.config"
: "${KSRC:=$WORK/linux}"
: "${STRICT:=0}"
: "${EXTRA_FRAGMENT:=}"
KO="$KSRC/build-rgb20sx"
DEST="$OUT/kernel"

command -v "${CROSS_COMPILE}gcc" >/dev/null \
    || die "${CROSS_COMPILE}gcc not found (set CROSS_COMPILE or install a cross gcc)."

if [ ! -f "$KSRC/Makefile" ]; then
    log "Cloning $LINUX_GIT @ $LINUX_REF (shallow)"
    mkdir -p "$(dirname "$KSRC")"
    # git.kernel.org first; if it can't be reached, the same stable branches
    # from the GitHub mirror.
    git clone --depth 1 --branch "$LINUX_REF" "$LINUX_GIT" "$KSRC" \
        || { rm -rf "$KSRC"; log "Retrying from $LINUX_GIT_MIRROR"
             git clone --depth 1 --branch "$LINUX_REF" "$LINUX_GIT_MIRROR" "$KSRC"; }
fi

dts="$KSRC/arch/arm64/boot/dts/${DTB_PATH%.dtb}.dts"
[ -f "$dts" ] || die "$DTB_NAME source not in this tree; you need Linux 6.13 or newer."

kmake() { make -C "$KSRC" O="$KO" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" "$@"; }

log "Configuring: defconfig + $(basename "$FRAG")${EXTRA_FRAGMENT:+ + $EXTRA_FRAGMENT}"
mkdir -p "$KO"
kmake defconfig
frags=("$FRAG")
[ -n "$EXTRA_FRAGMENT" ] && frags+=("$EXTRA_FRAGMENT")
"$KSRC/scripts/kconfig/merge_config.sh" -m -O "$KO" "$KO/.config" "${frags[@]}"
kmake olddefconfig

# ---- Check that every requested symbol survived olddefconfig ---------------
log "Checking requested options against the final .config"
missing=0
for f in "${frags[@]}"; do
    while IFS= read -r line; do
        case "$line" in
            "# CONFIG_"*" is not set")
                # A switched-off option that something else turned back on
                sym=${line#\# }; sym=${sym%% *}
                if grep -qE "^${sym}=[ym]" "$KO/.config"; then
                    printf '  %-40s wanted off  got: %s\n' "$sym" "$(grep -E "^${sym}=" "$KO/.config")"
                    missing=$((missing + 1))
                fi
                continue ;;
            CONFIG_*=*) ;;
            *) continue ;;
        esac
        sym=${line%%=*}
        if ! grep -qxF "$line" "$KO/.config"; then
            got=$(grep -E "^(# )?${sym}[= ]" "$KO/.config" || echo 'absent (unknown symbol?)')
            printf '  %-40s wanted %-4s got: %s\n' "$sym" "${line#*=}" "$got"
            missing=$((missing + 1))
        fi
    done < "$f"
done
if [ "$missing" -eq 0 ]; then
    echo "  all requested options are set"
else
    echo "  $missing option(s) differ. Look each up with: make O=$KO menuconfig, then '/'"
    [ "$STRICT" = 1 ] && die "STRICT=1 and options were dropped"
fi

# ---- Build -------------------------------------------------------------------
log "Building Image, modules and $DTB_NAME with $(nproc) jobs"
kmake -j"$(nproc)" Image modules "$DTB_PATH"
krel=$(kmake -s kernelrelease)

log "Staging into $DEST"
rm -rf "$DEST"
mkdir -p "$DEST/modules"
cp "$KO/arch/arm64/boot/Image" "$DEST/Image"
cp "$KO/arch/arm64/boot/dts/$DTB_PATH" "$DEST/$DTB_NAME"
cp "$KO/.config" "$DEST/config-$krel"
kmake INSTALL_MOD_PATH="$DEST/modules" INSTALL_MOD_STRIP=1 modules_install
echo "$krel" > "$DEST/kernelrelease"

log "Done: kernel $krel"
ls -l "$DEST"
cat <<EOF

Firmware the kernel will ask for (copy from linux-firmware into
\$LFS/lib/firmware, keeping the paths):
  rtw88/rtw8723d_fw.bin
  rtl_bt/rtl8723ds_fw.bin
  rtl_bt/rtl8723ds_config.bin
EOF
