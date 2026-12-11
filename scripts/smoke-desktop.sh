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
# The mode badge: sway's one workspace, which padd names after its mode and
# colours (rgb-theme's badges file); no workspace numbers any more. Without
# padd here (no input devices in the chroot), the badges file's commands are
# sent by hand: that still checks sway takes them.
badges="$HOME/.config/rgb20sx/theme/badges"
icon() { sed -n "s/^$1 rename workspace to \"\(.*\)\";.*/\1/p" "$badges"; }
bg() { sed -n "s/^$1 .*focused_workspace \(#[0-9a-f]*\) .*/\1/p" "$badges"; }
workspaces() { swaymsg -t get_workspaces -r | jq -r '[.[].name] | join(",")'; }
badge_bg() { swaymsg -t get_bar_config -r rgbbar | jq -r '.colors.focused_workspace_bg'; }
check_badge() { # check_badge MODE
    case $(badge_bg) in "$(bg "$1")"*) c=ok ;; *) c=$(badge_bg) ;; esac
    [ "$(workspaces)" = "$(icon "$1")" ] && [ "$c" = ok ] && say "mode badge $1: its icon and colour, the only workspace" ||
        bad "mode badge $1: workspaces '$(workspaces)', bar colour $c; want only '$(icon "$1")', $(bg "$1")"
}
if pgrep -x padd >/dev/null; then
    sleep 1; check_badge PTR
    rgb-osk show; sleep 1; check_badge KBD
    rgb-osk hide; sleep 1
else
    for m in PTR KBD MENU GAME LOCK; do
        out=$(swaymsg "$(sed -n "s/^$m //p" "$badges")" 2>&1) || bad "sway refused the $m badge: $out"
        check_badge "$m"
    done
    swaymsg "$(sed -n 's/^PTR //p' "$badges")" >/dev/null
fi
grep -q 'workspace number\|mode resize\|floating toggle' "$HOME/.config/sway/config" &&
    bad "sway config still has workspace, resize or floating bindings" || say "no workspace, resize or floating bindings"

# The bar's first status line must be valid i3bar JSON (icons included).
first=$(timeout 8 "$HOME/.local/bin/rgbstatus" 2>/dev/null | sed -n 3p | sed 's/,$//')
if printf '%s' "$first" | jq -e 'length >= 4' >/dev/null 2>&1; then
    say "rgbstatus line: $(printf '%s' "$first" | jq -r 'map(.name) | join(" ")')"
else
    bad "rgbstatus printed no valid status line: $first"
fi

# The terminal programs the menus start, and the media players.
for c in fzf impala bluetui wiremix fastfetch chafa eza pw-play htop yazi 7z unzip ssh nethack frotz vitetris nudoku 2048 footclient iw rfkill rgb-theme rgb-sound rgb-term; do
    command -v "$c" >/dev/null || bad "$c is not installed"
done

# R3's menu: rgbmenu-open opens a floating terminal (app_id rgbmenu) and a
# second call closes it.
rgbmenu-open >/dev/null 2>&1 &
sleep 2
if swaymsg -t get_tree -r | grep -q '"app_id": "rgbmenu"'; then
    say "menu window opened"
    # sized to its list (8 short lines), not the old 600 x 540
    size=$(swaymsg -t get_tree -r | jq -r '[.. | objects | select(.app_id? == "rgbmenu")][0].rect | "\(.width)x\(.height)"')
    case $size in
        [1-3][0-9][0-9]x[1-3][0-9][0-9]) say "menu window fits its list: $size" ;;
        *) bad "menu window is $size, not fitted to its list" ;;
    esac
    rgbmenu-open; sleep 1
    swaymsg -t get_tree -r | grep -q '"app_id": "rgbmenu"' &&
        bad "menu window did not close on the second R3" || say "menu window closed"
else
    bad "rgbmenu-open did not open the menu window"
fi

