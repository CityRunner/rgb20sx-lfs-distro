#!/usr/bin/env bash
# build-desktop.sh -- cross-build padd, prepare patched wvkbd sources and
# stage the sway desktop files, then (optionally) put them into a root tree:
# the Arch image (scripts/build-rootfs.sh does this) or an LFS system.
#
# Usage:
#   scripts/build-desktop.sh                        # test + build + stage
#   sudo scripts/build-desktop.sh --install $LFS    # copy the staged files in
#   sudo scripts/build-desktop.sh --install $LFS --user alex   # + alex's home
#
# Build (no root needed):
#   1. padd's unit tests with the build PC's compiler (skip: NO_TEST=1)
#   2. padd for the device:
#        - with the LFS cross toolchain ($LFS/tools/bin/$LFS_TGT-gcc, after
#          LFS chapter 5), linked against the LFS glibc;
#        - otherwise with ${CROSS_COMPILE}gcc, linked statically so it does
#          not depend on which glibc the LFS system ends up with.
#      Override with PADD_CC=..., PADD_LINK=static|dynamic, PADD_CFLAGS=...
#   3. wvkbd at $WVKBD_REF with patches/wvkbd applied and tested, ready to be
#      built inside the LFS chroot once BLFS has Wayland, Pango and cairo:
#        cd /sources/wvkbd-rgb20sx && make LAYOUT=rgb20sx && make LAYOUT=rgb20sx install
#   4. IBM Plex Mono, the system font: the release zip at $PLEX_MONO_URL,
#      checked against $PLEX_MONO_SHA256 (downloaded once into $WORK).
#   5. staging tree $OUT/desktop/root:
#        /usr/bin/padd, /etc/padd.conf, /etc/padd/games,
#        /etc/udev/rules.d/70-rgb20sx-padd.rules,
#        /usr/share/fonts/ibm-plex-mono/*.ttf + LICENSE.txt,
#        /etc/fonts/local.conf (Plex Mono as monospace, sans-serif, serif),
#        /etc/skel/.config/{sway,kanshi}/config, /etc/skel/.config/foot/foot.ini,
#        /etc/skel/.local/bin/rgb*
#
# Install (root, because the LFS tree is root-owned after chapter 7):
#   copies the staging tree over DIR, leaving an existing /etc/padd.conf and
#   /etc/padd/games alone; puts the wvkbd sources in DIR/sources/; with
#   --user, also fills DIR/home/USER from /etc/skel and checks the user is
#   in groups input and video.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx-lfs.env
. "$KIT/config/rgb20sx-lfs.env"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

: "${NO_TEST:=0}"
: "${PADD_CC:=}"
: "${PADD_LINK:=}"
: "${PADD_CFLAGS:=$RGB_CFLAGS}"
D="$OUT/desktop"
STAGE="$D/root"
WVKBD_SRC="$D/src/wvkbd-rgb20sx"

install_dir=""; user=""
while [ $# -gt 0 ]; do
    case "$1" in
        --install) install_dir=${2:?--install needs a directory}; shift 2 ;;
        --user) user=${2:?--user needs a name}; shift 2 ;;
        -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
        *) die "unknown option $1 (see --help)" ;;
    esac
done
[ -z "$user" ] || [ -n "$install_dir" ] || die "--user only makes sense with --install"

