#!/usr/bin/env bash
# build-rootfs.sh -- turn the official Arch Linux ARM rootfs into the RGB20SX
# system: our kernel's modules, the desktop, a user who is logged in on tty1
# and dropped into sway.
#
# Usage (as root; it unpacks a root file system and chroots into it):
#   sudo scripts/build-rootfs.sh
#
# Needs first: scripts/build-kernel.sh ($OUT/kernel) and
# scripts/build-desktop.sh ($OUT/desktop/root and the patched wvkbd sources).
# scripts/build-image.sh runs all of them in order.
#
# Runs natively on an arm64 host. On x86 it needs qemu-user-static with
# binfmt_misc registered for aarch64 (Debian/Ubuntu: qemu-user-static
# binfmt-support), which is several times slower.
#
# Steps:
#   1. download ArchLinuxARM-aarch64-latest.tar.gz and its .sig into
#      $WORK/sources (kept between runs; REFRESH=1 downloads again) and check
#      that the signature is by $ALARM_KEY, the Arch Linux ARM Build System key
#   2. unpack into $OUT/rootfs, chroot in, init the pacman keyring, drop the
#      generic linux-aarch64 kernel (ours replaces it), update everything and
#      install config/packages.txt (+ packages-dev.txt for RGB_FLAVOUR=dev)
#      plus the Realtek firmware; pacman is set never to unpack docs,
#      translations or (minimal) man pages
#   2b. RGB_MESA=panfrost: build pkg/mesa-panfrost in the image and swap it
#      in for Arch's mesa (the sweep below then removes llvm-libs)
#   2c. build pkg/chafa-slim (images: PNG, JPEG, GIF, WebP only) and
#      pkg/nethack-curses (NetHack with its curses interface)
#   3. copy system/ (fstab, autologin, first-boot /home resize, iwd, zram),
#      the desktop staging tree and our kernel modules; build the patched
#      wvkbd inside; create $RGB_USER (groups wheel, input, video, audio)
#   4. host name, time zone, locale; enable iwd, bluetooth, resolved,
#      timesyncd; reset machine-id and SSH host keys so each card gets its own
#   5. remove the build tools and every orphaned package, write
#      $OUT/size-report.txt (largest packages and folders)
#   6. move /home out to $OUT/home (it becomes partition 3) and leave /boot
#      empty (the FAT partition is filled by make-image.sh)
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx.env
. "$KIT/config/rgb20sx.env"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

: "${REFRESH:=0}"
R="$OUT/rootfs"
HOME_OUT="$OUT/home"
K="$OUT/kernel"
STAGE="$OUT/desktop/root"
WVKBD_SRC="$OUT/desktop/src/wvkbd-rgb20sx"

[ "$(id -u)" -eq 0 ] || die "run as root (unpacking a root file system and chroot need it)"
case $RGB_FLAVOUR in minimal|dev) ;; *) die "RGB_FLAVOUR must be minimal or dev (got '$RGB_FLAVOUR')" ;; esac
case $RGB_MESA in panfrost|arch) ;; *) die "RGB_MESA must be panfrost or arch (got '$RGB_MESA')" ;; esac
for t in curl gpg bsdtar chroot mount; do
    command -v "$t" >/dev/null || die "$t not found (Debian/Ubuntu: curl gnupg libarchive-tools)"
done
[ -f "$K/Image" ] && [ -f "$K/kernelrelease" ] || die "no kernel in $K; run scripts/build-kernel.sh"
[ -x "$STAGE/usr/bin/padd" ] || die "no desktop staging tree; run scripts/build-desktop.sh"
[ -f "$WVKBD_SRC/layout.rgb20sx.h" ] || die "no patched wvkbd in $WVKBD_SRC; run scripts/build-desktop.sh"
krel=$(cat "$K/kernelrelease")

if [ "$(uname -m)" != aarch64 ]; then
    [ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] \
        || die "not an arm64 host and no qemu-aarch64 binfmt handler (install qemu-user-static binfmt-support)"
