#!/bin/sh
# run-mod-test.sh -- unit-test patch 0004's modifier functions (kbd_set_mod,
# kbd_shift_lock) without Wayland, against stand-ins (see test-mods.c).
#
# Usage: patches/wvkbd/run-mod-test.sh /path/to/patched/wvkbd
set -eu
src=${1:?usage: $0 /path/to/patched/wvkbd}
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Copy the patch's functions, from kbd_set_mod() to the end of kbd_shift_lock().
awk '/^kbd_set_mod\(/ { p = 1; print "void" }
     p { print }
     /^kbd_shift_lock\(/ { m = 1 }
     p && m && /^}$/ { exit }' "$src/keyboard.c" > "$tmp/mods_extract.c"
cp "$here/test-mods.c" "$tmp/test.c"
cc -std=c11 -Wall -Wextra -Werror -o "$tmp/test" "$tmp/test.c"
"$tmp/test"