# ---------------------------------------------------------------------------
build() {
    local P="$KIT/desktop/padd" B="$D/build/padd"

    if [ "$NO_TEST" != 1 ]; then
        log "padd unit tests (build PC compiler)"
        rm -rf "$D/build/padd-test"; mkdir -p "$D/build/padd-test"
        cp -a "$P/." "$D/build/padd-test/"
        make -s -C "$D/build/padd-test" clean test_map CC="${HOSTCC:-cc}"
        "$D/build/padd-test/test_map" | tail -n 1
    fi

    local cc link
    if [ -n "$PADD_CC" ]; then
        cc=$PADD_CC; link=${PADD_LINK:-dynamic}
    elif [ -x "$LFS/tools/bin/$LFS_TGT-gcc" ]; then
        cc="$LFS/tools/bin/$LFS_TGT-gcc"; link=${PADD_LINK:-dynamic}
    else
        cc="${CROSS_COMPILE}gcc"; link=${PADD_LINK:-static}
    fi
    command -v "$cc" >/dev/null || die "$cc not found (set PADD_CC or CROSS_COMPILE, or finish LFS chapter 5)"
    case $link in static) ldflags=-static ;; dynamic) ldflags= ;; *) die "PADD_LINK must be static or dynamic" ;; esac

    log "padd for the device: $cc ($link)"
    rm -rf "$B"; mkdir -p "$B"
    cp -a "$P/." "$B/"
    make -s -C "$B" clean padd CC="$cc" CFLAGS="$PADD_CFLAGS" LDFLAGS="$ldflags"
    local machine
    machine=$(LC_ALL=C readelf -h "$B/padd" | awk -F: '/Machine:/ { gsub(/^ +/, "", $2); print $2 }')
    [ "$machine" = AArch64 ] || die "padd was built for '$machine', not AArch64 (is $cc a cross compiler?)"
    "${CROSS_COMPILE}strip" "$B/padd" 2>/dev/null || strip "$B/padd" 2>/dev/null || true
    printf '  %s, %s bytes\n' "$machine" "$(wc -c < "$B/padd")"

    log "wvkbd $WVKBD_REF + patches/wvkbd"
    command -v git >/dev/null || die "git not found"
    if [ ! -d "$WVKBD_SRC/.git" ]; then
        mkdir -p "$(dirname "$WVKBD_SRC")"
        git clone -q "$WVKBD_GIT" "$WVKBD_SRC"
    fi
    git -C "$WVKBD_SRC" -c advice.detachedHead=false checkout -q -f "$WVKBD_REF"
    git -C "$WVKBD_SRC" clean -qfdx
    for p in "$KIT"/patches/wvkbd/*.patch; do
        git -C "$WVKBD_SRC" apply "$p" || die "$(basename "$p") does not apply to wvkbd $WVKBD_REF"
    done
    if [ "$NO_TEST" != 1 ]; then
        "$KIT/patches/wvkbd/run-nav-test.sh" "$WVKBD_SRC" | tail -n 1
        "$KIT/patches/wvkbd/run-layout-test.sh" "$WVKBD_SRC" | tail -n 1
    fi

    log "IBM Plex Mono"
    local zip="$WORK/sources/$(basename "${PLEX_MONO_URL%%\?*}")"
    if [ ! -f "$zip" ] || ! echo "$PLEX_MONO_SHA256  $zip" | sha256sum -c --status; then
        mkdir -p "$(dirname "$zip")"
        command -v curl >/dev/null || die "curl not found (or put the zip at $zip yourself)"
        curl -fsSL -o "$zip.part" "$PLEX_MONO_URL" || die "could not download $PLEX_MONO_URL"
        mv "$zip.part" "$zip"
    fi
    echo "$PLEX_MONO_SHA256  $zip" | sha256sum -c --status \
        || die "$zip does not match PLEX_MONO_SHA256 (new release? update both in config/rgb20sx-lfs.env)"
    command -v unzip >/dev/null || die "unzip not found"
    rm -rf "$D/build/plex"; mkdir -p "$D/build/plex"
    unzip -q "$zip" 'ibm-plex-mono/fonts/complete/ttf/*.ttf' 'ibm-plex-mono/LICENSE.txt' -d "$D/build/plex"
    echo "  $(basename "$zip"): checksum ok"

    log "Staging $STAGE"
    rm -rf "$STAGE"
    make -s -C "$B" install DESTDIR="$STAGE" PREFIX=/usr
    # Upright and italic in the weights the desktop uses.
    local fdir="$STAGE/usr/share/fonts/ibm-plex-mono" w
    for w in Regular Italic Medium MediumItalic SemiBold SemiBoldItalic Bold BoldItalic; do
        install -Dm644 "$D/build/plex/ibm-plex-mono/fonts/complete/ttf/IBMPlexMono-$w.ttf" "$fdir/IBMPlexMono-$w.ttf"
    done
    install -m644 "$D/build/plex/ibm-plex-mono/LICENSE.txt" "$fdir/LICENSE.txt"
    install -Dm644 "$KIT/desktop/fontconfig/local.conf" "$STAGE/etc/fonts/local.conf"
    install -Dm644 "$KIT/rootfs/etc/udev/rules.d/70-rgb20sx-padd.rules" \
        "$STAGE/etc/udev/rules.d/70-rgb20sx-padd.rules"
    local skel="$STAGE/etc/skel"
    install -Dm644 "$KIT/desktop/sway/config" "$skel/.config/sway/config"
    install -Dm644 "$KIT/desktop/kanshi/config" "$skel/.config/kanshi/config"
    install -Dm644 "$KIT/desktop/foot/foot.ini" "$skel/.config/foot/foot.ini"
    mkdir -p "$skel/.local/bin"
    for f in "$KIT"/desktop/bin/*; do
        case $f in
            */rgb-lib.sh) install -m644 "$f" "$skel/.local/bin/" ;;
            *) install -m755 "$f" "$skel/.local/bin/" ;;
        esac
    done
    (cd "$STAGE" && find . -type f | sort | sed 's|^\.|  |')
}

