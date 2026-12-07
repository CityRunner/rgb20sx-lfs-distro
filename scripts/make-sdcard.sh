#!/usr/bin/env bash
# make-sdcard.sh -- partition a microSD card (or an image file) for the
# RGB20SX and write U-Boot to it.  DESTROYS ALL DATA on the target.
#
# Layout (MBR, disk id $DISK_ID so PARTUUIDs never change):
#   sector 0         MBR
#   sector 64        u-boot-rockchip.bin (idbloader + u-boot.itb, ~10 MiB)
#   16 MiB           p1  FAT32  label RGBBOOT  /boot  (kernel, DTB, extlinux)
#   16+256 MiB ..    p2  ext4   label lfs      /      (the LFS system)
#
# Usage:
#   sudo scripts/make-sdcard.sh /dev/sdX          # a real card
#   sudo scripts/make-sdcard.sh rgb20sx.img 8G    # an image file (loop device)
#
# Put the card in the slot the stock OS card boots from (usually TF1).
# U-Boot's SPL tries the same slot it was loaded from first.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx-lfs.env
. "$KIT/config/rgb20sx-lfs.env"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

[ $# -ge 1 ] || die "usage: $0 /dev/sdX | image.img [size]"
target=$1
img_size=${2:-8G}
UBOOT_BIN=${UBOOT_BIN:-$OUT/u-boot-rockchip.bin}

[ "$(id -u)" -eq 0 ] || die "run as root (partitioning and mkfs need it)"
for t in sfdisk mkfs.vfat mkfs.ext4 wipefs dd partprobe; do
    command -v "$t" >/dev/null || die "$t not found (util-linux, dosfstools, e2fsprogs, parted)"
done
[ -f "$UBOOT_BIN" ] || die "$UBOOT_BIN missing; run scripts/build-uboot.sh first"

loopdev=""
cleanup() { [ -n "$loopdev" ] && losetup -d "$loopdev" 2>/dev/null || true; }
trap cleanup EXIT

if [ -b "$target" ]; then
    dev=$target
    # Refuse the disk the build machine runs from, and anything mounted.
    rootsrc=$(findmnt -no SOURCE / || true)
    rootdisk=$(lsblk -no PKNAME "$rootsrc" 2>/dev/null || true)
    [ "/dev/$rootdisk" != "$dev" ] || die "$dev holds this machine's root filesystem"
    if lsblk -nro MOUNTPOINT "$dev" | grep -q .; then
        die "$dev has mounted partitions; unmount them first"
    fi
    size=$(lsblk -bdno SIZE "$dev")
    model=$(lsblk -dno MODEL,TRAN "$dev" | xargs)
    echo "Target: $dev  $((size / 1000000000)) GB  ${model:-unknown model}"
    read -r -p "Type the device path again to ERASE it: " answer
    [ "$answer" = "$dev" ] || die "confirmation did not match; nothing written"
else
    log "Creating image $target ($img_size)"
    rm -f "$target"
    truncate -s "$img_size" "$target"
    loopdev=$(losetup --find --show --partscan "$target")
    dev=$loopdev
fi

partdev() { # partdev /dev/sdX 1 -> /dev/sdX1 ; /dev/mmcblk0 1 -> /dev/mmcblk0p1
    case "$1" in *[0-9]) echo "${1}p$2" ;; *) echo "$1$2" ;; esac
}

first=$((FIRST_PART_MIB * 2048))      # MiB -> 512-byte sectors
boot_len=$((BOOT_SIZE_MIB * 2048))

log "Wiping old signatures"
wipefs -a "$dev" >/dev/null
# Clear the old bootloader area too, so a stale U-Boot can't survive.
dd if=/dev/zero of="$dev" bs=512 seek=64 count=$((first - 64)) conv=fsync status=none

log "Writing partition table (disk id $DISK_ID)"
sfdisk --no-reread --no-tell-kernel "$dev" <<EOF
label: dos
label-id: $DISK_ID
unit: sectors

start=$first, size=$boot_len, type=c, bootable
start=$((first + boot_len)), type=83
EOF

log "Writing U-Boot at sector 64"
dd if="$UBOOT_BIN" of="$dev" bs=512 seek=64 conv=fsync,notrunc status=none
ub_end=$(( 64 + ($(stat -c %s "$UBOOT_BIN") + 511) / 512 ))
[ "$ub_end" -lt "$first" ] || die "U-Boot ($ub_end sectors) overlaps partition 1"

partprobe "$dev" 2>/dev/null || true
[ -n "$loopdev" ] && { losetup -d "$loopdev"; loopdev=$(losetup --find --show --partscan "$target"); dev=$loopdev; }
udevadm settle 2>/dev/null || sleep 2

p1=$(partdev "$dev" 1); p2=$(partdev "$dev" 2)
log "Formatting $p1 (FAT32, RGBBOOT) and $p2 (ext4, lfs)"
mkfs.vfat -F 32 -n RGBBOOT "$p1" >/dev/null
mkfs.ext4 -q -F -L lfs "$p2"

id=${DISK_ID#0x}
log "Done"
cat <<EOF
  boot  $p1  PARTUUID=${id}-01
  root  $p2  PARTUUID=${id}-02
Next: scripts/install-to-card.sh $target   (kernel, DTB, extlinux, modules)
EOF
