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
| `sway/config` | `~/.config/sway/config` | Tabbed layout, the theme's colours (`$th_*`), `bindcode` table for padd, bar |
| `kanshi/config` | `~/.config/kanshi/config` | Panel-only and HDMI-only (TV mode) profiles |
| `foot/foot.ini` | `~/.config/foot/foot.ini` | Terminal: IBM Plex Mono 15 px, 80 columns (about 33 rows); colours from the theme |
| `themes/*.theme` | `/usr/share/rgb20sx/themes/` | Colour themes: Gruvbox, Catppuccin Mocha, Tokyo Night, Dracula, Game Boy, CGA, Black & White (see [`themes/README.md`](themes/README.md)) |
| `sounds/*.wav` | `/usr/share/rgb20sx/sounds/` | Interface sounds (CC0) made by `make-sounds.py`: startup, menu-open, menu-close, osk-open, osk-close, key, click (see [`sounds/README.md`](sounds/README.md)) |
| `fontconfig/local.conf` | `/etc/fonts/local.conf` | IBM Plex Mono as the system default (monospace, sans-serif, serif) |
| `wireplumber/60-rgb20sx.conf` | `/etc/wireplumber/wireplumber.conf.d/` | Output priorities by node name (Bluetooth, then the speaker, then HDMI: PipeWire calls both ALSA cards "Built-in Audio"); new outputs start at 60 % |
| `tests/test-audio-default.sh` | (build only) | `rgb-audio-default` against a fake `wpctl` shaped like the device's; run by `scripts/build-desktop.sh` |
| `help/controls.txt` | `/usr/share/rgb20sx/controls.txt` | The control scheme, one `[section]` per mode; shown by Help in the menu |
| `help/help.lesskey` | `/usr/share/rgb20sx/help.lesskey` | Esc leaves the Help pages in less (B or Select) |
| `shell/bashrc` | `/usr/share/rgb20sx/bashrc` | Two-line powerline-style prompt (user, folder, git branch; exit status, run time, clock), tab titles, `ls` as eza with icons, coloured man pages, fastfetch once per boot |
| `shell/user-bashrc` | `~/.bashrc` | Sources the above; your own lines go below it |
| `shell/inputrc` | `~/.inputrc` | Coloured completion lists, case-insensitive completion |
| `shell/nanorc` | `~/.config/nano/nanorc` | nano: syntax colours, line numbers, yellow bars |
| `fastfetch/config.jsonc` | `~/.config/fastfetch/config.jsonc` | Small Arch logo, short list for 80 columns |
| `yazi/yazi.toml` | `~/.config/yazi/yazi.toml` | yazi, the file manager: column widths, Enter on a picture or song shows or plays it with `rgb-media`. Its colours, `~/.config/yazi/theme.toml`, come from `rgb-theme` |
| `if/` | `/usr/share/rgb20sx/if/` | Interactive fiction for frotz: Zork I–III (MIT, see [`if/README.md`](if/README.md)) and the `stories` index; saves and your own story files go in `~/games/if` |
| `bin/rgb-if` | `~/.local/bin/` | Plays a story file in frotz from `~/games/if` (Menu › Games › Interactive fiction) |
| `samples/` | `~/media/samples/` | Pictures (JPEG, PNG, GIF, WebP) and music (FLAC, Ogg, Opus, MP3, WAV) made by `make-samples.py`, to try the media support |
| `games/games` | `/usr/share/rgb20sx/games` | The image's Games menu (`Name\|command` per line): NetHack, Tetris ([`pkg/vitetris`](../pkg/vitetris)), Sudoku ([`pkg/nudoku`](../pkg/nudoku)), 2048 ([`pkg/2048-c`](../pkg/2048-c)) |
| `games/nethackrc` | `~/.nethackrc` | NetHack: curses interface (arrow keys move), colour. The game is our build, [`pkg/nethack-curses`](../pkg/nethack-curses) |
| `bin/rgb-lib.sh` | `~/.local/bin/` | Shared helpers: talk to padd, toasts, the theme's colours, radio state, themed fzf menu |
| `bin/rgb-theme` | `~/.local/bin/` | Switch the colour theme: writes `~/.config/rgb20sx/theme/`, reloads sway, recolours open terminals, restarts the keyboard |
| `bin/rgbmenu` | `~/.local/bin/` | The menus as fzf lists: Root, Apps (Files, editor, htop, wiremix, fastfetch), Games, WiFi and Bluetooth (Turn on / Turn off with rfkill; impala, bluetui), System (Themes, Turn sounds off/on, Screenshot, Reload sway), Help (pages in less), Power, window list. Each line has a Symbols Nerd Font icon; the window shrinks to fit the list |
| `bin/rgbmenu-open` | `~/.local/bin/` | R3: opens rgbmenu in a floating terminal (app_id `rgbmenu`, title "menu"), closes it, or brings back a hidden one |
| `bin/rgb-term` | `~/.local/bin/` | Opens a terminal: a `footclient` window of the one `foot --server` started by sway (faster to open, less memory), in the current theme's colours; plain `foot` if the server is not running |
| `bin/rgb-sound` | `~/.local/bin/` | `rgb-sound NAME` plays an interface sound unless sounds are off; `rgb-sound on\|off\|status` (Menu › System) |
| `bin/rgb-media` | `~/.local/bin/` | Show or play a file in the terminal: chafa (pictures, as sixels), pw-play (music: WAV, FLAC, Ogg, Opus, MP3); no video |
| `bin/rgbstatus` | `~/.local/bin/` | swaybar status line (i3bar JSON): modifiers, Bluetooth, volume, WiFi (rfkill, link state, signal from iw), battery and clock as Symbols Nerd Font icons. Pure bash: the once-a-second loop starts no programs (`iw` and `wpctl` run every 10 s) |
| `bin/rgb-osk` | `~/.local/bin/` | Show / hide / toggle / restart `wvkbd-rgb20sx` (in the theme's colours) and tell padd |
| `bin/rgb-shot` | `~/.local/bin/` | Screenshot with grim |
| `bin/rgb-audio-default` | `~/.local/bin/` | Called by kanshi: `hdmi` makes HDMI the default output, `internal` clears the chosen default so the priorities decide; outputs are found by node name (PipeWire; ALSA fallback) |
| `bin/rgb-volume` | `~/.local/bin/` | Volume keys: change the default output (PipeWire; ALSA fallback) |
| `padd/` | `/usr/bin/padd`, `/etc/padd.conf`, `/etc/padd/games` | The gamepad daemon |

System-wide pieces (autologin, udev rules for padd and rfkill, first-boot resize) are in
[`system/`](../system).

## Contract with padd

`padd` (the input daemon, in `padd/`) and these scripts share two
channels, both under `$XDG_RUNTIME_DIR`:

- **`padd.ctl`** (FIFO, padd reads). One command per line:
  `mode menu`, `mode pop`, `osk on`, `osk off`, `osk restart` (a new
  wvkbd: padd gives it the caps and shift locks again), `lock`, `unlock`.
  rgbmenu sends `mode pop` from an exit trap, so the gamepad leaves menu
  mode however the menu ends; in menu mode R3 still sends F13 to sway, so
  `rgbmenu-open` can close or bring back the menu.
- **`rgb20sx/`** (files, padd writes, `rgbstatus` reads):
  `mode` (PTR, KBD, MENU, GAME, LOCK), `mods` (e.g. `CTRL`, `SHIFT LOCK CAPS`),
  `btkbd` (exists while a Bluetooth keyboard is connected), `toast`;
  `volume` (`45` or `45 muted`) comes from `rgb-volume`.

padd sends window commands to sway as xkb key codes 191–202 (F13–F24),
alone or with Shift; the table is at the top of `sway/config`. It also
shows its mode at the top left of the bar: on each change it sends sway
that mode's line from `~/.config/rgb20sx/theme/badges` (written by
`rgb-theme`), which renames sway's one workspace to the mode's icon and
colours its button. In keyboard
mode it drives wvkbd's focus cursor through `$XDG_RUNTIME_DIR/wvkbd.ctl`
(see `patches/wvkbd/README.md`).

## Colours

From the theme: Gruvbox (the default), Catppuccin Mocha, Tokyo Night,
Dracula, Game Boy, CGA or Black & White, switched in Menu › System › Themes
or with `rgb-theme NAME`. One palette file per theme
names every colour the desktop draws; see [`themes/README.md`](themes/README.md).
Text and background pairs are at least 4.5:1, apart from dimmed icons,
inactive tab text and the prompt's ✖ (3.4:1 or more; Game Boy's dimmed
text 2.7:1, the price of four greens). Nord was dropped; a saved Nord
choice falls back to Gruvbox.

## Status

Not yet run on the device. The shell scripts pass `dash -n`; `rgbstatus`
was run against fake state files to check its JSON, and the audio scripts
against sample `wpctl` output.
