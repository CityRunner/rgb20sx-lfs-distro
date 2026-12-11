# padd: the RGB20SX gamepad daemon

padd turns the handheld's built-in controls into everything the desktop
needs: a pointer, keys, window commands for sway, on-screen keyboard
navigation, screen lock and game mode. It implements the control map in
[`docs/requirements.md`](../../docs/requirements.md) (requirements IN-*, OSK-*,
GM-*, PWR-1/2).

## How it works

```
built-in controls (evdev) → padd → "padd keyboard" + "padd pointer" (uinput) → sway → apps
                                 → $XDG_RUNTIME_DIR/wvkbd.ctl  (focus ring, layers, Shift/Ctrl/Alt, locks)
                                 → $XDG_RUNTIME_DIR/rgb20sx/   (mode, mods, btkbd for the status bar)
           padd.ctl (FIFO)      → padd   ← menus and rgb-osk say "mode menu", "osk on", "lock", …
           sway IPC (--sway)    ↔ padd   ← window focus, for automatic game mode
                                         → the mode badge (renames the workspace)
```

- It finds the built-in devices by what they can do (pad buttons, sticks, FN,
  volume, power key on the platform bus) and **grabs** them, so apps never
  see raw pad events, except in game mode, when the pad and sticks are
  released to the game. FN, volume and power stay with padd even then, so
  FN+Start always gets you out.
- Window commands go to sway as F13–F24 (alone or with Shift), bound with
  `bindcode` in [`../sway/config`](../sway/config). The table is at the top of
  `map.c`.
- The mode shows at the top left of the bar: on each change padd sends sway
  that mode's line from `~/.config/rgb20sx/theme/badges` (written by
  `rgb-theme`), which renames sway's one workspace to the mode's icon and
  colours its button.
- The shift lock (Y twice on the keyboard) outlives the keyboard: in pointer
  mode the d-pad's keys then go out with Shift, for selecting text, and Y
  ends it. Caps lock (FN+R2) also survives hiding the keyboard.
- A Bluetooth or USB keyboard is noticed through inotify: the status bar shows
  `BT KBD` and the on-screen keyboard is hidden (OSK-5).
- No libraries beyond libc and libm: plain evdev and uinput ioctls.

| File | What it is |
| --- | --- |
| `map.c` | The control map as a state machine. No I/O, fully unit-tested |
| `padd.c` | Devices, uinput, inotify, FIFOs, sway IPC, sysfs |
| `padd.h` | The interface between the two |
| `test_map.c` | 105 checks covering every mode, the FN and R2 layers, the shift lock, sticks, power, game mode |
| `padd.conf` | Settings: dead zone, pointer and scroll speed, timings |
| `games` | Windows that get game mode, by Wayland app_id or X11 class |

## Build and install

```sh
make test                                   # on any Linux machine
make CC=aarch64-linux-gnu-gcc LDFLAGS=-static   # for the device, from x86
make install DESTDIR=/path/to/rootfs        # /usr/bin/padd, /etc/padd.conf, /etc/padd/games
```

The image build does this for you (`scripts/build-desktop.sh`). The desktop
user must be in groups `input` and `video`, with
`system/etc/udev/rules.d/70-rgb20sx-padd.rules` installed; the image has
both. sway starts it (`exec padd --sway` in the sway config).

## Options

| Option | Effect |
| --- | --- |
| `--sway` | Follow window focus over sway IPC for automatic game mode |
| `--config FILE` | Settings file (default `/etc/padd.conf`) |
| `--any-bus` | Accept a pad on any bus, e.g. a USB gamepad to try padd on a PC |
| `--dry-run` | Don't grab or inject anything; log every action (implies `-v`) |
| `-v` | Log to stderr |

`kill -HUP` reloads the settings and the games list.

## Testing done

- `make test`: 91 checks pass, also under AddressSanitizer and UBSan.
- `--dry-run` against a fake sway IPC socket: focus events switch game mode
  on and off, a 100 KB event is skipped safely, and every control-FIFO
  command updates the mode and the status files.
- CI builds it natively on arm64 (static, checked to be AArch64) for every
  image.
- **Not yet run on the device** or with real input devices.

## Known limits

- The green LED blinks at the kernel's default rate while locked: the timer
  trigger's delay files are root-only.
- Brightness changes are not saved across reboots yet (UI-4 asks for it).
- While locked, padd only listens to the built-in controls and external
  keyboards; a Bluetooth mouse would still move the (invisible) pointer.
