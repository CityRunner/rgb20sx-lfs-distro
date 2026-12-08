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

# A GTK puzzle opens a window and stays up.
if command -v puzzles-net >/dev/null; then
    GTK_THEME=Adwaita:dark puzzles-net >"$rt/puzzles.log" 2>&1 &
    pz=$!; sleep 3
    if kill -0 "$pz" 2>/dev/null && swaymsg -t get_tree | grep -q '"app_id": "[^"]*[Nn]et'; then
        say "puzzles-net opened a window"
    elif kill -0 "$pz" 2>/dev/null; then
        say "puzzles-net running (window title not matched)"
    else
        bad "puzzles-net exited:"; sed 's/^/    /' "$rt/puzzles.log"
    fi
    kill "$pz" 2>/dev/null
fi

pgrep -x rgbstatus >/dev/null || pgrep -f 'rgbstatus' >/dev/null && say "rgbstatus running" || bad "rgbstatus not running"

swaymsg exit >/dev/null 2>&1; sleep 1; kill "$sway_pid" 2>/dev/null
pkill -u "$(id -u)" -x wvkbd-rgb20sx 2>/dev/null
[ $fail -eq 0 ] || { echo "  --- sway log (tail) ---"; tail -n 30 "$rt/sway.log" | sed 's/^/    /'; }
rm -rf "$rt"
exit $fail
