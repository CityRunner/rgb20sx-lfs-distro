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

# bemenu in Gruvbox dark: fg1 on bg1, selection fg0 on faded blue (as the
# sway tabs), prompt in yellow; 44 px rows, IBM Plex Mono.
# Usage: printf 'a\nb\n' | menu "Prompt ›" [extra bemenu args]
# Text entry (e.g. a WiFi passphrase): bemenu with no list and the on-screen
# keyboard shown. padd stays in keyboard mode, not menu mode: the d-pad moves
# the key focus, A types, B deletes, Start confirms, Select cancels. The
# keyboard is hidden again however the prompt ends.
ask() { # ask <prompt> [bemenu options] -> the text on stdout
    prompt=$1; shift
    "$(dirname "$0")/rgb-osk" show
    answer=$(: | bemenu -p "$prompt" -H 44 \
        --fn 'IBM Plex Mono Semi-Bold 14' \
        --tb '#1d2021' --tf '#fabd2f' --fb '#1d2021' --ff '#fbf1c7' \
        --nb '#3c3836' --nf '#ebdbb2' --hb '#076678' --hf '#fbf1c7' "$@")
    status=$?
    "$(dirname "$0")/rgb-osk" hide
    [ $status -eq 0 ] || return 1
    printf '%s\n' "$answer"
}

menu() {
    prompt=$1; shift
    padd_ctl mode menu
    choice=$(bemenu -i -l 12 -p "$prompt" -H 44 \
        --fn 'IBM Plex Mono Semi-Bold 14' \
        --tb '#1d2021' --tf '#fabd2f' --fb '#1d2021' --ff '#fbf1c7' \
        --nb '#3c3836' --nf '#ebdbb2' --ab '#3c3836' --af '#ebdbb2' \
        --hb '#076678' --hf '#fbf1c7' "$@")
    status=$?
    padd_ctl mode pop
    [ $status -eq 0 ] || return 1
    printf '%s\n' "$choice"
}