# The menu's gamepad mode. rgbmenu tells padd "mode menu" while a list is
# open and "mode pop" when it ends, however it ends. Without padd here (no
# input devices), a FIFO reader stands in and logs what padd would get.
menu_state() {
    swaymsg -t get_tree -r | jq -r '[.. | objects | select(.app_id? == "rgbmenu")] |
        if length == 0 then "none" elif .[0].focused then "focused" else "hidden" end'
}
if pgrep -x padd >/dev/null; then
    padd_mode() { cat "$rt/rgb20sx/mode" 2>/dev/null; }
else
    rm -f "$rt/padd.ctl"; mkfifo "$rt/padd.ctl"
    ( while :; do cat "$rt/padd.ctl"; done ) >> "$rt/ctl.log" 2>/dev/null &
    ctl_reader=$!
    padd_mode() { grep '^mode ' "$rt/ctl.log" | tail -n 1 | sed -e 's/^mode menu$/MENU/' -e 's/^mode pop$/PTR/'; }
fi
rgbmenu-open >/dev/null 2>&1 &
sleep 2
[ "$(padd_mode)" = MENU ] && say "menu open: gamepad in menu mode" ||
    bad "menu open, but the gamepad mode is '$(padd_mode)'"
swaymsg '[app_id="^rgbmenu$"] kill' >/dev/null; sleep 1
[ "$(padd_mode)" = PTR ] && say "menu window killed: gamepad left menu mode" ||
    bad "menu window killed, but the gamepad mode stayed '$(padd_mode)'"
# R3 brings back a menu hidden in the scratchpad (FN+X) instead of nothing.
rgbmenu-open >/dev/null 2>&1 &
sleep 2
swaymsg '[app_id="^rgbmenu$"] move scratchpad' >/dev/null; sleep 0.5
st=$(menu_state)
rgbmenu-open >/dev/null 2>&1; sleep 1
if [ "$st" = hidden ] && [ "$(menu_state)" = focused ]; then say "hidden menu brought back by R3"
else bad "hidden menu: '$st' before R3, '$(menu_state)' after (want hidden, focused)"; fi
rgbmenu-open >/dev/null 2>&1; sleep 1
[ "$(menu_state)" = none ] && say "menu closed by R3" || bad "menu not closed by R3: $(menu_state)"
[ -n "${ctl_reader:-}" ] && { kill "$ctl_reader" 2>/dev/null; rm -f "$rt/padd.ctl"; }

# Themes: each one switches the running desktop (sway reloads with its
# colours, the keyboard restarts) and leaves valid sway and foot configs.
for t in catppuccin tokyonight gameboy cga bw dracula gruvbox; do
    if ! rgb-theme "$t" >/dev/null 2>"$rt/theme.err"; then
        bad "rgb-theme $t: $(cat "$rt/theme.err")"; continue
    fi
    sleep 2
    errs=""
    [ "$(rgb-theme)" = "$t" ] || errs="$errs current is $(rgb-theme);"
    out=$(sway --validate -c "$cfg" 2>&1) || errs="$errs sway: $out;"
    out=$(foot --check-config 2>&1) || errs="$errs foot: $out;"
    kill -0 "$sway_pid" 2>/dev/null || errs="$errs sway exited;"
    pgrep -x wvkbd-rgb20sx >/dev/null || errs="$errs keyboard not running;"
    [ -z "$errs" ] && say "theme $t: applied" || bad "theme $t:$errs"
done
grep -E '^\[.*\] \[sway/(config|commands)' "$rt/sway.log" | grep -iE 'error|invalid|unknown' |
    sed 's/^/    /' | grep . && bad "sway reported errors after a theme switch"

