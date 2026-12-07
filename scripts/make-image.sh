#!/usr/bin/env bash
# make-image.sh -- assemble the flashable card image from the build outputs.
#
# Usage:
#   sudo scripts/make-image.sh            # -> $OUT/rgb20sx-arch-FLAVOUR-YYYYMMDD.img(.xz)
#   sudo scripts/make-image.sh --check    # also fsck every partition (loop device)
#   NO_XZ=1 ...                           # skip compression
#
# Inputs: $OUT/u-boot-rockchip.bin, $OUT/kernel/, $OUT/rootfs, $OUT/home
# (scripts/build-uboot.sh, build-kernel.sh, build-rootfs.sh).
#
# Layout (MBR, disk id $DISK_ID, so PARTUUIDs are fixed for fstab/extlinux):
#   sector 64      u-boot-rockchip.bin (idbloader + u-boot.itb)
#   16 MiB         p1 FAT32 "RGBBOOT" /boot: Image, DTB, extlinux.conf
#   then           p2 ext4  "root"    /: sized to the rootfs + $ROOT_FREE_MIB
#   then           p3 ext4  "home"    /home: $HOME_SIZE_MIB, grown to fill
#                                     the card on first boot
#
# The file systems are written straight into the image file (mkfs.vfat +
# mtools for p1, mke2fs -d at an offset for p2/p3), so no loop devices or
# mounts are needed; root is only needed to read the rootfs's root-owned
# files. Write the result with:
#   xz -dc rgb20sx-arch-*.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
# or balenaEtcher / Raspberry Pi Imager (they take the .img.xz directly).
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx-lfs.env
. "$KIT/config/rgb20sx-lfs.env"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

check=0
while [ $# -gt 0 ]; do
    case "$1" in
        --check) check=1; shift ;;
        -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
        *) die "unknown option $1" ;;
    esac
done
: "${NO_XZ:=0}"
: "${IMAGE_NAME:=rgb20sx-arch-$RGB_FLAVOUR-$(date -u +%Y%m%d)}"

R="$OUT/rootfs"; H="$OUT/home"; K="$OUT/kernel"
UBOOT_BIN=${UBOOT_BIN:-$OUT/u-boot-rockchip.bin}
img="$OUT/$IMAGE_NAME.img"

for t in sfdisk mkfs.vfat mcopy mmd mke2fs dd du; do
    command -v "$t" >/dev/null || die "$t not found (Debian/Ubuntu: fdisk dosfstools mtools e2fsprogs)"
done
[ -f "$UBOOT_BIN" ] || die "$UBOOT_BIN missing; run scripts/build-uboot.sh"
[ -f "$K/Image" ] && [ -f "$K/$DTB_NAME" ] || die "no kernel in $K; run scripts/build-kernel.sh"
[ -d "$R/usr" ] && [ -d "$H" ] || die "no rootfs in $R / $H; run scripts/build-rootfs.sh"
if [ "$(id -u)" -ne 0 ] && find "$R" -maxdepth 3 ! -readable -print -quit | grep -q .; then
    die "some rootfs files are root-only; run as root"
fi
krel=$(cat "$K/kernelrelease")

# ---- Sizes (MiB) -------------------------------------------------------------
mib() { du -sm --apparent-size "$1" | cut -f1; }
root_mib=$(( $(mib "$R") * 115 / 100 + ROOT_FREE_MIB ))
home_mib=$(( $(mib "$H") + 64 ))
[ "$home_mib" -ge "$HOME_SIZE_MIB" ] || home_mib=$HOME_SIZE_MIB
first=$FIRST_PART_MIB boot=$BOOT_SIZE_MIB
p1=$first; p2=$(( p1 + boot )); p3=$(( p2 + root_mib ))
total=$(( p3 + home_mib ))
ub_max=$(( first * 1024 * 1024 - 64 * 512 ))
[ "$(stat -c %s "$UBOOT_BIN")" -le "$ub_max" ] || die "U-Boot is larger than the gap before partition 1"

log "Image $img: ${total} MiB"
printf '  p1 boot %4d MiB at %4d MiB\n  p2 root %4d MiB at %4d MiB\n  p3 home %4d MiB at %4d MiB\n' \
    "$boot" "$p1" "$root_mib" "$p2" "$home_mib" "$p3"
rm -f "$img" "$img.xz"
truncate -s "${total}M" "$img"

s() { echo $(( $1 * 2048 )); }   # MiB -> 512-byte sectors
sfdisk --quiet --no-reread --no-tell-kernel "$img" <<EOF
label: dos
label-id: $(printf '0x%08x' "$DISK_ID")
unit: sectors

