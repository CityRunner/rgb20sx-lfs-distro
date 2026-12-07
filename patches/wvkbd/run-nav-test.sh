#!/bin/sh
# run-nav-test.sh -- unit-test the d-pad navigation added by the wvkbd patch,
# without Wayland: the new functions are compiled against small stand-ins
# for wvkbd's key structures (see test-nav.c).
#
# Usage: patches/wvkbd/run-nav-test.sh /path/to/patched/wvkbd
set -eu
src=${1:?usage: $0 /path/to/patched/wvkbd}
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Copy the patch's functions, from kbd_focusable() to the end of kbd_focus_move().
awk '/^kbd_focusable\(const struct key \*k\)/ { p = 1; print "static bool" }
     p { print }
     /^kbd_focus_move/ { m = 1 }
     p && m && /^}$/ { exit }' "$src/keyboard.c" > "$tmp/nav_extract.c"
cp "$here/test-nav.c" "$tmp/test.c"
cc -std=c11 -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -Werror \
   -o "$tmp/test" "$tmp/test.c"
"$tmp/test"
