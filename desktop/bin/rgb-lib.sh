# rgb-lib.sh -- shared helpers for the RGB20SX desktop scripts (POSIX sh).
# Sourced, not executed.

: "${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
RGB_RUN="$XDG_RUNTIME_DIR/rgb20sx"
PADD_CTL="$XDG_RUNTIME_DIR/padd.ctl"     # padd reads commands from this FIFO
RGB_THEME="${XDG_CONFIG_HOME:-$HOME/.config}/rgb20sx/theme/colors.sh"  # by rgb-theme
mkdir -p "$RGB_RUN" 2>/dev/null

# The current theme's colours as TH_* variables (rrggbb, no "#"). Writes
# Gruvbox's first if no theme was ever chosen.
theme_load() {
    [ -r "$RGB_THEME" ] || "$(dirname "$0")/rgb-theme" --files gruvbox >/dev/null 2>&1
    . "$RGB_THEME"
}

# Radios: true if a WiFi ("wlan") or Bluetooth radio is there and neither
# switched off by rfkill nor by a hardware switch. Read from sysfs (no root
# needed); RGB_SYSFS lets the tests use a fake one.
radio_on() { # radio_on wlan|bluetooth (read builtin only: the bar calls it every second)
    for r in "${RGB_SYSFS:-/sys}"/class/rfkill/rfkill*; do
        t=''; { read -r t < "$r/type"; } 2>/dev/null
        [ "$t" = "$1" ] || continue
        so=''; ha=''
        { read -r so < "$r/soft"; read -r ha < "$r/hard"; } 2>/dev/null
        [ "$so$ha" = 00 ] && return 0
    done
    return 1
}

# Send one command line to padd. Opening the FIFO read-write never blocks,
# so a missing or busy padd can't hang a menu.
padd_ctl() {
    [ -p "$PADD_CTL" ] || return 0
    printf '%s\n' "$*" 1<>"$PADD_CTL"
}

# Show a short message in the status bar for about 4 seconds.
toast() { # shown in the bar for 4 s (rgbstatus reads "EPOCH MESSAGE")
    printf '%s %s\n' "$(date +%s)" "$*" > "$RGB_RUN/toast"
}

# The terminal's character cell in pixels, as foot reports it (CSI 16 t:
# ESC [ 6 ; height ; width t). Sets cw and ch; 9 x 21 if there is no answer.
cell_size() {
    cw=9 ch=21
    old=$(stty -g </dev/tty 2>/dev/null) || return 0
    stty raw -echo min 0 time 3 </dev/tty
    printf '\033[16t' >/dev/tty
    r=$(dd bs=64 count=1 2>/dev/null </dev/tty)
    stty "$old" </dev/tty
    case $r in *'[6;'*';'*t*) ;; *) return 0 ;; esac
    r=${r#*\[6;}; r=${r%%t*}
    h_=${r%%;*} w_=${r#*;}
    case $h_$w_ in ''|*[!0-9]*) return 0 ;; esac
    [ "$h_" -gt 0 ] && [ "$w_" -gt 0 ] && ch=$h_ cw=$w_
}

# The menu window's size: room for COLS x ROWS character cells, centred.
# Only inside rgbmenu's window. The cell size comes from foot; then the
# rows the terminal really got are counted (stty size) and any that are
# missing (borders, rounding) are added, so no list line is cut off.
menu_fit() { # menu_fit COLS ROWS
    [ -n "${RGB_MENU_WINDOW:-}" ] || return 0
    cell_size
    w=$(( $1 * cw + 8 )); h=$(( $2 * ch + 4 ))
    [ $w -ge 240 ] || w=240; [ $w -le 700 ] || w=700
    tries=0
    while :; do
        [ $h -le 660 ] || h=660
        swaymsg "[app_id=\"^rgbmenu\$\"] resize set $w $h, move position center" >/dev/null 2>&1
        tries=$((tries + 1))
        [ $tries -le 3 ] && [ $h -lt 660 ] || return 0
        sleep 0.05
        rows=$(stty size </dev/tty 2>/dev/null) || return 0
        rows=${rows%% *}
        [ "${rows:-0}" -lt "$2" ] || return 0
        h=$(( h + ($2 - rows) * ch ))
    done
}

# A menu: fzf in the current terminal (rgbmenu's floating window), in the
# theme's colours: text on the terminal background, the selection as the
# focused sway tab, the prompt in the accent colour. The window shrinks to
# fit the list. padd is in menu mode meanwhile, so the d-pad, A, B, Start
# and Select drive it; each move plays the menu click (rgb-sound).
# Lines are "label" or "icon<TAB>label"; the choice is printed without
# its icon.
# Usage: printf 'a\nb\n' | menu "Prompt ›" [extra fzf args]
# Prints the choice; fails if the menu was closed (Esc).
menu() {
    prompt=$1; shift
    theme_load
    items=$(cat)
    n=$(printf '%s\n' "$items" | wc -l)
    cols=$(printf '%s\n' "$prompt" "$items" | sed 's/\t/  /' | wc -L)
    menu_fit $((cols + 4)) $((n + 2))
    click="$(dirname "$0")/rgb-sound click"
    padd_ctl mode menu
    choice=$(printf '%s\n' "$items" | fzf --reverse --no-sort --cycle --info=hidden --no-scrollbar \
        --prompt "$prompt " --pointer '›' --marker ' ' --border none --tabstop 2 \
        --bind "up:up+execute-silent($click)" --bind "down:down+execute-silent($click)" \
        --color "bg:-1,fg:#$TH_FG,hl:#$TH_ACCENT,bg+:#$TH_SEL,fg+:#$TH_ON_SEL,hl+:#$TH_ON_SEL" \
        --color "prompt:#$TH_ACCENT,pointer:#$TH_ON_SEL,info:#$TH_DIM,gutter:-1,query:#$TH_BRIGHT" \
        "$@")
    status=$?
    padd_ctl mode pop
    [ $status -eq 0 ] || return 1
    printf '%s\n' "${choice#*	}"
}
