# wvkbd: d-pad navigation

wvkbd is built for touchscreens; the RGB20SX has none. This patch adds a
focus ring that an outside program (padd) moves over the keys, and a way to
press the focused key, so the keyboard works from the d-pad and A button
(requirement OSK-1).

- **Patch:** `0001-Add-d-pad-navigation-through-a-control-FIFO-ctl.patch`
- **Base:** upstream wvkbd at commit `4ae7824` (Nov 2026); applies cleanly with `git apply`.
- **Size:** about 300 lines across `keyboard.c`, `keyboard.h` and `main.c`; no new dependencies.

## Control FIFO

Start wvkbd with `--ctl PATH`. It creates the FIFO if needed and reads one
command per line:

| Command | Effect |
| --- | --- |
| `up`, `down`, `left`, `right` | Move the focus ring. Left/right stay in the row and wrap; up/down go to the nearest key in the next row and wrap top ↔ bottom |
| `press`, `release` | Press / release the focused key (hold = key repeat) |
| `tap` | Press and release |
| `layer next`, `layer prev` | Switch layer (L1 / R1) |
| `mod shift`, `mod caps`, `mod ctrl`, `mod alt` | Latch or unlatch a modifier without a key on screen (Y, L2, R2) |
| `focus on`, `focus off` | Show or hide the focus ring |
| `show`, `hide` | Same as SIGUSR2 / SIGUSR1 |

Movement and presses are ignored while the keyboard is hidden. After a layer
switch the ring stays on the key nearest to where it was.

Example by hand:

```sh
wvkbd-mobintl --ctl "$XDG_RUNTIME_DIR/wvkbd.ctl" &
echo 'focus on' > "$XDG_RUNTIME_DIR/wvkbd.ctl"
printf 'right\nright\ntap\n' > "$XDG_RUNTIME_DIR/wvkbd.ctl"   # types "e"
```

## Build

```sh
git clone https://github.com/jjsullivan5196/wvkbd.git
cd wvkbd
git checkout 4ae7824
git apply /path/to/patches/wvkbd/0001-*.patch
make            # needs wayland-client, xkbcommon, pango, cairo, wayland-scanner
make install
```

## Test

`run-nav-test.sh` compiles the new navigation functions from a patched
checkout against small stand-ins for wvkbd's structures (`test-nav.c`) and
walks 21 moves over a 4-row layout shaped like the design mockup, including
wrap-around, a padding key and wide keys:

```sh
patches/wvkbd/run-nav-test.sh /path/to/patched/wvkbd
```

## Status

The navigation logic passes that test. The full program has **not** been
compiled or run: no Wayland libraries were available where it was written.
First check on real hardware (or any sway desktop): build, start with
`--ctl`, and drive it with `echo` as above.

Still to do: an RGB20SX layout (abc, programmer symbols, F1–F12; OSK-2) to
replace mobintl, and offering the patch upstream.
