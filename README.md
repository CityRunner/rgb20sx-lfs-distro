# rgb20sx-lfs-distro

A pocket Linux workstation for the **Powkiddy RGB20SX** handheld (Rockchip
RK3566, 1 GB LPDDR4, 4" 720x720 MIPI-DSI panel, RTL8723DS WiFi/BT, RK817
PMIC): sway with tabbed windows, everything driven from the gamepad, an
on-screen keyboard, and Bluetooth keyboards when you want one.

The system is **Arch Linux ARM** with our own mainline kernel, mainline
U-Boot, a Mali-only Mesa and the desktop from this repo. The build produces
one image file: write it to a microSD card, put the card in the TF1 slot,
power on, and it logs straight into the desktop. The device boots from
microSD only, so a bad image can't brick it.

(The repository's name is historical: the project started as Linux From
Scratch and moved to Arch Linux ARM.)

> **Status:** every image is built and checked in CI; nothing has run on the
> device yet. The first images are for bring-up: please report what you see
> (photos, or a serial log).

## Getting the image

There are two flavours:

| Flavour | What's in it | Download |
| --- | --- | --- |
| **minimal** (default) | The desktop and what it needs: sway, foot, fzf menus, impala, bluetui, wiremix, PipeWire, yazi, eza, chafa, nano, htop, fastfetch, NetHack, frotz with Zork I–III, ssh, 7-Zip | measured in CI |
| **dev** | Adds compilers (`base-devel`), gdb, git, vim and man pages | about 320 MB |

Anything from the dev list can be added to minimal later:
`sudo pacman -S base-devel gdb git vim man-db man-pages`.

What the images leave out, through `NoExtract` lines in `/etc/pacman.conf`
(so updates leave them out too):

- Both: documentation, translations other than English, and firmware other
  than the RTL8723DS WiFi's (`rtw88/rtw8723d_fw.bin`) and `regulatory.db`.
  A USB WiFi stick would need its firmware back.
- Minimal: man pages, GObject introspection data, static libraries, hardware
  ID lists other than the monitors', iconv modules other than Unicode's
  and the common Western encodings, locale sources other than the configured
  locale's, and binutils' files (pacman needs the package; nothing in
  minimal runs it). To build software on minimal, delete binutils'
  `NoExtract` lines, then `sudo pacman -S binutils base-devel`.

**From CI:** every push to `main` builds both on GitHub's arm64 runner
(Actions › Build image › artifacts `rgb20sx-image-minimal` and
`rgb20sx-image-dev`); tags `v*` also publish them as a Release.

**Build it yourself** on an arm64 Linux machine (Raspberry Pi 5, arm64 VM or
cloud box; x86 works too with `aarch64-linux-gnu-gcc` and `qemu-user-static`):

```sh
sudo apt install build-essential bc bison flex cpio kmod libssl-dev libgnutls28-dev \
  uuid-dev swig python3-dev python3-pyelftools python3-setuptools device-tree-compiler \
  libarchive-tools gnupg curl git unzip zstd dosfstools mtools fdisk e2fsprogs xz-utils
sudo -E scripts/build-image.sh                     # minimal; about 20 min on 4 arm64 cores
sudo -E RGB_FLAVOUR=dev scripts/build-image.sh     # dev
```

**Write it** with balenaEtcher or Raspberry Pi Imager (they take the
`.img.xz` directly), or:

