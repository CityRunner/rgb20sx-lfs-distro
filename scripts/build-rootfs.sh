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

# Kept for good: never unpack documentation or translations (English stays),
# nor firmware other than the RTL8723DS WiFi's (Realtek's package has
# dozens of chips) and the WiFi channel rules; Bluetooth's is ours, below.
# The minimal flavour also leaves out man pages, introspection data (only
# for building programs), hardware ID lists other than the monitors' (the
# display code reads pnp.ids) and iconv's modules for encodings other than
# Unicode's and the common Western ones (Latin-1 and -9, Windows-1252, the
# DOS code pages zip uses for file names). The slimming step after the
# sweep adds what the builds below still need: static libraries, locale
# sources and binutils' files.
noextract='NoExtract = usr/share/doc/* usr/share/gtk-doc/* usr/share/help/* usr/share/info/*
NoExtract = usr/share/locale/* !usr/share/locale/locale.alias !usr/share/locale/en*
NoExtract = usr/lib/firmware/* !usr/lib/firmware/rtw88/ !usr/lib/firmware/rtw88/rtw8723d_fw.bin* !usr/lib/firmware/regulatory.db*'
[ "$RGB_FLAVOUR" = minimal ] && noextract="$noextract
NoExtract = usr/share/man/*
NoExtract = usr/share/gir-1.0/*
NoExtract = usr/share/hwdata/* !usr/share/hwdata/pnp.ids
NoExtract = usr/lib/gconv/* !usr/lib/gconv/gconv-modules !usr/lib/gconv/gconv-modules.d/ !usr/lib/gconv/gconv-modules.d/*
NoExtract = !usr/lib/gconv/UTF-7.so !usr/lib/gconv/UTF-16.so !usr/lib/gconv/UTF-32.so !usr/lib/gconv/UNICODE.so !usr/lib/gconv/ISO8859-1.so !usr/lib/gconv/ISO8859-15.so !usr/lib/gconv/CP1252.so !usr/lib/gconv/IBM437.so !usr/lib/gconv/IBM850.so"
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
# build_pkg NAME [MAKEDEPENDS...]: build pkg/NAME/PKGBUILD.in with makepkg
# as a throwaway user and install the package. @VAR@ in the PKGBUILD is
# the value of $VAR (pinned in config/rgb20sx.env).
build_pkg() {
    local name=$1; shift
    local B=/var/tmp/build-$name in=$KIT/pkg/$name/PKGBUILD.in v
    mkdir -p "$R$B"
    cp "$in" "$R$B/PKGBUILD"
    for v in $(grep -o '@[A-Z0-9_]*@' "$in" | sort -u | tr -d @); do
        [ -n "${!v:-}" ] || die "pkg/$name: $v is not set (config/rgb20sx.env)"
        sed -i "s|@$v@|${!v}|g" "$R$B/PKGBUILD"
    done
    in_root /bin/bash -euo pipefail -c "
        pacman -S --noconfirm --needed --asdeps git $*
        useradd -r -M -d $B pkgbuild
        chown -R pkgbuild $B
        cd $B
        runuser -u pkgbuild -- env HOME=$B makepkg --nodeps --noconfirm --clean
        pacman -U --noconfirm $name-*.pkg.tar.*
        cd /
        userdel pkgbuild
        rm -rf $B
    "
}

log "Terminal games: 2048, vitetris (Tetris), nudoku (Sudoku)"
build_pkg 2048-c
build_pkg vitetris
build_pkg nudoku autoconf automake gettext ncurses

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
    keep=\$(pacman -Qq base archlinuxarm-keyring archlinux-keyring linux-firmware-realtek linux-firmware mesa-panfrost chafa-slim nethack-curses 2048-c vitetris nudoku $pkgs 2>/dev/null || true)
    pacman -D --asexplicit \$keep >/dev/null
    # -tt: also packages that something lists only as an *optional*
    # dependency (compilers, Python, gdb are optdeps of half the system).
    while orphans=\$(pacman -Qdttq); [ -n \"\$orphans\" ]; do
        pacman -Rns --noconfirm \$orphans >/dev/null
    done
    # (pacman -Scc --noconfirm answers its own question with No)
    rm -rf /var/cache/pacman/pkg/*
"

# ---------------------------------------------------------------------------
# Programs and libraries that miss a shared library, as "file library".
lib_gaps() {
    in_root /bin/bash -c '
        find /usr/bin /usr/lib -path /usr/lib/modules -prune -o -path /usr/lib/firmware -prune -o \
            -type f \( -perm -u+x -o -name "*.so*" \) -print0 |
        xargs -0 -r -n 64 ldd /dev/null 2>/dev/null |
        awk "/^\// { f = \$1 } /not found/ { sub(/:\$/, \"\", f); print f, \$1 }" | sort -u'
}
gaps_before=$(lib_gaps)

log "Leaving out what the image doesn't use"
# NoExtract lines go into the build's pacman.conf and the image's, so
# updates on the device leave the same files out.
noextract_add() { # noextract_add LINE...
    local c
    for c in "$R/etc/pacman.conf" "$R/etc/pacman.conf.orig"; do
        awk -v add="$(printf '%s\n' "$@")" '{ print } /^\[options\]/ { printf "%s", add }' "$c" > "$c.new"
        mv "$c.new" "$c"
    done
}
mb() { du -sm "$@" 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'; }

# Firmware: what the tarball and the packages had already unpacked
before=$(mb "$R/usr/lib/firmware")
find "$R/usr/lib/firmware" ! -type d ! -path '*/rtw88/rtw8723d_fw.bin*' \
    ! -name 'regulatory.db*' ! -path '*/rtl_bt/rtl8723ds_*' -delete
