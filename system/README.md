# system/: Arch Linux ARM integration files

Copied over the Arch rootfs by `scripts/build-rootfs.sh`, at the same paths.
Files ending in `.in` are templates; the script fills `@NAME@` placeholders
from `config/rgb20sx.env` and drops the suffix.

| File | Role |
| --- | --- |
| `etc/fstab.in` | Root, `/boot` (FAT) and `/home` by PARTUUID (fixed disk id) |
| `etc/systemd/system/getty@tty1.service.d/autologin.conf.in` | Log the user in on tty1 without a password prompt |
| `etc/profile.d/rgb20sx-sway.sh` | Start sway on tty1 after autologin |
| `etc/systemd/system/rgb20sx-grow-home.service` | First boot: grow `/home` to fill the card |
| `usr/lib/rgb20sx/grow-home` | The resize itself (sfdisk, e2fsck, resize2fs) |
| `etc/iwd/main.conf` | iwd does DHCP itself and hands DNS to systemd-resolved |
| `etc/sudoers.d/10-wheel` | Group `wheel` may use sudo (with the user's password) |
| `etc/systemd/journald.conf.d/rgb20sx.conf` | Journal capped at 32 MB on disk, 8 MB in RAM |
| `etc/systemd/zram-generator.conf` | Compressed swap in RAM: half of the 1 GB, zstd |
| `etc/sysctl.d/90-rgb20sx.conf` | Swap settings that suit zram |
| `etc/udev/rules.d/70-rgb20sx-padd.rules` | padd as the desktop user: `/dev/uinput` for group `input`; brightness and green LED for group `video` |
| `etc/modprobe.d/rgb20sx.conf` | WiFi power-save switch to try if the RTL8723DS drops off after idling (commented out) |
