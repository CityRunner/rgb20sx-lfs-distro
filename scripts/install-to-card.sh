#!/usr/bin/env bash
# install-to-card.sh -- put the kernel, DTB, extlinux.conf and modules onto a
# card made by make-sdcard.sh, and optionally copy a finished LFS tree.
#
# Usage:
#   sudo scripts/install-to-card.sh /dev/sdX                 # kernel only
#   sudo scripts/install-to-card.sh /dev/sdX --rootfs $LFS   # + LFS system
#   sudo scripts/install-to-card.sh rgb20sx.img --rootfs $LFS
#
# Kernel-only mode is the bring-up test: with an empty root partition the
# kernel should light the panel, print its log on screen and serial, then
# stop at "Kernel panic ... unable to mount root fs" or "No working init".
# Reaching that line proves bootloader, DTB, display and SD driver work.
#
# The previous Image/DTB are kept as Image.prev / *.dtb.prev and offered in
# the boot menu, so a bad kernel never locks you out.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx-lfs.env
. "$KIT/config/rgb20sx-lfs.env"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

[ $# -ge 1 ] || die "usage: $0 /dev/sdX|image.img [--rootfs DIR]"
target=$1; shift
rootfs=""
while [ $# -gt 0 ]; do
    case "$1" in
        --rootfs) rootfs=${2:?--rootfs needs a directory}; shift 2 ;;
        *) die "unknown option $1" ;;
    esac
done
[ "$(id -u)" -eq 0 ] || die "run as root (mounting needs it)"

K="$OUT/kernel"
[ -f "$K/Image" ] && [ -f "$K/$DTB_NAME" ] || die "no kernel in $K; run scripts/build-kernel.sh"
krel=$(cat "$K/kernelrelease")
if [ -n "$rootfs" ]; then
    [ -x "$rootfs/sbin/init" ] || [ -L "$rootfs/sbin/init" ] \
        || die "$rootfs has no /sbin/init -- is it a finished LFS tree?"
    command -v rsync >/dev/null || die "rsync not found"
fi

loopdev=""; mnt=""
cleanup() {
    if [ -n "$mnt" ]; then
        umount "$mnt/root/boot" 2>/dev/null || true
        umount "$mnt/root" 2>/dev/null || true
        rmdir "$mnt/root" 2>/dev/null || true
        rmdir "$mnt" 2>/dev/null || true
    fi
    [ -n "$loopdev" ] && losetup -d "$loopdev" 2>/dev/null || true
}
trap cleanup EXIT

if [ -b "$target" ]; then
    dev=$target
else
    [ -f "$target" ] || die "$target is neither a block device nor an image file"
    loopdev=$(losetup --find --show --partscan "$target"); dev=$loopdev
    udevadm settle 2>/dev/null || sleep 1
fi
case "$dev" in *[0-9]) p1=${dev}p1; p2=${dev}p2 ;; *) p1=${dev}1; p2=${dev}2 ;; esac
[ "$(blkid -s LABEL -o value "$p1")" = RGBBOOT ] || die "$p1 is not labelled RGBBOOT (run make-sdcard.sh first)"
[ "$(blkid -s LABEL -o value "$p2")" = lfs ] || die "$p2 is not labelled lfs (run make-sdcard.sh first)"

mnt=$(mktemp -d /tmp/rgb20sx.XXXXXX)
mkdir -p "$mnt/root"
mount "$p2" "$mnt/root"
mkdir -p "$mnt/root/boot"
mount "$p1" "$mnt/root/boot"
B="$mnt/root/boot"

if [ -n "$rootfs" ]; then
    log "Copying LFS tree from $rootfs (this takes a while on SD)"
    # /boot is the FAT partition; /sources and /tools are build leftovers.
    rsync -aHAX --numeric-ids --info=progress2 \
        --exclude='/boot/*' --exclude='/sources/' --exclude='/tools/' \
        --exclude='/proc/*' --exclude='/sys/*' --exclude='/dev/*' \
        --exclude='/run/*' --exclude='/tmp/*' \
        "$rootfs"/ "$mnt/root"/
fi

log "Installing kernel $krel"
[ -f "$B/Image" ] && mv -f "$B/Image" "$B/Image.prev"
[ -f "$B/$DTB_NAME" ] && mv -f "$B/$DTB_NAME" "$B/$DTB_NAME.prev"
cp "$K/Image" "$B/Image"
cp "$K/$DTB_NAME" "$B/$DTB_NAME"
cp "$K/config-$krel" "$B/config-$krel"

id=${DISK_ID#0x}
mkdir -p "$B/extlinux"
sed -e "s|@KREL@|$krel|g" \
    -e "s|@DTB_NAME@|$DTB_NAME|g" \
    -e "s|@ROOT_PARTUUID@|${id}-02|g" \
    -e "s|@SERIAL_CONSOLE@|$SERIAL_CONSOLE|g" \
    "$KIT/boot/extlinux.conf.in" > "$B/extlinux/extlinux.conf"
grep -q '@' "$B/extlinux/extlinux.conf" && die "unfilled placeholder left in extlinux.conf"

log "Installing modules into /lib/modules/$krel"
mkdir -p "$mnt/root/lib/modules"
rm -rf "$mnt/root/lib/modules/$krel"
cp -a "$K/modules/lib/modules/$krel" "$mnt/root/lib/modules/"
rm -f "$mnt/root/lib/modules/$krel/build" "$mnt/root/lib/modules/$krel/source"

missing_fw=""
for fw in rtw88/rtw8723d_fw.bin rtl_bt/rtl8723ds_fw.bin rtl_bt/rtl8723ds_config.bin; do
    [ -f "$mnt/root/lib/firmware/$fw" ] || missing_fw="$missing_fw $fw"
done

sync
log "Done"
echo "  boot: Image, $DTB_NAME, extlinux/extlinux.conf (root=PARTUUID=${id}-02)"
echo "  root: /lib/modules/$krel${rootfs:+, LFS tree from $rootfs}"
[ -z "$missing_fw" ] || echo "  note: WiFi/BT firmware not on the card yet:$missing_fw"
