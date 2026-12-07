# rgb-lib.sh -- shared helpers for the RGB20SX desktop scripts (POSIX sh).
# Sourced, not executed.

: "${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
RGB_RUN="$XDG_RUNTIME_DIR/rgb20sx"
PADD_CTL="$XDG_RUNTIME_DIR/padd.ctl"     # padd reads commands from this FIFO
mkdir -p "$RGB_RUN"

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

# bemenu in Gotham colours (its popup-menu style: base6 on base2, selection
# base7 on blue, prompt in yellow): 44 px rows, IBM Plex Mono.
# Usage: printf 'a\nb\n' | menu "Prompt ›" [extra bemenu args]
menu() {
    prompt=$1; shift
    padd_ctl mode menu
    choice=$(bemenu -i -l 12 -p "$prompt" -H 44 \
        --fn 'IBM Plex Mono Semi-Bold 14' \
        --tb '#0c1014' --tf '#edb443' --fb '#0c1014' --ff '#d3ebe9' \
        --nb '#091f2e' --nf '#99d1ce' --ab '#091f2e' --af '#99d1ce' \
        --hb '#195466' --hf '#d3ebe9' "$@")
    status=$?
    padd_ctl mode pop
    [ $status -eq 0 ] || return 1
    printf '%s\n' "$choice"
}
