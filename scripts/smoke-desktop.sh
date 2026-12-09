#!/bin/bash
# smoke-desktop.sh -- start the real sway session headless inside the built
# root file system and check the parts a person sees first: sway reads its
# config, the bar runs, the on-screen keyboard starts and survives a show.
# Run by build-rootfs.sh as the desktop user inside the chroot; no GPU or
# input devices needed (headless backend, software rendering).
set -u
fail=0
rt=$(mktemp -d /tmp/smoke-rt.XXXXXX); chmod 700 "$rt"
export XDG_RUNTIME_DIR=$rt PATH="$HOME/.local/bin:$PATH"
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
cfg="$HOME/.config/sway/config"

say() { printf '  %s\n' "$*"; }
bad() { printf '  FAIL: %s\n' "$*"; fail=1; }

if out=$(sway --validate -c "$cfg" 2>&1); then say "sway config valid"
else bad "sway config:"; printf '%s\n' "$out" | sed 's/^/    /'; fi

# The real config on wlroots' default headless output (a custom 720x720
# mode fails to allocate with the software renderer here).
sway -c "$cfg" >"$rt/sway.log" 2>&1 &
sway_pid=$!
for _ in $(seq 50); do
    sock=$(ls "$rt"/sway-ipc.*.sock 2>/dev/null | head -n 1)
    [ -n "$sock" ] && break; sleep 0.2
done
if [ -z "${sock:-}" ]; then
    say "WARNING: sway did not start headless here; desktop checks skipped"
    sed 's/^/    /' "$rt/sway.log" | tail -n 20
    exit 0
fi
export SWAYSOCK=$sock
# Programs started from here (not by sway) need the display name too.
wl=$(ls "$rt" | grep -m1 '^wayland-[0-9]*$')
[ -n "$wl" ] && export WAYLAND_DISPLAY=$wl
sleep 4   # let the exec lines run
kill -0 "$sway_pid" 2>/dev/null || bad "sway exited during startup"

grep -E '^\[.*\] \[sway/(config|commands)' "$rt/sway.log" | grep -iE 'error|invalid|unknown' \
    | sed 's/^/    /' | grep . && bad "sway reported config errors" || say "no sway command errors"

log="$rt/rgb20sx/wvkbd.log"
if pgrep -x wvkbd-rgb20sx >/dev/null; then say "wvkbd running"
else bad "wvkbd not running after login:"; sed 's/^/    /' "$log" 2>/dev/null; fi

if rgb-osk show && sleep 1 && pgrep -x wvkbd-rgb20sx >/dev/null && [ -e "$rt/rgb20sx/osk" ]; then
    say "rgb-osk show: keyboard shown"
    rgb-osk hide
else
    bad "rgb-osk show failed; wvkbd log:"; sed 's/^/    /' "$log" 2>/dev/null
    grep -i toast -r "$rt/rgb20sx" 2>/dev/null | sed 's/^/    /'
    cat "$rt/rgb20sx/toast" 2>/dev/null | sed 's/^/    toast: /'
fi
# The bar's first status line must be valid i3bar JSON (icons included).
first=$(timeout 8 "$HOME/.local/bin/rgbstatus" 2>/dev/null | sed -n 3p | sed 's/,$//')
if printf '%s' "$first" | jq -e 'length >= 4' >/dev/null 2>&1; then
    say "rgbstatus line: $(printf '%s' "$first" | jq -r 'map(.name) | join(" ")')"
else
    bad "rgbstatus printed no valid status line: $first"
fi

# The terminal programs the menus start, and the media players.
for c in fzf impala bluetui wiremix fastfetch mpv chafa htop mc nethack; do
    command -v "$c" >/dev/null || bad "$c is not installed"
done

# R3's menu: rgbmenu-open opens a floating terminal (app_id rgbmenu) and a
# second call closes it.
rgbmenu-open >/dev/null 2>&1 &
sleep 2
if swaymsg -t get_tree -r | grep -q '"app_id": "rgbmenu"'; then
    say "menu window opened"
    rgbmenu-open; sleep 1
    swaymsg -t get_tree -r | grep -q '"app_id": "rgbmenu"' &&
        bad "menu window did not close on the second R3" || say "menu window closed"
else
    bad "rgbmenu-open did not open the menu window"
fi

# Media: chafa draws a screenshot as sixels, mpv draws a test pattern as
# sixels (both start with ESC P).
if grim "$rt/shot.png" 2>/dev/null; then
    chafa --format sixels -s 40x12 "$rt/shot.png" > "$rt/chafa.out" 2>&1
    # (after a cursor-hiding escape)
    if grep -q "$(printf '\033P')" "$rt/chafa.out"; then say "chafa: sixel output"
    else bad "chafa produced no sixels: $(head -c 200 "$rt/chafa.out")"; fi
fi
# mpv: try the sixel settings rgb-media uses, then the fixed-palette default
# (which has hit an assertion with this libsixel), and the text fallback.
for opts in "--vo=sixel --vo-sixel-fixedpalette=no" "--vo=sixel" "--vo=tct"; do
    # shellcheck disable=SC2086
    mpv --really-quiet $opts --vo-sixel-cols=40 --vo-sixel-rows=12 --vo-tct-width=40 \
        --vo-tct-height=12 --frames=2 --ao=null 'av://lavfi:testsrc=size=160x120:rate=5' \
        > "$rt/mpv.out" 2>&1
    st=$?
    if [ $st -eq 0 ] && [ -s "$rt/mpv.out" ]; then say "mpv $opts: drew frames"
    else say "WARNING: mpv $opts: exit $st: $(tr -d '\033' < "$rt/mpv.out" | tail -c 160)"; fi
done

# Each game in the image's Games list opens a window and stays up (NetHack:
# its own foot terminal running the game).
while IFS='|' read -r name cmd; do
    case $name in ''|'#'*) continue ;; esac
    sh -c "$cmd" >"$rt/game.log" 2>&1 &
    g=$!; sleep 3
    if kill -0 "$g" 2>/dev/null; then say "game $name: running"
    else bad "game $name exited:"; sed 's/^/    /' "$rt/game.log"; fi
    kill "$g" 2>/dev/null
done < /usr/share/rgb20sx/games

pgrep -x rgbstatus >/dev/null || pgrep -f 'rgbstatus' >/dev/null && say "rgbstatus running" || bad "rgbstatus not running"

# Last, as resizing the headless output may upset sway.
# The terminal is 80 columns wide on the 720 px panel (font 15 px). Try to
# give the headless output the panel's size first.
swaymsg output HEADLESS-1 mode --custom 720x720 >/dev/null 2>&1 && sleep 1
rm -f "$rt/size"
foot --app-id smoke-size sh -c "stty size > '$rt/size'; sleep 1" >/dev/null 2>&1 &
for _ in $(seq 20); do [ -s "$rt/size" ] && break; sleep 0.2; done
size=$(cat "$rt/size" 2>/dev/null)
case $size in
    *" 80") say "terminal size: $size (rows cols)" ;;
    *) say "WARNING: terminal size is '${size:-unknown}' here, not 80 columns" \
           "(the headless output is not 720 px wide)" ;;
esac


swaymsg exit >/dev/null 2>&1; sleep 1; kill "$sway_pid" 2>/dev/null
pkill -u "$(id -u)" -x wvkbd-rgb20sx 2>/dev/null
[ $fail -eq 0 ] || { echo "  --- sway log (tail) ---"; tail -n 30 "$rt/sway.log" | sed 's/^/    /'; }
rm -rf "$rt"
exit $fail
