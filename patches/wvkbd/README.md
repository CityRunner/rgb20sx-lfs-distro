# wvkbd: d-pad navigation and the RGB20SX layout

wvkbd is built for touchscreens; the RGB20SX has none. Five patches make it
work from the gamepad:

| Patch | What it does | Requirement |
| --- | --- | --- |
| `0001-Add-d-pad-navigation-through-a-control-FIFO-ctl.patch` | A focus ring that an outside program (padd) moves over the keys, and a way to press the focused key | OSK-1 |
| `0002-Add-rgb20sx-layout-for-gamepad-driven-handhelds.patch` | The `rgb20sx` layout: letters, programmer symbols with a numpad, F-keys, in the desktop's colours | OSK-2 |
| `0003-Add-fg-num-and-text-num-for-a-third-colour-scheme.patch` | `--fg-num` and `--text-num` colour a layout's third scheme (the numpad), so the theme reaches it | UI-5 |
| `0004-Add-a-shift-lock-and-modifier-commands-while-hidden.patch` | `shiftlock on\|off` (Shift stays on after each key), and `mod …` commands that also work while hidden (caps lock from FN+R2) | OSK-3 |
| `0005-rgb20sx-layout-two-keys-per-layer-instead-of-Tab.patch` | The bottom row's 2-unit Tab becomes two keys per layer: `~ '`, `, ?`, `^C ^D` (Tab is FN+L2 on the gamepad) | OSK-2 |

- **Base:** upstream wvkbd at commit `4ae7824` (Nov 2026); all five apply cleanly, in order, with `git am` or `git apply`.
- **Size:** about 320 lines of C for 0001 (`keyboard.c`, `keyboard.h`, `main.c`); 0002 only adds three layout files; 0003 is 34 lines in `main.c`. No new dependencies.

## Control FIFO (patch 0001)

Start wvkbd with `--ctl PATH`. It creates the FIFO if needed and reads one
command per line:

| Command | Effect |
| --- | --- |
| `up`, `down`, `left`, `right` | Move the focus ring. Left/right stay in the row and wrap; up/down go to the nearest key in the next row and wrap top ↔ bottom |
| `press`, `release` | Press / release the focused key (hold = key repeat) |
| `tap` | Press and release |
| `layer next`, `layer prev` | Switch layer (R1 / L1). Latched modifiers are left alone, unlike wvkbd's own layer key, which reads Shift as "back" and Ctrl as "first layer" |
| `mod shift`, `mod caps`, `mod ctrl`, `mod alt` | Latch or unlatch a modifier without a key on screen (Y, L2, R2; caps: FN+R2). Works while hidden too (patch 0004) |
| `shiftlock on`, `shiftlock off` | Keep Shift on after each key, or end that (Y twice / once more; patch 0004). Works while hidden |
| `focus on`, `focus off` | Show or hide the focus ring |
| `show`, `hide` | Same as SIGUSR2 / SIGUSR1 |

Movement and presses are ignored while the keyboard is hidden; modifier
commands are not (they are drawn when it is shown). After a layer
switch the ring stays on the key nearest to where it was.

Example by hand:

```sh
wvkbd-rgb20sx --ctl "$XDG_RUNTIME_DIR/wvkbd.ctl" &
echo 'focus on' > "$XDG_RUNTIME_DIR/wvkbd.ctl"
printf 'down\nright\nright\ntap\n' > "$XDG_RUNTIME_DIR/wvkbd.ctl"   # types "e"
```

## The rgb20sx layout (patch 0002)

The gamepad already gives Space (X), Backspace (B), Shift (Y; twice for a
shift lock), Ctrl (L2), Alt (R2), Esc (Select), Enter (Start), Tab (FN+L2),
Caps Lock (FN+R2) and layer switching (L1/R1), so those keys are left off
the screen to keep d-pad travel short.
Every layer is 5 rows of 10 units (72 px keys), so the ring stays in place
when R1 changes the layer. The bottom-left key also goes to the next layer.

```
Full                              Symbols, "123" (no Shift needed)
 1  2  3  4  5  6  7  8  9  0      '  "  `  .  (  ) | 7  8  9  0
 q  w  e  r  t  y  u  i  o  p      ~  $  &  |  [  ] | 4  5  6  -
 a  s  d  f  g  h  j  k  l  -      !  #  @  _  {  } | 1  2  3  +
 z  x  c  v  b  n  m  ,  .  /      :  ;  %  ^  <  > | \  /  *  =
 123   ~  '  space   ←  ↓  ↑  →    Fn    ,  ?  space   ←  ↓  ↑  →

Function
 F1   F2   F3   F4   F5   F6
 F7   F8   F9   F10  F11  F12
 Esc     Ins     Home    PgUp
 Menu    Del     End     PgDn
 Abc   ^C ^D space   ←  ↓  ↑  →
```

The bottom row is the layer key (2 units), two keys of the layer's own
(patch 0005: `~` and `'` on Full for home paths and quoting; `,` and `?` on
Symbols, its only comma, next to the numpad; `^C` and `^D` on Function),
Space (2 units), then the arrows. On Symbols, the four symbol groups (quotes and the dot; shell;
other marks; punctuation, percent, power) come first, then the bracket
pairs one above the other, then the numpad in a lighter shade (its own
colour scheme, set by `--fg-num` and `--text-num`, patch 0003).

On Full, Shift gives the usual US characters (`!@#…`, `_<>?`); `=`, `;`,
`'`, `\` and the other symbols are on Symbols.
Colours follow the desktop theme (Gruvbox by default; `rgb-osk` passes the
current one): dark-grey keys, a lighter numpad, the accent colour for the
focus ring and pressed key, IBM Plex Mono SemiBold 16. The keymap is the
US one from upstream's `deskintl` layout.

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

All run without Wayland, on a patched checkout:

```sh
patches/wvkbd/run-nav-test.sh    /path/to/patched/wvkbd   # 21 moves on a mock layout
patches/wvkbd/run-layout-test.sh /path/to/patched/wvkbd   # 1066 checks on the real layout
patches/wvkbd/run-mod-test.sh    /path/to/patched/wvkbd   # the shift lock (patch 0004)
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
  - the OSK-2 symbols and the digits are on Symbols, and every printable
    ASCII character is on Full or Symbols;
  - the numpad reads 7890 / 456- / 123+ / \ / * = in the right four columns,
    in the third scheme, with the bracket pairs just left of it;
  - `layer next`/`prev` cycle Full → Symbols → Function and leave latched
    Ctrl/Shift alone;
  - the bottom row's two keys per layer, and no Tab key left;
  - d-pad moves, and where the ring lands after a layer switch.
- `run-mod-test.sh` compiles `kbd_set_mod` and `kbd_shift_lock` against
  stand-ins (`test-mods.c`): a latched Shift ends after one key, a locked
  one stays until unlocked, and setting a modifier twice sends it once.

## Status

The layout and navigation logic pass those tests, and the image build
compiles the full program and starts it in a headless sway (the smoke test).

Still to do: offering patch 0001 upstream.
