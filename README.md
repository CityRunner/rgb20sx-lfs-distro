# rgb20sx-lfs-distro

Linux From Scratch for the **Powkiddy RGB20SX** handheld (Rockchip RK3566,
1 GB LPDDR4, 4" 720x720 MIPI-DSI panel, RTL8723DS WiFi/BT, RK817 PMIC).

Everything runs on mainline software: Linux 6.13+ (which carries
`rk3566-powkiddy-rgb20sx.dts`), mainline U-Boot and upstream TF-A. The one
closed piece is Rockchip's DDR init blob from `rkbin`. The device boots from
microSD only, so a bad image can't brick it.

## Layout

| Path | What it is |
| --- | --- |
| `config/rgb20sx-lfs.env` | Versions, paths, triplet, CFLAGS. Every script sources it; override any value by exporting it. |
| `config/rgb20sx.config` | Kernel config fragment applied on top of `defconfig` |
| `scripts/build-uboot.sh` | TF-A BL31 + U-Boot (`anbernic-rgxx3-rk3566_defconfig`) -> `out/u-boot-rockchip.bin` |
| `scripts/build-kernel.sh` | Kernel Image, the RGB20SX DTB and modules -> `out/kernel/`, with a check that every fragment option survived |
| `scripts/make-sdcard.sh` | MBR with fixed disk id, U-Boot at sector 64, FAT32 boot + ext4 root |
| `scripts/install-to-card.sh` | Kernel, DTB, `extlinux.conf`, modules, and optionally the finished LFS tree |
| `scripts/build-desktop.sh` | padd for the device, patched wvkbd sources, desktop files staged and installed into `$LFS` |
| `boot/extlinux.conf.in` | Boot menu: normal, previous kernel, rescue shell |
| `rootfs/etc/` | `fstab`, serial getty line, console, modprobe and udev settings for LFS chapters 9-10 |
| `docs/requirements.md` | System requirements: decisions, hardware inventory, control map, numbered requirements, risks |
| `desktop/` | sway desktop: sway and kanshi configs, status bar, bemenu menus, helper scripts, padd (gamepad daemon) |
| `patches/wvkbd/` | On-screen keyboard: d-pad navigation patch and the RGB20SX layout, with tests |

## Order of work

1. **Serial first.** Solder a 3.3 V USB-UART to the UART2 pads and open it
   at 1500000 8N1 (`picocom -b 1500000 /dev/ttyUSB0`).
2. **Boot pieces on the PC** (distro cross gcc, `aarch64-linux-gnu-`):
   ```sh
   scripts/build-uboot.sh
   scripts/build-kernel.sh
   sudo scripts/make-sdcard.sh /dev/sdX
   sudo scripts/install-to-card.sh /dev/sdX
   ```
   Boot it. With an empty root the kernel should light the panel and stop
   at "No working init found" or "unable to mount root fs". That proves the
   bootloader, DTB, display and SD driver before any LFS work.
3. **LFS chapters 2-8** on an arm64 build host (see below) into `$LFS`.
   In chapter 4.4 set `LFS_TGT=aarch64-lfs-linux-gnu` explicitly.
4. **Chapter 9-10 differences:** use `rootfs/etc/fstab`; add the line from
   `rootfs/etc/inittab.serial`; skip GRUB (chapter 8 package and 10.4);
   build the kernel with `KSRC=$LFS/sources/linux-x.y scripts/build-kernel.sh`
   or keep the one from step 2.
5. **Firmware:** copy `rtw88/rtw8723d_fw.bin` and `rtl_bt/rtl8723ds_*` from
   linux-firmware into `$LFS/lib/firmware/`.
6. **Desktop** (after the BLFS sway stack: Wayland, wlroots, sway, seatd,
   Pango, cairo, foot, bemenu, kanshi, grim, iwd, BlueZ):
   ```sh
   scripts/build-desktop.sh                           # padd, wvkbd sources, IBM Plex Mono, desktop files
   sudo scripts/build-desktop.sh --install $LFS --user NAME
   # then in the chroot:
   cd /sources/wvkbd-rgb20sx && make LAYOUT=rgb20sx && make LAYOUT=rgb20sx install
   usermod -aG input,video NAME
   fc-cache -f
   ```
   padd needs only libc, so it can be built and installed before BLFS.
7. `sudo scripts/install-to-card.sh /dev/sdX --rootfs $LFS`

## Build host

The arm64 edition of the LFS book is written for a machine that already runs
arm64 Linux. Pick one:

* a real arm64 machine (Raspberry Pi 5, an arm64 VPS, an Apple Silicon VM);
* `qemu-system-aarch64` running an arm64 distro on your x86 PC;
* an arm64 distro chroot on x86 through `qemu-user-static` + binfmt.

Emulation is several times slower than native but needs no extra hardware.
Building on the RGB20SX itself works with a swap file, but 1 GB of RAM and
in-order A55 cores make GCC alone take most of a day.

## Status

Scripts written, not yet run on hardware. Report what breaks.
