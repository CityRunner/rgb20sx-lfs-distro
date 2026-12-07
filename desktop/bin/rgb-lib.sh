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

# bemenu with the device theme: 44 px rows, IBM Plex Mono, amber highlight.
# Usage: printf 'a\nb\n' | menu "Prompt ›" [extra bemenu args]
menu() {
    prompt=$1; shift
    padd_ctl mode menu
    choice=$(bemenu -i -l 12 -p "$prompt" -H 44 \
        --fn 'IBM Plex Mono Semi-Bold 14' \
        --tb '#0b1214' --tf '#f0b429' --fb '#0b1214' --ff '#e6e1d3' \
        --nb '#1a2427' --nf '#e6e1d3' --ab '#1a2427' --af '#e6e1d3' \
        --hb '#f0b429' --hf '#161616' "$@")
    status=$?
    padd_ctl mode pop
    [ $status -eq 0 ] || return 1
    printf '%s\n' "$choice"
}
