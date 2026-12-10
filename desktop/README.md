# RGB20SX desktop: sway + terminal programs + gamepad + on-screen keyboard

The desktop described in [`docs/requirements.md`](../docs/requirements.md):
sway, foot, kanshi, grim, iwd, BlueZ and PipeWire from Arch Linux ARM
(`config/packages.txt`); the menus are fzf in a floating terminal, and WiFi,
Bluetooth, the mixer and media are terminal programs (impala, bluetui,
wiremix, chafa drawing pictures as sixels in foot, pw-play for music); plus wvkbd with the patches and RGB20SX layout from
[`patches/wvkbd`](../patches/wvkbd) (`wvkbd-rgb20sx`, compiled in the image).

[`scripts/build-desktop.sh`](../scripts/build-desktop.sh) builds padd for the
device, downloads IBM Plex Mono (the system font, SIL OFL; pinned release,
checked by SHA-256) and stages everything below; `build-rootfs.sh` installs
it into the image: system files to their places, the per-user files into
`/etc/skel`, from where the image's user gets them.

| File | Installs to | Role |
| --- | --- | --- |
| `sway/config` | `~/.config/sway/config` | Tabbed layout, Gruvbox colours, `bindcode` table for padd, bar |
| `kanshi/config` | `~/.config/kanshi/config` | Panel-only and HDMI-only (TV mode) profiles |
| `foot/foot.ini` | `~/.config/foot/foot.ini` | Terminal: IBM Plex Mono 15 px, 80 columns (about 33 rows) |
| `fontconfig/local.conf` | `/etc/fonts/local.conf` | IBM Plex Mono as the system default (monospace, sans-serif, serif) |
| `help/controls.txt` | `/usr/share/rgb20sx/controls.txt` | The control scheme, one `[section]` per mode; shown by Help in the menu |
| `help/help.lesskey` | `/usr/share/rgb20sx/help.lesskey` | Esc leaves the Help pages in less (B or Select) |
| `shell/bashrc` | `/usr/share/rgb20sx/bashrc` | Two-line powerline-style prompt (user, folder, git branch; exit status, run time, clock), tab titles, `ls` as eza with icons, coloured man pages, fastfetch once per boot |
| `shell/user-bashrc` | `~/.bashrc` | Sources the above; your own lines go below it |
| `shell/inputrc` | `~/.inputrc` | Coloured completion lists, case-insensitive completion |
| `shell/nanorc` | `~/.config/nano/nanorc` | nano: syntax colours, line numbers, yellow bars |
| `fastfetch/config.jsonc` | `~/.config/fastfetch/config.jsonc` | Small Arch logo, short list for 80 columns |
| `mc/ini`, `mc/gruvbox.ini` | `~/.config/mc/ini`, `~/.local/share/mc/skins/` | Gruvbox skin for mc, on the terminal's own palette |
| `mc/media.ext.ini` | `~/.config/mc/mc.ext.ini` (merged) | Enter or F3 on a picture or song shows or plays it with `rgb-media` |
| `games/games` | `/usr/share/rgb20sx/games` | The image's Games menu (`Name\|command` per line): NetHack |
| `games/nethackrc` | `~/.nethackrc` | NetHack: curses interface (arrow keys move), colour |
| `bin/rgb-lib.sh` | `~/.local/bin/` | Shared helpers: talk to padd, toasts, themed fzf menu |
| `bin/rgbmenu` | `~/.local/bin/` | The menus as fzf lists: Root, Apps (editor, media, htop, wiremix, fastfetch), Games, Display (brightness, Screenshot, Reload sway), Help (pages in less), Power, window list; WiFi opens impala, Bluetooth bluetui |
| `bin/rgbmenu-open` | `~/.local/bin/` | R3: opens rgbmenu in a floating terminal (app_id `rgbmenu`), or closes it |
| `bin/rgb-media` | `~/.local/bin/` | Show or play a file in the terminal: chafa (pictures, as sixels), pw-play (music: WAV, FLAC, Ogg, Opus, MP3); no video |
| `bin/rgbstatus` | `~/.local/bin/` | swaybar status line (i3bar JSON): mode, modifiers, Bluetooth, volume, WiFi, battery and clock as Symbols Nerd Font icons |
| `bin/rgb-osk` | `~/.local/bin/` | Show / hide / toggle `wvkbd-rgb20sx` and tell padd |
| `bin/rgb-shot` | `~/.local/bin/` | Screenshot with grim |
| `bin/rgb-audio-default` | `~/.local/bin/` | Make the built-in speaker or HDMI the default output (PipeWire; ALSA fallback) |
| `bin/rgb-volume` | `~/.local/bin/` | Volume keys: change the default output (PipeWire; ALSA fallback) |
| `padd/` | `/usr/bin/padd`, `/etc/padd.conf`, `/etc/padd/games` | The gamepad daemon |

System-wide pieces (autologin, udev rules for padd, first-boot resize) are in
[`system/`](../system).

## Contract with padd

`padd` (the input daemon, in `padd/`) and these scripts share two
channels, both under `$XDG_RUNTIME_DIR`:

- **`padd.ctl`** (FIFO, padd reads). One command per line:
  `mode menu`, `mode pop`, `osk on`, `osk off`, `lock`, `unlock`.
- **`rgb20sx/`** (files, padd writes, `rgbstatus` reads):
  `mode` (PTR, KBD, MENU, GAME, LOCK), `mods` (e.g. `CTRL`),
  `btkbd` (exists while a Bluetooth keyboard is connected), `toast`;
  `volume` (`45` or `45 muted`) comes from `rgb-volume`.

padd sends window commands to sway as xkb key codes 191–202 (F13–F24),
alone or with Shift; the table is at the top of `sway/config`. In keyboard
mode it drives wvkbd's focus cursor through `$XDG_RUNTIME_DIR/wvkbd.ctl`
(see `patches/wvkbd/README.md`).

## Colours

Gruvbox dark (github.com/morhetz/gruvbox) throughout: `#1d2021` background,
`#ebdbb2` text; the selected tab or menu item is `#fbf1c7` on faded blue
`#076678`; focus and the pointer badge are yellow `#fabd2f`, warnings orange
`#fe8019`. foot uses Gruvbox's standard terminal palette. Every text and
background pair is at least 4.5:1.

## Status

Not yet run on the device. The shell scripts pass `dash -n`; `rgbstatus`
was run against fake state files to check its JSON, and the audio scripts
against sample `wpctl` output.