# ---------------------------------------------------------------------------
install_into() {
    local dir=$1
    [ "$(id -u)" -eq 0 ] || die "run --install as root (the LFS tree is root-owned)"
    [ -d "$dir/etc" ] && [ -d "$dir/usr" ] || die "$dir does not look like an LFS root"
    [ -x "$STAGE/usr/bin/padd" ] || die "nothing staged; run $0 without --install first"

    log "Installing into $dir"
    # Keep the user's own padd settings and game list.
    (cd "$STAGE" && find . -type f) | while read -r f; do
        case $f in
            ./etc/padd.conf|./etc/padd/games) [ -e "$dir/${f#./}" ] && { echo "  kept    ${f#.}"; continue; } ;;
        esac
        install -D -o 0 -g 0 -m "$(stat -c %a "$STAGE/$f")" "$STAGE/$f" "$dir/${f#./}"
        echo "  install ${f#.}"
    done
    mkdir -p "$dir/sources"
    rm -rf "$dir/sources/wvkbd-rgb20sx"
    cp -a "$WVKBD_SRC" "$dir/sources/wvkbd-rgb20sx"
    chown -R 0:0 "$dir/sources/wvkbd-rgb20sx"
    echo "  sources /sources/wvkbd-rgb20sx (build in the chroot: make LAYOUT=rgb20sx install)"
    echo "  fonts   run fc-cache -f in the chroot once BLFS fontconfig is installed"

    [ -n "$user" ] || return 0
    local pw uid gid home
    pw=$(grep "^$user:" "$dir/etc/passwd") || die "no user '$user' in $dir/etc/passwd (create it in the chroot first)"
    uid=$(echo "$pw" | cut -d: -f3); gid=$(echo "$pw" | cut -d: -f4); home=$(echo "$pw" | cut -d: -f6)
    log "Desktop files for $user ($home)"
    mkdir -p "$dir$home"
    cp -a "$STAGE/etc/skel/." "$dir$home/"
    chown -R "$uid:$gid" "$dir$home/.config" "$dir$home/.local"
    chown "$uid:$gid" "$dir$home"
    for g in input video; do
        grep -Eq "^$g:[^:]*:[0-9]+:(.*,)?$user(,|$)" "$dir/etc/group" \
            || echo "  note: $user is not in group $g; padd needs it (in the chroot: usermod -aG $g $user)"
    done
}

# ---------------------------------------------------------------------------
if [ -n "$install_dir" ]; then
    install_into "$install_dir"
else
    build
    log "Done"
    echo "  next: sudo $0 --install \$LFS [--user NAME]"
fi