find "$R/usr/lib/firmware" -mindepth 1 -type d -empty -delete
ls "$R"/usr/lib/firmware/rtw88/rtw8723d_fw.bin* >/dev/null 2>&1 || die "WiFi firmware rtw8723d_fw.bin missing"
ls "$R"/usr/lib/firmware/regulatory.db* >/dev/null 2>&1 || die "regulatory.db missing"
echo "  firmware: ${before} MB -> $(mb "$R/usr/lib/firmware") MB ($(cd "$R/usr/lib/firmware" && find . ! -type d | sed 's|^\./||' | tr '\n' ' '))"

if [ "$RGB_FLAVOUR" = minimal ]; then
    # What was unpacked before NoExtract (the tarball) or is left over
    before=$(mb "$R/usr/share/gir-1.0" "$R/usr/share/hwdata" "$R/usr/lib/gconv")
    rm -rf "$R"/usr/share/gir-1.0/*
    # Static libraries: only for linking programs (gcc needed them for the
    # builds above).
    noextract_add "# Static libraries: only for building programs." "NoExtract = usr/lib/*.a"
    find "$R/usr/lib" -name '*.a' ! -type d -delete
    find "$R/usr/share/hwdata" -mindepth 1 ! -name pnp.ids -delete
    find "$R/usr/lib/gconv" -mindepth 1 -maxdepth 1 ! -name 'gconv-modules*' \
        ! -name UTF-7.so ! -name UTF-16.so ! -name UTF-32.so ! -name UNICODE.so ! -name ISO8859-1.so ! -name ISO8859-15.so ! -name CP1252.so ! -name IBM437.so ! -name IBM850.so -exec rm -rf {} +
    for e in UTF-16LE UTF-32BE ISO-8859-1 ISO-8859-15 CP1252 CP437 CP850; do
        echo é | in_root iconv -f UTF-8 -t "$e" >/dev/null || die "iconv can't convert to $e"
    done
    echo "  introspection data, hardware IDs, iconv modules: ${before} MB -> $(mb "$R/usr/share/gir-1.0" "$R/usr/share/hwdata" "$R/usr/lib/gconv") MB; static libraries removed"

    # Locale sources: only what locale-gen needs for the locales in
    # /etc/locale.gen (each locale's "copy" and "include" files, and its
    # charmap), so it still works when a glibc update runs it.
    i18n=$R/usr/share/i18n
    before=$(mb "$i18n")
    declare -A need=()
    todo=() charmaps=()
    while read -r loc cm; do
        todo+=("${loc%%[.@]*}"); charmaps+=("$cm")
    done < <(grep -E '^[^#[:space:]]' "$R/etc/locale.gen")
    [ ${#todo[@]} -gt 0 ] || die "no locale enabled in /etc/locale.gen"
    while [ ${#todo[@]} -gt 0 ]; do
        n=${todo[-1]}; unset 'todo[-1]'
        [ -n "${need[$n]:-}" ] && continue
        [ -f "$i18n/locales/$n" ] || die "locale source $n missing"
        need[$n]=1
        while read -r dep; do todo+=("$dep"); done < <(
            sed -n 's/^[[:space:]]*\(copy\|include\)[[:space:]]*"\([^";]*\).*/\2/p' "$i18n/locales/$n" |
            while read -r d; do [ -f "$i18n/locales/$d" ] && echo "$d"; done)
    done
    keep="!usr/share/i18n/SUPPORTED !usr/share/i18n/charmaps/ !usr/share/i18n/locales/"
    for cm in "${charmaps[@]}"; do keep="$keep !usr/share/i18n/charmaps/$cm.gz"; done
    for n in "${!need[@]}"; do keep="$keep !usr/share/i18n/locales/$n"; done
    noextract_add "# Locale sources: only those of the locales in /etc/locale.gen. For another" \
        "# locale, delete the line below, then: pacman -S glibc, edit locale.gen, locale-gen." \
        "NoExtract = usr/share/i18n/* $keep"
    find "$i18n/locales" -type f | while read -r f; do
        [ -n "${need[${f##*/}]:-}" ] || rm -f "$f"
    done
    find "$i18n/charmaps" -type f | while read -r f; do
        case " ${charmaps[*]} " in *" $(basename "$f" .gz) "*) ;; *) rm -f "$f" ;; esac
    done
    in_root locale-gen >/dev/null || die "locale-gen fails with the slimmed locale sources"
    echo "  locale sources: ${before} MB -> $(mb "$i18n") MB (${!need[*]}; ${charmaps[*]})"

    # binutils: pacman requires it (through libmakepkg-dropins, makepkg's
    # extras), but nothing in minimal links or runs it. It stays installed
    # for pacman; its files are never unpacked.
    if in_root pacman -Q binutils >/dev/null 2>&1; then
        before=$(in_root pacman -Qi binutils | sed -n 's/^Installed Size *: //p')
        files=$(in_root pacman -Qlq binutils | grep -v '/$' | sed 's|^/||')
        lines=("# binutils (pacman needs it installed through libmakepkg-dropins): no files.")
        while read -r chunk; do lines+=("NoExtract = $chunk"); done < <(printf '%s\n' $files | xargs -n 12)
        noextract_add "${lines[@]}"
        printf '%s\n' $files | while read -r f; do rm -f "$R/$f"; done
        echo "  binutils: $before of files left out, the package stays for pacman"
    fi
