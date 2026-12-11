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

# The menu window's size: fit COLS x ROWS character cells (IBM Plex Mono
# 15 px in foot: 9 x 20 px), centred. Only inside rgbmenu's window.
menu_fit() { # menu_fit COLS ROWS
    [ -n "${RGB_MENU_WINDOW:-}" ] || return 0
    w=$(( $1 * 9 + 8 )); h=$(( $2 * 20 + 8 ))
    [ $w -ge 240 ] || w=240; [ $w -le 700 ] || w=700
    [ $h -le 660 ] || h=660
    swaymsg "[app_id=\"^rgbmenu\$\"] resize set $w $h, move position center" >/dev/null 2>&1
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
