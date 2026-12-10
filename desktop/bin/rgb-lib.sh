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

# A menu: fzf in the current terminal (rgbmenu's floating window), in
# Gruvbox dark like the rest: fg1 on the terminal background, selection fg0
# on faded blue (as the sway tabs), prompt and pointer in yellow. padd is in
# menu mode meanwhile, so the d-pad, A, B, Start and Select drive it.
# Usage: printf 'a\nb\n' | menu "Prompt ›" [extra fzf args]
# Prints the choice; fails if the menu was closed (Esc).
menu() {
    prompt=$1; shift
    padd_ctl mode menu
    choice=$(fzf --reverse --no-sort --cycle --info=hidden --no-scrollbar \
        --prompt "$prompt " --pointer '›' --marker ' ' --border none \
        --color 'bg:-1,fg:#ebdbb2,hl:#fabd2f,bg+:#076678,fg+:#fbf1c7,hl+:#fabd2f' \
        --color 'prompt:#fabd2f,pointer:#fabd2f,info:#a89984,gutter:-1,query:#fbf1c7' \
        "$@")
    status=$?
    padd_ctl mode pop
    [ $status -eq 0 ] || return 1
    printf '%s\n' "$choice"
}