```sh
xz -dc out/rgb20sx-arch-minimal-*.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

## First boot

- It logs in as **`rgb`** on its own and starts sway. The password is
  **`rgb20sx`** (needed for `sudo`); change it with `passwd`.
- `/home` grows to fill the card on the first boot.
- R3 opens the menu. WiFi › and Bluetooth › switch the radios off and on
  and open impala and bluetui; L3 shows the on-screen keyboard for
  passwords. Controls: R3 › Help, or the control map in
  [`docs/requirements.md`](docs/requirements.md).
- Colours: R3 › System › Themes (Gruvbox, Catppuccin, Tokyo Night, Dracula,
  Game Boy, CGA, Black & White), or `rgb-theme NAME`. Sounds: R3 › System ›
  Sounds off / on.
- Games: R3 › Games: NetHack, Tetris, Sudoku, 2048 and Zork I–III.
- Pictures and music in the terminal: `rgb-media FILE` (no video), or
  Enter on the file in yazi (Menu › Apps › Media opens yazi in `~/media`;
  samples to try are in `~/media/samples`).
- Updates: `sudo pacman -Syu` for packages. The kernel is ours, not a
  package: a new kernel comes with a new image. **Writing a new image
  replaces the whole card, `/home` included**; copy your files off first.
- SSH: `ssh` and `scp` work; the server is installed but off:
  `sudo systemctl enable --now sshd`.

Defaults (user, password, host name, time zone, locale, flavour) are in
[`config/rgb20sx.env`](config/rgb20sx.env); override any of them when
building, e.g. `sudo -E RGB_USER=alex scripts/build-image.sh`.

## How the image is built

| Step | Script | Output |
| --- | --- | --- |
| 1 | `scripts/build-uboot.sh` | Rockchip DDR blob and BL31 + U-Boot (`anbernic-rgxx3-rk3566_defconfig`) -> `out/u-boot-rockchip.bin` |
| 2 | `scripts/build-kernel.sh` | Mainline kernel + `config/rgb20sx.config` -> `out/kernel/` (Image, RGB20SX DTB, modules) |
| 3 | `scripts/build-desktop.sh` | padd, patched wvkbd sources, IBM Plex Mono, desktop files -> `out/desktop/` |
| 4 | `scripts/build-rootfs.sh` | Official Arch Linux ARM rootfs (signature checked) + packages + Mali-only Mesa + `system/` + steps 2-3 -> `out/rootfs`, `out/home`, size report |
| 5 | `scripts/make-image.sh` | MBR image: U-Boot at sector 64, FAT `/boot`, ext4 `/`, ext4 `/home` -> `out/rgb20sx-arch-FLAVOUR-DATE.img.xz` |

`scripts/build-image.sh` runs them in order (or from a given step).
[`.github/workflows/image.yml`](.github/workflows/image.yml) runs that for
both flavours, checks every partition, tests the first-boot resize, and
uploads the images with their size reports.

## Layout

| Path | What it is |
| --- | --- |
| `config/rgb20sx.env` | Image defaults, versions, URLs and checksums. Every script sources it; export a value to override it. |
| `config/rgb20sx.config` | Kernel config fragment on top of `defconfig`: adds what the device needs, switches off other SoC families, PCI, ACPI, hypervisors, Ethernet, NFC, other WiFi chips and other hardware it lacks |
| `config/packages*.txt` | Arch packages: `packages.txt` in every image, `packages-dev.txt` for dev, `packages-build.txt` and `packages-mesa-build.txt` only while building |
| `pkg/mesa-panfrost/` | PKGBUILD for Mesa with only the Mali (Panfrost) driver, no LLVM at run time |
| `pkg/chafa-slim/` | PKGBUILD for chafa with only the PNG, JPEG, GIF and WebP loaders (no SVG, AVIF, HEIF, JPEG XL or TIFF libraries) |
| `pkg/nethack-curses/` | PKGBUILD for NetHack 3.6.7 with its curses interface (Arch's has tty only, where the d-pad doesn't move you); keeps the theme's colours |
| `system/` | System files: fstab, autologin into sway, first-boot `/home` resize, udev rules for padd, iwd, zram, journal size |
| `desktop/` | sway, kanshi, foot and yazi configs, status bar, fzf menus, media player wrapper, helper scripts, padd (gamepad daemon), fontconfig |
| `patches/wvkbd/` | On-screen keyboard: d-pad navigation patch and the RGB20SX layout, with tests |
| `boot/extlinux.conf.in` | Boot menu: normal, previous kernel, rescue shell |
| `docs/requirements.md` | Requirements: decisions, hardware, control map, numbered requirements with status, risks |
| `scripts/` | The build steps above |

## Bring-up tips

- A 3.3 V USB-serial adapter on the UART2 pads (1500000 8N1,
  `picocom -b 1500000 /dev/ttyUSB0`) shows U-Boot, the boot menu and the
  kernel log, then gives a login. It's the only way to see why if the
  screen stays black.
- The boot menu has the previous kernel and a rescue shell
  (`init=/bin/bash`), picked over serial during the 3 s countdown.
- `journalctl -b` and `$XDG_RUNTIME_DIR/sway.log` hold the logs for a
  desktop that doesn't come up; tty2 (Ctrl+Alt+F2 on a keyboard) has a login.
  If sway fails, tty1 shows the end of its log instead of retrying.
  The on-screen keyboard logs to `$XDG_RUNTIME_DIR/rgb20sx/wvkbd.log`; if it
  can't start, the bar says why.
- If a stick axis runs the wrong way, flip it with `invert_lx`, `invert_ly`,
  `invert_rx` or `invert_ry` in `/etc/padd.conf`, then `pkill -HUP padd`.
- `panfrost ... failed to get clock 0: -517` and `arm-scmi ... probe error`
  mean the BL31 doesn't serve SCMI clocks: build with the default
  `BL31_SOURCE=rkbin`. Without a GPU, sway falls back to software drawing.
- If WiFi drops after the device idles, try the switch in
  `/etc/modprobe.d/rgb20sx.conf`.
