#!/usr/bin/env bash
# build-image.sh -- build the whole flashable RGB20SX image in one go:
#   U-Boot -> kernel -> desktop (padd, wvkbd sources, font) -> Arch rootfs -> image
#
# Usage (as root; the rootfs step unpacks and chroots):
#   sudo -E scripts/build-image.sh            # everything
#   sudo -E scripts/build-image.sh rootfs     # start at a step, reuse earlier outputs
#
# Steps, in order: uboot kernel desktop rootfs image
# Output: $OUT/rgb20sx-arch-$RGB_FLAVOUR-YYYYMMDD.img.xz and .sha256, plus
# $OUT/size-report-$RGB_FLAVOUR.txt. RGB_FLAVOUR=dev adds compilers, git,
# vim, man pages and SSH (default: minimal).
# CLEAN=1 removes the kernel and U-Boot build trees once they are staged
# (saves ~4 GB; the next run clones the kernel again).
#
# Best on an arm64 Linux host (native: no cross compiler, no emulation),
# which is what .github/workflows/image.yml uses. On x86 it needs
# aarch64-linux-gnu-gcc and qemu-user-static.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx-lfs.env
. "$KIT/config/rgb20sx-lfs.env"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
banner() { printf '\n######## %s ########\n' "$*"; }

steps=(uboot kernel desktop rootfs image)
from=${1:-uboot}
case " ${steps[*]} " in *" $from "*) ;; *) die "unknown step '$from' (one of: ${steps[*]})" ;; esac
[ "$(id -u)" -eq 0 ] || die "run as root (sudo -E keeps WORK/OUT and other overrides)"

started=0 t0=$SECONDS
for step in "${steps[@]}"; do
    [ "$step" = "$from" ] && started=1
    [ "$started" = 1 ] || continue
    banner "$step"
    t=$SECONDS
    case $step in
        uboot)   "$KIT/scripts/build-uboot.sh" ;;
        kernel)  "$KIT/scripts/build-kernel.sh" ;;
        desktop) "$KIT/scripts/build-desktop.sh" ;;
        rootfs)  "$KIT/scripts/build-rootfs.sh" ;;
        image)   "$KIT/scripts/make-image.sh" ${IMAGE_CHECK:+--check} ;;
    esac
    printf '  (%s took %d min)\n' "$step" $(( (SECONDS - t) / 60 ))
    # CLEAN=1 (CI): drop build trees once their outputs are staged in $OUT.
    if [ "${CLEAN:-0}" = 1 ]; then
        case $step in
            kernel) rm -rf "${KSRC:-$WORK/linux}" ;;
            uboot) rm -rf "$WORK/u-boot/build-rgb20sx" "$WORK/tf-a/build" ;;
        esac
    fi
done
banner "done in $(( (SECONDS - t0) / 60 )) min"
ls -lh "$OUT"/*.img* 2>/dev/null || true