fi

# ---------------------------------------------------------------------------
log "Arch Linux ARM rootfs"
src="$WORK/sources"; mkdir -p "$src"
tarball="$src/$(basename "$ALARM_URL")"
if [ "$REFRESH" = 1 ] || [ ! -f "$tarball" ] || [ ! -f "$tarball.sig" ]; then
    curl -fL --retry 3 -o "$tarball.part" "$ALARM_URL"
    curl -fL --retry 3 -o "$tarball.sig" "$ALARM_URL.sig"
    mv "$tarball.part" "$tarball"
fi

gnupg=$(mktemp -d)
mnts=()
cleanup() {
    local i
    for (( i=${#mnts[@]}-1; i>=0; i-- )); do umount -l "${mnts[i]}" 2>/dev/null || true; done
    rm -rf "$gnupg"
}
trap cleanup EXIT

export GNUPGHOME="$gnupg"
if ! gpg --batch --quiet --keyserver "$ALARM_KEYSERVER" --recv-keys "$ALARM_KEY" 2>/dev/null; then
    # Same key from the archlinuxarm-keyring repository; the fingerprint check
    # below is what makes it trusted, not where it came from.
    curl -fsSL https://raw.githubusercontent.com/archlinuxarm/archlinuxarm-keyring/master/archlinuxarm.gpg \
        | gpg --batch --quiet --import || die "could not get signing key $ALARM_KEY"
fi
gpg --batch --status-fd 1 --verify "$tarball.sig" "$tarball" 2>/dev/null \
    | awk -v k="$ALARM_KEY" '$2 == "VALIDSIG" && ($3 == k || $NF == k) { ok = 1 } END { exit !ok }' \
    || die "$(basename "$tarball") is not signed by $ALARM_KEY (delete it to download again)"
echo "  signature by $ALARM_KEY: good"
unset GNUPGHOME

rm -rf "$R" "$HOME_OUT"
mkdir -p "$R"
bsdtar -xpf "$tarball" -C "$R"
echo "  unpacked $(du -sh "$R" | cut -f1)"

# ---------------------------------------------------------------------------
bind() { mount "$@"; mnts+=("${!#}"); }
bind --bind "$R" "$R"                       # so pacman sees a mount point
bind -t proc proc "$R/proc"
bind -t sysfs sys "$R/sys"
bind --bind /dev "$R/dev"
bind -t devpts -o gid=5,mode=620 devpts "$R/dev/pts"
bind -t tmpfs -o mode=1777 tmpfs "$R/dev/shm"     # shm buffers for the smoke test
bind -t tmpfs tmpfs "$R/run"
bind -t tmpfs tmpfs "$R/tmp"
rm -f "$R/etc/resolv.conf"
cp -L /etc/resolv.conf "$R/etc/resolv.conf"

in_root() {
    chroot "$R" /usr/bin/env -i HOME=/root TERM="${TERM:-xterm}" LANG=C.UTF-8 \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/bin "$@"
}

# Kept for good: never unpack documentation or translations (English stays);
# the minimal flavour also leaves out man pages.
noextract='NoExtract = usr/share/doc/* usr/share/gtk-doc/* usr/share/help/* usr/share/info/*
NoExtract = usr/share/locale/* !usr/share/locale/locale.alias !usr/share/locale/en*'
[ "$RGB_FLAVOUR" = minimal ] && noextract="$noextract
NoExtract = usr/share/man/*"
awk -v add="$noextract" '{ print } /^\[options\]/ { print add }' "$R/etc/pacman.conf" > "$R/etc/pacman.conf.new"
mv "$R/etc/pacman.conf.new" "$R/etc/pacman.conf"
# Only for the build: pacman's free-space check can't see the chroot's
# mounts, and its download sandbox doesn't work everywhere under emulation.
cp "$R/etc/pacman.conf" "$R/etc/pacman.conf.orig"
sed -i -e 's/^CheckSpace/#CheckSpace/' -e '/^\[options\]/a DisableSandbox' "$R/etc/pacman.conf"

list() { sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$KIT/config/$1" | tr -s ' \n' ' '; }
pkgs=$(list packages.txt)
[ "$RGB_FLAVOUR" = dev ] && pkgs="$pkgs $(list packages-dev.txt)"
build_pkgs=$(list packages-build.txt)

log "Packages"
in_root /bin/bash -euo pipefail -c "
    pacman-key --init
    pacman-key --populate archlinuxarm
    # Our kernel replaces the generic one; nothing else depends on it.
    if pacman -Q linux-aarch64 >/dev/null 2>&1; then pacman -Rdd --noconfirm linux-aarch64; fi
    pacman -Syu --noconfirm
    pacman -S --noconfirm --needed $pkgs
    # Build tools as dependencies: nothing needs them afterwards, so the
    # orphan sweep removes them (unless the dev flavour installed them).
    pacman -S --noconfirm --needed --asdeps $build_pkgs
    if pacman -Si linux-firmware-realtek >/dev/null 2>&1; then
        pacman -S --noconfirm --needed linux-firmware-realtek
        # The tarball ships every vendor's firmware (over 1 GB); the RGB20SX
        # needs only Realtek's (WiFi and Bluetooth).
        extra=\$(pacman -Qq | grep -E '^linux-firmware(-|\$)' | grep -vxE 'linux-firmware-(realtek|whence)' || true)
        [ -z \"\$extra\" ] || pacman -Rdd --noconfirm \$extra
    else
        pacman -S --noconfirm --needed linux-firmware
    fi
"
rm -rf "${R:?}"/boot/*

# ---------------------------------------------------------------------------
if [ "$RGB_MESA" = panfrost ]; then
    log "Mesa $MESA_VERSION with only the Panfrost driver"
    B=/var/tmp/mesa-build
    mkdir -p "$R$B"
    sed -e "s|@MESA_VERSION@|$MESA_VERSION|g" -e "s|@MESA_SHA256@|${MESA_SHA256:-SKIP}|g" \
        "$KIT/pkg/mesa-panfrost/PKGBUILD.in" > "$R$B/PKGBUILD"
    [ -n "$MESA_SHA256" ] || echo "  note: MESA_SHA256 is empty; the tarball is not checked (its hash is printed below)"
    mesa_build=$(list packages-mesa-build.txt)
    in_root /bin/bash -euo pipefail -c "
        pacman -S --noconfirm --needed --asdeps $mesa_build
        # Should Arch ever split libgbm out of mesa, keep theirs.
        if pacman -Q libgbm >/dev/null 2>&1; then ext=true; else ext=false; fi
        sed -i \"s|@LIBGBM_EXTERNAL@|\$ext|\" $B/PKGBUILD
        # makepkg refuses to run as root.
        useradd -r -M -d $B mesabuild
        chown -R mesabuild $B
        cd $B
        runuser -u mesabuild -- env HOME=$B makepkg --nodeps --noconfirm --clean
        sha256sum mesa-$MESA_VERSION.tar.xz | sed 's/^/  source /'
        pacman -Rdd --noconfirm mesa
        # PKGEXT differs: .pkg.tar.xz on Arch Linux ARM, .zst on Arch
        pacman -U --noconfirm mesa-panfrost-*.pkg.tar.*
        cd /
        userdel mesabuild
        rm -rf $B
    "
fi
# ---------------------------------------------------------------------------
log "chafa $CHAFA_VERSION with PNG, JPEG, GIF and WebP only"
B=/var/tmp/chafa-build
mkdir -p "$R$B"
sed -e "s|@CHAFA_VERSION@|$CHAFA_VERSION|g" -e "s|@CHAFA_COMMIT@|$CHAFA_COMMIT|g" \
    "$KIT/pkg/chafa-slim/PKGBUILD.in" > "$R$B/PKGBUILD"
in_root /bin/bash -euo pipefail -c "
    pacman -S --noconfirm --needed --asdeps git glib2 freetype2 libjpeg-turbo libwebp
    useradd -r -M -d $B chafabuild
    chown -R chafabuild $B
    cd $B
    runuser -u chafabuild -- env HOME=$B makepkg --nodeps --noconfirm --clean
    pacman -U --noconfirm chafa-slim-*.pkg.tar.*
    chafa --version | head -n 3 | sed 's/^/  /'
    cd /
    userdel chafabuild
    rm -rf $B
"

# ---------------------------------------------------------------------------
log "NetHack $NETHACK_VERSION with the curses interface"
B=/var/tmp/nethack-build
mkdir -p "$R$B"
cp "$KIT/pkg/nethack-curses/keep-palette.patch" "$R$B/"
sed -e "s|@NETHACK_VERSION@|$NETHACK_VERSION|g" -e "s|@NETHACK_COMMIT@|$NETHACK_COMMIT|g" \
    -e "s|@PATCH_SHA256@|$(sha256sum "$KIT/pkg/nethack-curses/keep-palette.patch" | cut -d' ' -f1)|g" \
    "$KIT/pkg/nethack-curses/PKGBUILD.in" > "$R$B/PKGBUILD"
in_root /bin/bash -euo pipefail -c "
    pacman -S --noconfirm --needed --asdeps git ncurses
    useradd -r -M -d $B nethackbuild
    chown -R nethackbuild $B
    cd $B
    runuser -u nethackbuild -- env HOME=$B makepkg --nodeps --noconfirm --clean
    pacman -U --noconfirm nethack-curses-*.pkg.tar.*
    stat -c '  %A %G %n' /usr/lib/nethack/nethack /var/games/nethack
    cd /
    userdel nethackbuild
    rm -rf $B
"

# What the tarball had unpacked before NoExtract was set
rm -rf "$R"/usr/share/doc/* "$R"/usr/share/gtk-doc "$R"/usr/share/help/* "$R"/usr/share/info/*
find "$R/usr/share/locale" -mindepth 1 -maxdepth 1 ! -name 'en*' ! -name locale.alias -exec rm -rf {} +
[ "$RGB_FLAVOUR" = minimal ] && rm -rf "$R"/usr/share/man/*

# ---------------------------------------------------------------------------
log "RGB20SX files"
disk_hex=$(printf '%08x' "$DISK_ID")
( cd "$KIT/system" && find . -type f ! -name README.md ) | while read -r f; do
    dest="$R/${f#./}"
    mode=$(stat -c %a "$KIT/system/$f")
    case $f in ./etc/sudoers.d/*) mode=440 ;; esac   # git keeps only 644/755
    case $f in
        *.in)
            dest=${dest%.in}
            mkdir -p "$(dirname "$dest")"
            sed -e "s|@USER@|$RGB_USER|g" -e "s|@DISK_ID@|$DISK_ID|g" \
                -e "s|@DISK_ID_HEX@|$disk_hex|g" "$KIT/system/$f" > "$dest"
            chmod "$mode" "$dest"
            grep -q '@[A-Z_]*@' "$dest" && die "unfilled placeholder in ${dest#$R}"
            ;;
        *) install -D -m "$mode" "$KIT/system/$f" "$dest" ;;
    esac
    echo "  ${dest#$R}"
done

# RTL8723DS Bluetooth firmware: not in linux-firmware, pinned by hash.
for f in rtl8723ds_fw.bin:BTFW_FW_SHA256 rtl8723ds_config.bin:BTFW_CONFIG_SHA256; do
    name=${f%%:*} var=${f##*:} sum=${!var}
    if [ ! -f "$src/$name" ] || ! echo "$sum  $src/$name" | sha256sum -c --status; then
        curl -fsSL --retry 3 -o "$src/$name" "$BTFW_URL/$name" || die "could not download $name"
    fi
    echo "$sum  $src/$name" | sha256sum -c --status \
        || die "$name does not match ${f##*:} in config/rgb20sx.env"
    install -D -m 644 "$src/$name" "$R/usr/lib/firmware/rtl_bt/$name"
    echo "  /usr/lib/firmware/rtl_bt/$name"
done

# Desktop staging tree (padd, configs, IBM Plex Mono) and the patched wvkbd
# sources, compiled below.
"$KIT/scripts/build-desktop.sh" --install "$R"

# mc reads one extension file: the user's replaces the system's. Make the
# user's from ours (media to rgb-media) in front of mc's own rules, before
# useradd copies /etc/skel.
if [ -f "$R/etc/mc/mc.ext.ini" ]; then
    ext="$R/etc/skel/.config/mc/mc.ext.ini"
    mkdir -p "${ext%/*}"
    { sed -n '1,/^Version=/p' "$R/etc/mc/mc.ext.ini"
      grep -v '^#' "$R/usr/share/rgb20sx/mc-media.ext.ini"
      echo
      sed '1,/^Version=/d' "$R/etc/mc/mc.ext.ini"
    } > "$ext"
    grep -q '^\[rgb20sx-audio\]' "$ext" || die "mc.ext.ini: media rules missing"
else
    die "mc's /etc/mc/mc.ext.ini not found (mc too old for mc.ext.ini?)"
fi

log "Kernel modules $krel"
mkdir -p "$R/usr/lib/modules"
rm -rf "$R/usr/lib/modules/$krel"
cp -a "$K/modules/lib/modules/$krel" "$R/usr/lib/modules/"
rm -f "$R/usr/lib/modules/$krel/build" "$R/usr/lib/modules/$krel/source"

log "System setup"
in_root /bin/bash -euo pipefail -c "
    depmod '$krel'

    cd /sources/wvkbd-rgb20sx
    make -s LAYOUT=rgb20sx PREFIX=/usr
    make -s LAYOUT=rgb20sx PREFIX=/usr install
    cd / && rm -rf /sources

    fc-cache -f

    echo '$RGB_HOSTNAME' > /etc/hostname
    ln -sf '/usr/share/zoneinfo/$RGB_TIMEZONE' /etc/localtime
    sed -i 's/^#\\('$RGB_LOCALE' \\)/\\1/' /etc/locale.gen
    locale-gen >/dev/null
    echo 'LANG=$RGB_LOCALE' > /etc/locale.conf

    # The tarball's default accounts (alarm/alarm, root/root) go.
    if id alarm >/dev/null 2>&1; then userdel -r alarm 2>/dev/null || userdel alarm; fi
    passwd -l root >/dev/null
    useradd -m -G wheel,input,video,audio -s /bin/bash '$RGB_USER'
    echo '$RGB_USER:$RGB_PASSWORD' | chpasswd

    systemctl enable iwd bluetooth systemd-resolved systemd-timesyncd rgb20sx-grow-home.service
    systemctl disable systemd-networkd sshd 2>/dev/null || true

    # Keep exactly: base, the keyrings, the Realtek firmware and our lists.
    # The tarball installs base-devel, gdb, vim and more as top-level
    # packages; marking everything else as a dependency lets the sweep
    # below remove them along with the build tools and what came with the
    # generic kernel (mkinitcpio and friends).
    pacman -D --asdeps \$(pacman -Qqe) >/dev/null
    keep=\$(pacman -Qq base archlinuxarm-keyring archlinux-keyring linux-firmware-realtek linux-firmware mesa-panfrost chafa-slim nethack-curses $pkgs 2>/dev/null || true)
    pacman -D --asexplicit \$keep >/dev/null
    # -tt: also packages that something lists only as an *optional*
    # dependency (compilers, Python, gdb are optdeps of half the system).
    while orphans=\$(pacman -Qdttq); [ -n \"\$orphans\" ]; do
        pacman -Rns --noconfirm \$orphans >/dev/null
    done
    # (pacman -Scc --noconfirm answers its own question with No)
    rm -rf /var/cache/pacman/pkg/*
"
[ -x "$R/usr/bin/wvkbd-rgb20sx" ] || die "wvkbd-rgb20sx was not installed"

# Headless run of the real desktop session as the desktop user (sway config,
# bar, on-screen keyboard). SMOKE=0 skips it.
if [ "${SMOKE:-1}" = 1 ]; then
    log "Desktop smoke test"
    install -m 755 "$KIT/scripts/smoke-desktop.sh" "$R/tmp/smoke-desktop.sh"
    in_root runuser -u "$RGB_USER" -- env HOME="/home/$RGB_USER" LANG=C.UTF-8 \
        /tmp/smoke-desktop.sh || die "desktop smoke test failed"
    rm -f "$R/tmp/smoke-desktop.sh"
fi

log "Size report ($RGB_FLAVOUR)"
{
    echo "RGB20SX $RGB_FLAVOUR rootfs: $(du -sh "$R" | cut -f1), $(in_root pacman -Qq | wc -l) packages"
    echo
    echo "Largest packages (installed size):"
    in_root /bin/bash -c "LC_ALL=C pacman -Qi" | awk -F': ' '
        /^Name/ { n = $2 }
        /^Installed Size/ { split($2, a, " "); m = a[1]
            if (a[2] == "KiB") m /= 1024; else if (a[2] == "GiB") m *= 1024; else if (a[2] == "B") m /= 1048576
            printf "%8.1f MiB  %s\n", m, n }' | sort -rn | awk 'NR <= 25'
    echo
    echo "Why the 15 largest are installed (what requires them):"
    for n in $(in_root /bin/bash -c "LC_ALL=C pacman -Qi" | awk -F': ' '
            /^Name/ { n = $2 }
            /^Installed Size/ { split($2, a, " "); m = a[1]
                if (a[2] == "KiB") m /= 1024; else if (a[2] == "GiB") m *= 1024; else if (a[2] == "B") m /= 1048576
                printf "%f %s\n", m, n }' | sort -rn | awk 'NR <= 15 { print $2 }'); do
        printf '  %-24s %s\n' "$n" "$(in_root /bin/bash -c "LC_ALL=C pacman -Qi $n" | awk -F': ' '
            /^Install Reason/ { r = ($2 ~ /Explicitly/) ? "(explicit)" : "" }
            /^Required By/ { q = $2 } END { print r, "required by:", q }')"
    done
    echo
    echo "Largest folders:"
    du -xsm "$R"/usr/lib/* "$R"/usr/share/* "$R"/usr/bin "$R"/var 2>/dev/null \
        | sort -rn | awk 'NR <= 20' | sed "s|$R||; s/^/  /"
} | tee "$OUT/size-report-$RGB_FLAVOUR.txt"

# Each card makes its own identity on first boot.
: > "$R/etc/machine-id"
rm -rf "$R"/var/log/journal/*
rm -f "$R"/etc/ssh/ssh_host_*
rm -f "$R/root/.bash_history"
ln -sf ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"
mv -f "$R/etc/pacman.conf.orig" "$R/etc/pacman.conf"

log "Splitting /home off"
for (( i=${#mnts[@]}-1; i>=0; i-- )); do umount -l "${mnts[i]}"; done
mnts=()
mkdir -p "$HOME_OUT"
shopt -s dotglob nullglob
mv "$R"/home/* "$HOME_OUT"/
shopt -u dotglob nullglob

log "Done"
echo "  rootfs: $R ($(du -sh "$R" | cut -f1))"
echo "  home:   $HOME_OUT ($(du -sh "$HOME_OUT" | cut -f1)), user $RGB_USER"
echo "  next:   scripts/make-image.sh"