start=$(s "$p1"), size=$(s "$boot"), type=c, bootable
start=$(s "$p2"), size=$(s "$root_mib"), type=83
start=$(s "$p3"), size=$(s "$home_mib"), type=83
EOF

log "U-Boot at sector 64"
dd if="$UBOOT_BIN" of="$img" bs=512 seek=64 conv=notrunc status=none

# ---- p1: FAT boot partition -------------------------------------------------
log "Boot partition (kernel $krel)"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
id=$(printf '%08x' "$DISK_ID")
sed -e "s|@KREL@|$krel|g" -e "s|@DTB_NAME@|$DTB_NAME|g" \
    -e "s|@ROOT_PARTUUID@|${id}-02|g" -e "s|@SERIAL_CONSOLE@|$SERIAL_CONSOLE|g" \
    "$KIT/boot/extlinux.conf.in" > "$tmp/extlinux.conf"
grep -q '@[A-Z_]*@' "$tmp/extlinux.conf" && die "unfilled placeholder in extlinux.conf"
mkfs.vfat -F 32 -n RGBBOOT -C "$tmp/boot.img" $(( boot * 1024 )) >/dev/null
export MTOOLS_SKIP_CHECK=1
mmd -i "$tmp/boot.img" ::/extlinux
mcopy -i "$tmp/boot.img" "$tmp/extlinux.conf" ::/extlinux/extlinux.conf
mcopy -i "$tmp/boot.img" "$K/Image" ::/Image
mcopy -i "$tmp/boot.img" "$K/Image" ::/Image.prev          # the boot menu's fallback entry
mcopy -i "$tmp/boot.img" "$K/$DTB_NAME" "::/$DTB_NAME"
mcopy -i "$tmp/boot.img" "$K/$DTB_NAME" "::/$DTB_NAME.prev"
mcopy -i "$tmp/boot.img" "$K/config-$krel" "::/config-$krel"
dd if="$tmp/boot.img" of="$img" bs=1M seek="$p1" conv=notrunc status=none

# ---- p2, p3: ext4 written in place at their offsets ---------------------------
ext4() { # ext4 <label> <dir> <start MiB> <size MiB> <reserved %>
    # Reserved blocks: 1% on / (enough for root to log in on a full card),
    # none on /home; ext4's 5% default wastes hundreds of MB on a big card.
    mke2fs -q -F -t ext4 -m "$5" -L "$1" -d "$2" -E "offset=$(( $3 * 1024 * 1024 )),nodiscard" \
        "$img" "$4M" || die "mke2fs for $1 failed (too small? raise ROOT_FREE_MIB)"
}
log "Root partition"
ext4 root "$R" "$p2" "$root_mib" 1
log "Home partition"
ext4 home "$H" "$p3" "$home_mib" 0

# ---- Optional: check every partition through a loop device ------------------
if [ "$check" = 1 ]; then
    log "Checking partitions"
    [ "$(id -u)" -eq 0 ] || die "--check needs root (loop device)"
    loop=$(losetup --find --show --partscan --read-only "$img")
    trap 'losetup -d "$loop" 2>/dev/null || true; rm -rf "$tmp"' EXIT
    udevadm settle 2>/dev/null || sleep 1
    sfdisk -d "$img" | sed 's/^/  /'
    fsck.vfat -n "${loop}p1" | tail -n 1 | sed 's/^/  p1: /'
    e2fsck -fn "${loop}p2" | tail -n 1 | sed 's/^/  p2: /'
    e2fsck -fn "${loop}p3" | tail -n 1 | sed 's/^/  p3: /'
    for f in /extlinux/extlinux.conf /Image "/$DTB_NAME"; do
        mdir -i "${loop}p1" "::$f" >/dev/null || die "p1 lacks $f"
    done
    [ "$(blkid -s PARTUUID -o value "${loop}p2")" = "${id}-02" ] || die "p2 PARTUUID is not ${id}-02"
    [ "$(blkid -s LABEL -o value "${loop}p3")" = home ] || die "p3 is not labelled home"
    losetup -d "$loop"
    trap 'rm -rf "$tmp"' EXIT
    echo "  all partitions check clean"
fi

if [ "$NO_XZ" != 1 ]; then
    log "Compressing"
    xz -T0 -6 -k -f "$img"
    (cd "$OUT" && sha256sum "$IMAGE_NAME.img.xz" > "$IMAGE_NAME.img.xz.sha256")
fi

log "Done"
ls -lh "$img"* | sed 's/^/  /'
echo "  write: xz -dc $IMAGE_NAME.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress"
