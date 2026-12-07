# Start the desktop on tty1 after autologin. Other ttys and SSH get a normal
# shell. To stay in the console instead, switch to tty2 (Ctrl+Alt+F2 on a
# keyboard) or put RGB_NO_SWAY=1 in ~/.bash_profile.
if [ -z "$WAYLAND_DISPLAY" ] && [ "$(tty)" = /dev/tty1 ] && [ -z "${RGB_NO_SWAY:-}" ]; then
    export XDG_CURRENT_DESKTOP=sway
    exec sway > "${XDG_RUNTIME_DIR:-/tmp}/sway.log" 2>&1
fi
