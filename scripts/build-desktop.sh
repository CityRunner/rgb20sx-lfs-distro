#!/usr/bin/env bash
# build-desktop.sh -- build padd, prepare the patched wvkbd sources, fetch the
# system font and stage the desktop files; scripts/build-rootfs.sh then
# installs them into the image with --install.
#
# Usage:
#   scripts/build-desktop.sh                    # test + build + stage
#   sudo scripts/build-desktop.sh --install DIR # copy the staged files into DIR
#
# Build (no root needed):
#   1. padd's unit tests with the build machine's compiler (skip: NO_TEST=1)
#   2. padd for the device with ${CROSS_COMPILE}gcc (plain gcc on an arm64
#      host), linked statically so it doesn't depend on the image's glibc;
#      checked to be AArch64. Override with PADD_CC, PADD_LINK=static|dynamic,
#      PADD_CFLAGS.
#   3. wvkbd at $WVKBD_REF with patches/wvkbd applied and tested; it is
#      compiled inside the image by build-rootfs.sh
#   4. IBM Plex Mono, the system font: the release zip at $PLEX_MONO_URL,
#      checked against $PLEX_MONO_SHA256 (downloaded once into $WORK/sources)
#   5. staging tree $OUT/desktop/root:
#        /usr/bin/padd, /etc/padd.conf, /etc/padd/games,
#        /usr/share/fonts/ibm-plex-mono/*.ttf + LICENSE.txt,
#        /etc/fonts/local.conf (Plex Mono as monospace, sans-serif, serif),
#        /etc/wireplumber/wireplumber.conf.d/60-rgb20sx.conf (speaker before HDMI),
#        /etc/skel/.config/{sway,kanshi}/config, /etc/skel/.config/foot/foot.ini,
#        /etc/skel/.local/bin/rgb*
#
# --install DIR (root): copies the staging tree into the root file system at
# DIR, owned by root, and the wvkbd sources to DIR/sources/wvkbd-rgb20sx.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/rgb20sx.env
. "$KIT/config/rgb20sx.env"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

: "${NO_TEST:=0}"
: "${PADD_CC:=}"
: "${PADD_LINK:=}"
: "${PADD_CFLAGS:=$RGB_CFLAGS}"
D="$OUT/desktop"
STAGE="$D/root"
WVKBD_SRC="$D/src/wvkbd-rgb20sx"

install_dir=""
while [ $# -gt 0 ]; do
    case "$1" in
        --install) install_dir=${2:?--install needs a directory}; shift 2 ;;
        -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
        *) die "unknown option $1 (see --help)" ;;
    esac
done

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

    local cc=${PADD_CC:-${CROSS_COMPILE}gcc} link=${PADD_LINK:-static}
    command -v "$cc" >/dev/null || die "$cc not found (set PADD_CC or CROSS_COMPILE)"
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
        "$KIT/patches/wvkbd/run-mod-test.sh" "$WVKBD_SRC" | tail -n 1
        bash "$KIT/desktop/tests/test-audio-default.sh" "$KIT/desktop/bin" ||
            die "rgb-audio-default picks the wrong sound output"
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
        || die "$zip does not match PLEX_MONO_SHA256 (new release? update both in config/rgb20sx.env)"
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
    install -Dm644 "$KIT/desktop/wireplumber/60-rgb20sx.conf" \
        "$STAGE/etc/wireplumber/wireplumber.conf.d/60-rgb20sx.conf"
    install -Dm644 "$KIT/desktop/help/controls.txt" "$STAGE/usr/share/rgb20sx/controls.txt"
    install -Dm644 "$KIT/desktop/games/games" "$STAGE/usr/share/rgb20sx/games"
    install -Dm644 "$KIT/desktop/help/help.lesskey" "$STAGE/usr/share/rgb20sx/help.lesskey"
    install -Dm644 "$KIT/desktop/shell/bashrc" "$STAGE/usr/share/rgb20sx/bashrc"
    for f in "$KIT"/desktop/themes/*.theme "$KIT/desktop/themes/README.md"; do
        install -Dm644 "$f" "$STAGE/usr/share/rgb20sx/themes/${f##*/}"
    done
    for f in "$KIT"/desktop/sounds/*.wav "$KIT/desktop/sounds/README.md"; do
        install -Dm644 "$f" "$STAGE/usr/share/rgb20sx/sounds/${f##*/}"
    done
    local skel="$STAGE/etc/skel"
    install -Dm644 "$KIT/desktop/sway/config" "$skel/.config/sway/config"
    install -Dm644 "$KIT/desktop/kanshi/config" "$skel/.config/kanshi/config"
    install -Dm644 "$KIT/desktop/foot/foot.ini" "$skel/.config/foot/foot.ini"
    install -Dm644 "$KIT/desktop/games/nethackrc" "$skel/.nethackrc"
    install -Dm644 "$KIT/desktop/shell/user-bashrc" "$skel/.bashrc"
    install -Dm644 "$KIT/desktop/shell/inputrc" "$skel/.inputrc"
    install -Dm644 "$KIT/desktop/shell/nanorc" "$skel/.config/nano/nanorc"
    install -Dm644 "$KIT/desktop/fastfetch/config.jsonc" "$skel/.config/fastfetch/config.jsonc"
    install -Dm644 "$KIT/desktop/yazi/yazi.toml" "$skel/.config/yazi/yazi.toml"
    # Pictures and music to try: ~/media/samples (see desktop/samples)
    for f in "$KIT"/desktop/samples/pictures/* "$KIT"/desktop/samples/music/* \
             "$KIT/desktop/samples/README.md"; do
        install -Dm644 "$f" "$skel/media/samples/${f#"$KIT"/desktop/samples/}"
    done
    # Interactive fiction: Zork I-III (MIT, see desktop/if/README.md); saves
    # and your own story files go in ~/games/if
    for f in "$KIT"/desktop/if/*.z3 "$KIT/desktop/if/stories" "$KIT/desktop/if/README.md" \
             "$KIT/desktop/if/LICENSE-zork"; do
        install -Dm644 "$f" "$STAGE/usr/share/rgb20sx/if/${f##*/}"
    done
    mkdir -p "$skel/games/if"
    # The first theme, Gruvbox: its colour files for foot, sway, yazi and the rest.
    env -u XDG_CONFIG_HOME HOME="$skel" RGB_THEMES="$KIT/desktop/themes" \
        sh "$KIT/desktop/bin/rgb-theme" --files gruvbox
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
    [ "$(id -u)" -eq 0 ] || die "run --install as root"
    [ -d "$dir/etc" ] && [ -d "$dir/usr" ] || die "$dir does not look like a root file system"
    [ -x "$STAGE/usr/bin/padd" ] || die "nothing staged; run $0 without --install first"

    log "Installing into $dir"
    (cd "$STAGE" && find . -type f) | while read -r f; do
        install -D -o 0 -g 0 -m "$(stat -c %a "$STAGE/$f")" "$STAGE/$f" "$dir/${f#./}"
        echo "  install ${f#.}"
    done
    mkdir -p "$dir/sources"
    rm -rf "$dir/sources/wvkbd-rgb20sx"
    cp -a "$WVKBD_SRC" "$dir/sources/wvkbd-rgb20sx"
    chown -R 0:0 "$dir/sources/wvkbd-rgb20sx"
    echo "  sources /sources/wvkbd-rgb20sx"
}

# ---------------------------------------------------------------------------
if [ -n "$install_dir" ]; then
    install_into "$install_dir"
else
    build
    log "Done"
    echo "  next: sudo scripts/build-rootfs.sh (installs this into the image)"
fi
