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
radio_on() { # radio_on wlan|bluetooth
    for r in "${RGB_SYSFS:-/sys}"/class/rfkill/rfkill*; do
        [ "$(cat "$r/type" 2>/dev/null)" = "$1" ] || continue
        [ "$(cat "$r/soft" "$r/hard" 2>/dev/null | tr -d '\n')" = 00 ] && return 0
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
toast() {
    printf '%s\n' "$*" > "$RGB_RUN/toast"
}

# A menu: fzf in the current terminal (rgbmenu's floating window), in the
# theme's colours: text on the terminal background, the selection as the
# focused sway tab, the prompt in the accent colour. padd is in
# menu mode meanwhile, so the d-pad, A, B, Start and Select drive it.
# Usage: printf 'a\nb\n' | menu "Prompt ›" [extra fzf args]
# Prints the choice; fails if the menu was closed (Esc).
menu() {
    prompt=$1; shift
    theme_load
    padd_ctl mode menu
    choice=$(fzf --reverse --no-sort --cycle --info=hidden --no-scrollbar \
        --prompt "$prompt " --pointer '›' --marker ' ' --border none \
        --color "bg:-1,fg:#$TH_FG,hl:#$TH_ACCENT,bg+:#$TH_SEL,fg+:#$TH_ON_SEL,hl+:#$TH_ON_SEL" \
        --color "prompt:#$TH_ACCENT,pointer:#$TH_ON_SEL,info:#$TH_DIM,gutter:-1,query:#$TH_BRIGHT" \
        "$@")
    status=$?
    padd_ctl mode pop
    [ $status -eq 0 ] || return 1
    printf '%s\n' "$choice"
}