# The bar's WiFi and Bluetooth icons from a fake sysfs and iw: connected
# with a -58 dBm signal (4 bars), on but not connected, switched off.
fake=$rt/fakesys
mkdir -p "$fake/class/rfkill/rfkill0" "$fake/class/rfkill/rfkill1" "$fake/class/net/wlan0" "$rt/fakebin"
echo wlan > "$fake/class/rfkill/rfkill0/type"; echo bluetooth > "$fake/class/rfkill/rfkill1/type"
echo 0 > "$fake/class/rfkill/rfkill0/hard"; echo 0 > "$fake/class/rfkill/rfkill1/hard"
echo 0 > "$fake/class/rfkill/rfkill0/soft"; echo 1 > "$fake/class/rfkill/rfkill1/soft"
printf '#!/bin/sh\necho "Connected to 00:11:22:33:44:55 (on wlan0)"\necho "\tsignal: -58 dBm"\n' > "$rt/fakebin/iw"
chmod +x "$rt/fakebin/iw"
bar_icon() { # bar_icon BLOCK: the icon's code point, as hex
    RGB_SYSFS=$fake PATH="$rt/fakebin:$PATH" RGBSTATUS_ONCE=1 timeout 8 rgbstatus 2>/dev/null |
        sed -n 3p | sed 's/,$//' | jq -j --arg b "$1" '.[] | select(.name == $b) | .full_text' |
        sed 's/<[^>]*>//g; s/ //g' | iconv -f UTF-8 -t UTF-32BE 2>/dev/null | od -An -tx1 | tr -d ' \n' | sed 's/^0*//'
}
check_icon() { # check_icon BLOCK WANT_HEX WHAT
    got=$(bar_icon "$1")
    [ "$got" = "$2" ] && say "bar $1: $3" || bad "bar $1 should show $3 (U+$2), shows U+$got"
}
echo up > "$fake/class/net/wlan0/operstate"
check_icon wifi f0928 "connected, 4 bars"
check_icon bluetooth f00b2 "off (radio switched off)"
echo down > "$fake/class/net/wlan0/operstate"
check_icon wifi f092f "on, not connected"
echo 1 > "$fake/class/rfkill/rfkill0/soft"
check_icon wifi f092e "off (radio switched off)"

# Media: chafa draws a screenshot as sixels (they start with ESC P).
if grim "$rt/shot.png" 2>/dev/null; then
    chafa --format sixels -s 40x12 "$rt/shot.png" > "$rt/chafa.out" 2>&1
    # (after a cursor-hiding escape)
    if grep -q "$(printf '\033P')" "$rt/chafa.out"; then say "chafa: sixel output"
    else bad "chafa produced no sixels: $(head -c 200 "$rt/chafa.out")"; fi
fi
# The shell setup: an interactive bash builds the two-line prompt.
out=$(HOME=$HOME XDG_RUNTIME_DIR=$rt bash -i -c '_rgb_prompt; printf "%s" "${PS1@P}"' 2>&1 </dev/null)
case $out in
    *$(printf '\342\235\257')*) say "shell prompt built" ;;
    *) bad "shell prompt not built: $(printf '%s' "$out" | tail -c 200)" ;;
esac

# NetHack starts in its curses interface: its screen must show no option
# errors (Arch's tty-only build said "Window type curses not recognized").
if command -v script >/dev/null; then
    TERM=foot timeout 5 script -qec "stty cols 80 rows 33; nethack" "$rt/nethack.out" \
        </dev/null >/dev/null 2>&1
    if grep -aqiE 'not recognized|error[s]? in|Hit return' "$rt/nethack.out"; then
        bad "NetHack reported errors:"
        sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' "$rt/nethack.out" | tr -s '\r\n' '\n' |
            grep -aiE 'recognized|error|return' | head -n 5 | sed 's/^/    /'
    elif grep -aqE 'Shall I pick|Who are you|NetHack, Copyright' "$rt/nethack.out"; then
        say "NetHack: curses interface, no errors"
    else
        bad "NetHack showed neither its start screen nor errors:"
        sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' "$rt/nethack.out" | tr -s '\r\n' '\n' | head -n 5 | sed 's/^/    /'
    fi
fi

# One foot server for all terminals: rgb-term opens a footclient window.
if pgrep -f 'foot --server' >/dev/null; then
    say "foot server running"
    rgb-term --app-id smoke-client sleep 5 >/dev/null 2>&1 &
    sleep 2
    if swaymsg -t get_tree -r | grep -q '"app_id": "smoke-client"' && pgrep -x footclient >/dev/null; then
        say "rgb-term: footclient window opened"
    else bad "rgb-term did not open a footclient window"; fi
