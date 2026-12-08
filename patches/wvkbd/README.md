# wvkbd: d-pad navigation and the RGB20SX layout

wvkbd is built for touchscreens; the RGB20SX has none. Two patches make it
work from the gamepad:

| Patch | What it does | Requirement |
| --- | --- | --- |
| `0001-Add-d-pad-navigation-through-a-control-FIFO-ctl.patch` | A focus ring that an outside program (padd) moves over the keys, and a way to press the focused key | OSK-1 |
| `0002-Add-rgb20sx-layout-for-gamepad-driven-handhelds.patch` | The `rgb20sx` layout: letters, programmer symbols, F-keys, in the desktop's colours | OSK-2 |

- **Base:** upstream wvkbd at commit `4ae7824` (Nov 2026); both apply cleanly with `git am` or `git apply`.
- **Size:** about 320 lines of C for 0001 (`keyboard.c`, `keyboard.h`, `main.c`); 0002 only adds three layout files. No new dependencies.

## Control FIFO (patch 0001)

Start wvkbd with `--ctl PATH`. It creates the FIFO if needed and reads one
command per line:

| Command | Effect |
| --- | --- |
| `up`, `down`, `left`, `right` | Move the focus ring. Left/right stay in the row and wrap; up/down go to the nearest key in the next row and wrap top ↔ bottom |
| `press`, `release` | Press / release the focused key (hold = key repeat) |
| `tap` | Press and release |
| `layer next`, `layer prev` | Switch layer (R1 / L1). Latched modifiers are left alone, unlike wvkbd's own layer key, which reads Shift as "back" and Ctrl as "first layer" |
| `mod shift`, `mod caps`, `mod ctrl`, `mod alt` | Latch or unlatch a modifier without a key on screen (Y, L2, R2) |
| `focus on`, `focus off` | Show or hide the focus ring |
| `show`, `hide` | Same as SIGUSR2 / SIGUSR1 |

Movement and presses are ignored while the keyboard is hidden. After a layer
switch the ring stays on the key nearest to where it was.

Example by hand:

```sh
wvkbd-rgb20sx --ctl "$XDG_RUNTIME_DIR/wvkbd.ctl" &
echo 'focus on' > "$XDG_RUNTIME_DIR/wvkbd.ctl"
printf 'down\nright\nright\ntap\n' > "$XDG_RUNTIME_DIR/wvkbd.ctl"   # types "e"
```

## The rgb20sx layout (patch 0002)

The gamepad already gives Space (X), Backspace (B), Shift (Y; twice for Caps
Lock), Ctrl (L2), Alt (R2), Esc (Select), Enter (Start) and layer switching
(L1/R1), so those keys are left off the screen to keep d-pad travel short.
Every layer is 5 rows of 11 units, so the ring stays in place when R1
changes the layer. The bottom-left key also goes to the next layer.

```
Full                                  Symbols (no Shift needed)
 1  2  3  4  5  6  7  8  9  0  -       {  }  [  ]  (  )  <  >  |  \  ~
 q  w  e  r  t  y  u  i  o  p  =       `  '  "  :  ;  =  +  -  *  /  _
 a  s  d  f  g  h  j  k  l  ;  '       !  @  #  $  %  ^  &  ?  ,  .  Del
 z  x  c  v  b  n  m  ,  .  /  \       1  2  3  4  5  6  7  8  9  0  Esc
 Sym  Tab  [   space   ]  ←  ↓  ↑  →    Fn   Tab  [   space   ]  ←  ↓  ↑  →

Function
 F1   F2   F3   F4   F5   F6
 F7   F8   F9   F10  F11  F12
 Esc     Ins     Home    PgUp
 Menu    Del     End     PgDn
 Abc  Tab  [   space   ]  ←  ↓  ↑  →
```

On Full, Shift gives the usual US characters (`!@#…`, `_+:"<>?|`).
Colours follow the sway theme (Gruvbox dark): dark-grey keys, yellow focus ring and pressed key,
IBM Plex Mono SemiBold 16. The keymap is the US one from upstream's `deskintl` layout.

## Build

```sh
git clone https://github.com/jjsullivan5196/wvkbd.git
cd wvkbd
git checkout 4ae7824
git am /path/to/patches/wvkbd/*.patch      # or git apply, one at a time
make LAYOUT=rgb20sx    # needs wayland-client, xkbcommon, pango, cairo, wayland-scanner
make LAYOUT=rgb20sx install                # installs /usr/bin/wvkbd-rgb20sx
```

## Tests

Both run without Wayland, on a patched checkout:

```sh
patches/wvkbd/run-nav-test.sh    /path/to/patched/wvkbd   # 21 moves on a mock layout
patches/wvkbd/run-layout-test.sh /path/to/patched/wvkbd   # 1035 checks on the real layout
```

- `run-nav-test.sh` compiles the navigation functions from `keyboard.c`
  against small stand-ins (`test-nav.c`) and walks a 4-row layout with
  wrap-around, a padding key and wide keys.
- `run-layout-test.sh` compiles wvkbd's own `keyboard.h` with
  `config.rgb20sx.h` and `layout.rgb20sx.h`, plus wvkbd's layout-sizing,
  layer and navigation functions copied out of `keyboard.c`, against
  stand-ins for Pango, cairo and Wayland (`test-layout.c`). It checks:
  - every row fills the 720 px panel, and no key is narrower than 50 px;
  - every key types the character it shows, with and without a latched Shift;
  - the OSK-2 symbols are on Symbols, and every printable ASCII character is
    on Full or Symbols;
  - `layer next`/`prev` cycle Full → Symbols → Function and leave latched
    Ctrl/Shift alone;
  - d-pad moves, and where the ring lands after a layer switch.

## Status

The layout and navigation logic pass those tests. The full program has
**not** been compiled or run: no Wayland libraries were available where it
was written. First check on real hardware (or any sway desktop): build,
start with `--ctl`, and drive it with `echo` as above.

Still to do: offering patch 0001 upstream.
