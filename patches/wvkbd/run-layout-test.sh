#!/bin/sh
# run-layout-test.sh -- check the RGB20SX layout (patch 0002) without Wayland.
# Compiles wvkbd's own keyboard.h, config.rgb20sx.h and layout.rgb20sx.h, plus
# the layout and navigation functions copied out of keyboard.c, against small
# stand-ins for Pango, cairo and Wayland (see test-layout.c).
#
# Usage: patches/wvkbd/run-layout-test.sh /path/to/patched/wvkbd
set -eu
src=$(cd "${1:?usage: $0 /path/to/patched/wvkbd}" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Stand-in headers: keyboard.h -> drw.h -> pango/pangocairo.h.
mkdir -p "$tmp/stub/pango"
cat > "$tmp/stub/pango/pangocairo.h" <<'EOF'
typedef struct PangoFontDescription PangoFontDescription;
typedef struct PangoLayout PangoLayout;
typedef struct cairo_surface cairo_surface_t;
typedef struct cairo cairo_t;
typedef struct cairo_region cairo_region_t;
EOF

# Copy functions out of keyboard.c by name: the return-type line before the
# name, through the closing brace.
extract() {
    awk -v name="$1" '
        index($0, name "(") == 1 { print prev; p = 1 }
        p { print }
        p && /^}$/ { exit }
        { prev = $0 }' "$src/keyboard.c"
}
{
    echo '#include <limits.h>'
    echo 'void kbd_unpress_key(struct kbd *kb, uint32_t t) { (void)kb; (void)t; }'
    echo 'void kbd_release_key(struct kbd *kb, uint32_t t) { (void)kb; (void)t; }'
    echo 'void kbd_press_key(struct kbd *kb, struct key *k, uint32_t t) { (void)kb; (void)k; (void)t; }'
    for f in kbd_get_rows kbd_init_layout kbd_get_row_length kbd_get_key \
             kbd_switch_layout kbd_cycle_layer kbd_focusable kbd_rest_state \
             kbd_draw_focus_ring kbd_focus_reset kbd_focus_move; do
        body=$(extract "$f")
        [ -n "$body" ] || { echo "run-layout-test: $f not found in $src/keyboard.c" >&2; exit 1; }
        printf '%s\n\n' "$body"
    done
} > "$tmp/kbd_extract.c"

cp "$src/config.rgb20sx.h" "$tmp/config.h"
cc -std=gnu99 -Wall -Wextra -Wno-unused-parameter -Wno-unused-function \
   -Wno-missing-field-initializers -Werror \
   -I"$tmp" -I"$tmp/stub" -I"$src" -DLAYOUT='"layout.rgb20sx.h"' \
   -o "$tmp/test" "$here/test-layout.c"
"$tmp/test"
