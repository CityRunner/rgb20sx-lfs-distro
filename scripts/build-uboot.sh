#!/usr/bin/env bash
# build-uboot.sh -- build u-boot-rockchip.bin for the Powkiddy RGB20SX.
#
# Boot chain produced:
#   BootROM -> TPL (Rockchip DDR blob, closed) -> U-Boot SPL -> BL31 (Rockchip, closed)
#           -> U-Boot proper -> extlinux.conf -> Linux
#
# Needs on the build machine: git, make, gcc, an aarch64 cross gcc on x86,
# bison, flex, swig, python3 with pyelftools + setuptools, libssl-dev,
# libgnutls28-dev (Debian names; adjust for your distro).
#
# Usage: scripts/build-uboot.sh            # fetch (first run) + build
#        BL31_SOURCE=tfa scripts/build-uboot.sh   # upstream TF-A, no SCMI
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx.env
. "$KIT/config/rgb20sx.env"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

fetch() { # fetch <url> <ref> <dir>   (ref: a tag, a branch or a full commit id)
    local url=$1 ref=$2 dir=$3
    if [ -d "$dir/.git" ]; then
        if [[ $ref =~ ^[0-9a-f]{40}$ ]] && [ "$(git -C "$dir" rev-parse HEAD)" != "$ref" ]; then
            log "Moving $dir to $ref"
            git -C "$dir" fetch --depth 1 origin "$ref"
            git -C "$dir" checkout -q --detach FETCH_HEAD
        fi
        log "Using existing $dir ($(git -C "$dir" describe --always --tags 2>/dev/null || echo '?'))"
    elif [[ $ref =~ ^[0-9a-f]{40}$ ]]; then
        log "Cloning $url @ ${ref:0:12}"
        git init -q "$dir"
        git -C "$dir" remote add origin "$url"
        git -C "$dir" fetch --depth 1 origin "$ref"
        git -C "$dir" checkout -q --detach FETCH_HEAD
    else
        log "Cloning $url @ $ref"
        git clone --depth 1 --branch "$ref" "$url" "$dir"
    fi
}

newest() { # newest <dir> <extended-regex>  -> highest-versioned match
    find "$1" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null \
        | grep -E "$2" | sort -V | tail -n 1
}

command -v "${CROSS_COMPILE}gcc" >/dev/null \
    || die "${CROSS_COMPILE}gcc not found. Install your distro's aarch64 cross gcc or set CROSS_COMPILE."
python3 -c 'import elftools' 2>/dev/null \
    || die "python3 pyelftools missing (Debian: python3-pyelftools)."

mkdir -p "$WORK" "$OUT"
fetch "$RKBIN_GIT" "$RKBIN_REF" "$WORK/rkbin"
fetch "$UBOOT_GIT" "$UBOOT_REF" "$WORK/u-boot"

# ---- DDR init blob (TPL) ----------------------------------------------------
RK35="$WORK/rkbin/bin/rk35"
ddr=$(newest "$RK35" '^rk3566_ddr_1056MHz_v[0-9.]+\.bin$')
[ -n "$ddr" ] || ddr=$(newest "$RK35" '^rk3568_ddr_1056MHz_v[0-9.]+\.bin$')
[ -n "$ddr" ] || die "No rk3566/rk3568 1056MHz DDR blob found in $RK35"
export ROCKCHIP_TPL="$RK35/$ddr"
log "DDR blob (TPL): $ddr"

# ---- BL31 -----------------------------------------------------------------
case "$BL31_SOURCE" in
    tfa)
        fetch "$TFA_GIT" "$TFA_REF" "$WORK/tf-a"
        log "Building TF-A BL31 (PLAT=rk3568)"
        make -C "$WORK/tf-a" CROSS_COMPILE="$CROSS_COMPILE" PLAT=rk3568 \
             -j"$(nproc)" bl31
        export BL31="$WORK/tf-a/build/rk3568/release/bl31/bl31.elf"
        ;;
    rkbin)
        bl31=$(newest "$RK35" '^rk3568_bl31_v[0-9.]+\.elf$')
        [ -n "$bl31" ] || die "No rk3568_bl31_v*.elf in $RK35"
        export BL31="$RK35/$bl31"
        ;;
    *) die "BL31_SOURCE must be 'tfa' or 'rkbin' (got '$BL31_SOURCE')" ;;
esac
[ -f "$BL31" ] || die "BL31 not found at $BL31"
log "BL31: $BL31"

# ---- U-Boot ---------------------------------------------------------------
UB_O="$WORK/u-boot/build-rgb20sx"
log "Configuring U-Boot ($UBOOT_DEFCONFIG)"
make -C "$WORK/u-boot" O="$UB_O" CROSS_COMPILE="$CROSS_COMPILE" "$UBOOT_DEFCONFIG"
log "Building U-Boot"
make -C "$WORK/u-boot" O="$UB_O" CROSS_COMPILE="$CROSS_COMPILE" -j"$(nproc)" 2>&1 \
    | tee "$UB_O/build.log"

img="$UB_O/u-boot-rockchip.bin"
[ -f "$img" ] || die "U-Boot build finished but $img is missing"
# binman only warns (exit 0) when TPL or BL31 is missing and leaves a
# placeholder in the image, so check its log explicitly.
if grep -q 'missing external blobs' "$UB_O/build.log"; then
    die "binman reports missing blobs (TPL or BL31); the image would not boot."
fi

cp "$img" "$OUT/u-boot-rockchip.bin"
{
    echo "u-boot   $UBOOT_REF ($(git -C "$WORK/u-boot" rev-parse --short HEAD))"
    echo "defconfig $UBOOT_DEFCONFIG"
    echo "tpl      $ddr"
    echo "bl31     $BL31_SOURCE: $(basename "$BL31")"
} > "$OUT/u-boot-rockchip.txt"

log "Done: $OUT/u-boot-rockchip.bin ($(stat -c %s "$OUT/u-boot-rockchip.bin") bytes)"
echo "  scripts/make-image.sh writes it at sector 64 of the image"
