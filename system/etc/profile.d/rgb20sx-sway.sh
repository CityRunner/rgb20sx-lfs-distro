# Start the desktop on tty1 after autologin. Other ttys and SSH get a normal
# shell. To stay in the console instead, switch to tty2 (Ctrl+Alt+F2 on a
# keyboard) or put RGB_NO_SWAY=1 in ~/.bash_profile.
# The desktop scripts (rgbmenu, rgb-osk, ...) live in ~/.local/bin.
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) PATH="$HOME/.local/bin:$PATH"; export PATH ;;
esac

if [ -z "$WAYLAND_DISPLAY" ] && [ "$(tty)" = /dev/tty1 ] && [ -z "${RGB_NO_SWAY:-}" ]; then
    export XDG_CURRENT_DESKTOP=sway
    # No GPU render node (Panfrost didn't probe): draw in software rather than
    # not at all.
    if ! ls /dev/dri/renderD* >/dev/null 2>&1; then
        export WLR_RENDERER=pixman
    fi
    sway_log="${XDG_RUNTIME_DIR:-/tmp}/sway.log"
    sway > "$sway_log" 2>&1
    # Not exec: if sway fails, autologin would restart it in a loop with the
    # kernel log frozen on screen. Stay in this shell and say why instead.
    status=$?
    if [ "$status" -ne 0 ]; then
        printf '\nsway exited with status %s. Last lines of %s:\n\n' "$status" "$sway_log"
        tail -n 15 "$sway_log"
        printf '\nType "sway" to try again.\n'
    else
        logout 2>/dev/null || exit
    fi
fi