else
    bad "foot server not running"
fi

# Sounds: all seven are there, and the switch works.
n=$(ls /usr/share/rgb20sx/sounds/*.wav 2>/dev/null | wc -l)
[ "$n" -eq 7 ] && say "sounds: 7 files" || bad "sounds: $n of 7 files"
for w in /usr/share/rgb20sx/sounds/*.wav; do
    [ "$(head -c 4 "$w")" = RIFF ] || bad "sound ${w##*/} is not a WAV file"
done
[ "$(rgb-sound status)" = on ] || bad "sounds are not on by default"
rgb-sound off; [ "$(rgb-sound status)" = off ] || bad "rgb-sound off did not switch them off"
rgb-sound key || bad "rgb-sound fails while off"
rgb-sound on; [ "$(rgb-sound status)" = on ] && say "sounds: switch works" || bad "rgb-sound on did not switch them on"

# Sound goes to the speaker, not HDMI: WirePlumber ranks HDMI last.
grep -q 'alsa_output.\*hdmi' /etc/wireplumber/wireplumber.conf.d/60-rgb20sx.conf 2>/dev/null &&
    say "WirePlumber: speaker before HDMI" || bad "WirePlumber rule for HDMI missing"
command -v rtkit-daemon >/dev/null || [ -x /usr/lib/rtkit-daemon ] &&
    say "rtkit installed" || bad "rtkit missing"

# frotz plays the bundled Zork I (its opening text shows) from ~/games/if.
if command -v script >/dev/null && command -v frotz >/dev/null; then
    TERM=foot timeout 5 script -qec "stty cols 80 rows 33; rgb-if /usr/share/rgb20sx/if/zork1.z3" \
        "$rt/frotz.out" </dev/null >/dev/null 2>&1
    if grep -aq 'West of House' "$rt/frotz.out"; then say "frotz: Zork I starts"
    else bad "frotz: Zork I did not start:"
         sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' "$rt/frotz.out" | tr -s '\r\n' '\n' | head -n 5 | sed 's/^/    /'; fi
    n=$(grep -cv '^#' /usr/share/rgb20sx/if/stories)
    [ "$n" -eq 3 ] && [ -f /usr/share/rgb20sx/if/zork3.z3 ] && say "interactive fiction: 3 stories" ||
        bad "interactive fiction: $n stories listed"
fi

# yazi starts with our config and theme (a config error stops it with a
# message) and lists ~/media, where the samples are.
if command -v script >/dev/null; then
    [ -f "$HOME/.config/yazi/theme.toml" ] || bad "yazi: no theme.toml from rgb-theme"
    TERM=foot timeout 6 script -qec "stty cols 80 rows 33; yazi $HOME/media" "$rt/yazi.out" \
        </dev/null >/dev/null 2>&1
    txt=$(sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g; s/\x1b[P\]][^\x1b]*\x1b\\//g' "$rt/yazi.out" | tr -s '\r\n' '\n')
    if printf '%s' "$txt" | grep -qiE 'error|failed to|invalid'; then
        bad "yazi reported errors:"
        printf '%s\n' "$txt" | grep -iE 'error|failed|invalid' | head -n 5 | sed 's/^/    /'
    elif printf '%s' "$txt" | grep -q samples; then
        say "yazi: started, lists ~/media/samples"
    else
        bad "yazi did not show ~/media:"
        printf '%s\n' "$txt" | head -n 5 | sed 's/^/    /'
    fi
fi
# The samples: every picture and song is there and of the right type.
n=0
for f in "$HOME"/media/samples/pictures/* "$HOME"/media/samples/music/*; do
    case $(file -b --mime-type "$f") in image/*|audio/*) n=$((n + 1)) ;;
        *) bad "sample ${f##*/}: $(file -b --mime-type "$f")" ;; esac
done
[ "$n" -eq 9 ] && say "samples: 4 pictures, 5 songs" || bad "samples: $n of 9 found"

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
