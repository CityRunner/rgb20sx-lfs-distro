# rgb20sx-lfs-distro

A pocket Linux workstation for the **Powkiddy RGB20SX** handheld (Rockchip
RK3566, 1 GB LPDDR4, 4" 720x720 MIPI-DSI panel, RTL8723DS WiFi/BT, RK817
PMIC): sway with tabbed windows, everything driven from the gamepad, an
on-screen keyboard, and Bluetooth keyboards when you want one.

The system is **Arch Linux ARM** with our own mainline kernel, mainline
U-Boot and the desktop from this repo. The build produces one image file:
write it to a microSD card, put the card in the TF1 slot, power on, and it
logs straight into the desktop. The device boots from microSD only, so a bad
image can't brick it.

> **Status:** the build scripts and CI are written; nothing has run on the
> device yet. The first images are for bring-up: please report what you see
> (photos, or a serial log).

## Getting the image

There are two flavours:

| Flavour | What's in it |
| --- | --- |
| **minimal** (default) | The desktop and what it needs: sway, foot, menus, WiFi, Bluetooth, PipeWire, nano, htop |
| **dev** | Adds compilers (`base-devel`), git, vim, man pages and SSH |

Anything from the dev list can be added to minimal later:
`sudo pacman -S base-devel git vim man-db man-pages openssh`. Each build
writes `size-report-FLAVOUR.txt` with the largest packages and folders.

**From CI:** every push to `main` builds both on GitHub's arm64 runner
(Actions › Build image › artifacts `rgb20sx-image-minimal` and
`rgb20sx-image-dev`); tags `v*` also publish them as a Release.

**Build it yourself** on an arm64 Linux machine (Raspberry Pi 5, arm64 VM or
cloud box; x86 works too with `aarch64-linux-gnu-gcc` and `qemu-user-static`):

```sh
sudo apt install build-essential bc bison flex cpio kmod libssl-dev libgnutls28-dev \
  uuid-dev swig python3-dev python3-pyelftools python3-setuptools device-tree-compiler \
  libarchive-tools gnupg curl git unzip zstd dosfstools mtools fdisk e2fsprogs xz-utils
sudo -E scripts/build-image.sh                     # minimal; about 30 min on 4 arm64 cores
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
- WiFi: R3 › WiFi. Bluetooth: R3 › Bluetooth. Controls: see
  [`docs/requirements.md`](docs/requirements.md) (control map) or the design canvas.
- Updates: `sudo pacman -Syu` for the system. The kernel is ours, not a
  package: new kernels come with new images (copy `Image` and the DTB to
  `/boot`, or reflash).
- SSH (dev flavour) is installed but off: `sudo systemctl enable --now sshd`.

Defaults (user, password, host name, time zone, locale) are in
[`config/rgb20sx-lfs.env`](config/rgb20sx-lfs.env); override any of them
when building, e.g. `sudo -E RGB_USER=alex scripts/build-image.sh`.

## How the image is built

| Step | Script | Output |
| --- | --- | --- |
| 1 | `scripts/build-uboot.sh` | TF-A BL31 + U-Boot (`anbernic-rgxx3-rk3566_defconfig`) -> `out/u-boot-rockchip.bin` |
| 2 | `scripts/build-kernel.sh` | Mainline kernel + `config/rgb20sx.config` -> `out/kernel/` (Image, RGB20SX DTB, modules) |
| 3 | `scripts/build-desktop.sh` | padd, patched wvkbd sources, IBM Plex Mono, desktop files -> `out/desktop/` |
| 4 | `scripts/build-rootfs.sh` | Official Arch Linux ARM rootfs (signature checked) + `config/packages.txt` + `system/` + steps 2-3 -> `out/rootfs`, `out/home` |
| 5 | `scripts/make-image.sh` | MBR image: U-Boot at sector 64, FAT `/boot`, ext4 `/`, ext4 `/home` -> `out/rgb20sx-arch-*.img.xz` |

`scripts/build-image.sh` runs them in order (or from a given step).
[`.github/workflows/image.yml`](.github/workflows/image.yml) runs that, checks
every partition, tests the first-boot resize, and uploads the result.

## Layout

| Path | What it is |
| --- | --- |
| `config/rgb20sx-lfs.env` | Versions, URLs, image defaults. Every script sources it; export a value to override it. |
| `config/rgb20sx.config` | Kernel config fragment on top of `defconfig`: adds what the device needs, switches off other SoC families, PCI, ACPI, hypervisors and other hardware it lacks |
| `config/packages.txt` | Arch packages in every image; `packages-dev.txt` adds the dev flavour's, `packages-build.txt` lists build-only tools removed again |
| `system/` | Arch integration: fstab, autologin into sway, first-boot `/home` resize, iwd, zram |
| `desktop/` | sway, kanshi and foot configs, status bar, bemenu menus, helper scripts, padd (gamepad daemon), fontconfig |
| `patches/wvkbd/` | On-screen keyboard: d-pad navigation patch and the RGB20SX layout, with tests |
| `boot/extlinux.conf.in` | Boot menu: normal, previous kernel, rescue shell |
| `docs/requirements.md` | System requirements: decisions, hardware inventory, control map, numbered requirements, risks |
| `scripts/` | The build steps above, plus the LFS track's `make-sdcard.sh` and `install-to-card.sh` |
| `rootfs/etc/` | LFS track only: SysVinit-era fstab, serial getty, console settings |

## Bring-up tips

- A 3.3 V USB-serial adapter on the UART2 pads (1500000 8N1,
  `picocom -b 1500000 /dev/ttyUSB0`) shows U-Boot, the boot menu and the
  kernel log. It's the only way to see why if the screen stays black.
- The boot menu has the previous kernel and a rescue shell
  (`init=/bin/bash`), picked over serial during the 3 s countdown.
- `journalctl -b` and `$XDG_RUNTIME_DIR/sway.log` hold the logs for a
  desktop that doesn't come up; tty2 (Ctrl+Alt+F2 on a keyboard) has a login.

## The LFS track

The project started as Linux From Scratch, and that path is still here for
later: the kernel, U-Boot and desktop layers are shared, and
`scripts/make-sdcard.sh`, `scripts/install-to-card.sh`, `rootfs/etc/` and
`build-desktop.sh --install $LFS` cover an LFS system built by hand from the
arm64 edition of the book (`LFS_TGT=aarch64-lfs-linux-gnu`, no GRUB, serial
getty from `rootfs/etc/inittab.serial`).