fi

# The font cache, so the first program after boot doesn't scan the fonts
# (IBM Plex Mono is copied in by build-desktop.sh, not by pacman, whose
# fontconfig hook would have done this).
in_root fc-cache -s -f >/dev/null || die "fc-cache failed"
echo "  font cache built"

# Shared libraries (ldd /dev/null: ldd names each file only when given two
# or more):
# - leaving files out must not make anything miss a library;
# - our own packages and programs must find all of theirs;
# - the rest that miss one are extras for optional features whose libraries
#   Arch lists as optional dependencies (FIDO keys for ssh, HEIF pictures,
#   GTK and Qt pinentry, JACK and SDL output ...): listed, not fatal.
gaps=$(lib_gaps)
new=$(comm -13 <(printf '%s\n' "$gaps_before") <(printf '%s\n' "$gaps") | grep . || true)
[ -z "$new" ] || { printf '%s\n' "$new" | sed 's/^/    /'; die "leaving files out broke these (above)"; }
ours=$( { in_root pacman -Qlq mesa-panfrost chafa-slim nethack-curses 2>/dev/null
          echo /usr/bin/wvkbd-rgb20sx; echo /usr/bin/padd; } | grep -v '/$' |
        while read -r f; do printf '%s\n' "$gaps" | grep "^$f " || true; done)
[ -z "$ours" ] || { printf '%s\n' "$ours" | sed 's/^/    /'; die "our packages miss shared libraries (above)"; }
echo "  shared libraries: nothing new missing; our packages complete"
[ -z "$gaps" ] || { echo "  optional extras without their libraries (not used here):"
                    printf '%s\n' "$gaps" | sed 's/^/    /'; }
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
