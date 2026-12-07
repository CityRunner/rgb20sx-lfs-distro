# RGB20SX LFS system requirements

The system is a pocket terminal, dev box and native-games machine: sway on
Wayland, SysVinit, ALSA + bluez-alsa, iwd, updated by reflashing with `/home`
kept. Every physical button has a job. In the "Set by" column, *Owner* marks
decisions the project owner made and *Proposed* marks defaults picked during
design that are open to change.

## Decisions at a glance

| Area | Decision | Set by |
| --- | --- | --- |
| Purpose | Terminal / dev box, native Linux games, media; stays open for experiments | Owner |
| Compositor | sway 1.12 (Wayland, tiling), tabbed layout by default; replaces ctwm | Owner |
| Session | seatd, no X server; Xwayland only for X11-only programs | Proposed |
| Init | SysVinit (LFS default) + D-Bus system bus for iwd and BlueZ | Proposed |
| Boot time | Under 100 s from power button to usable desktop | Owner |
| L3 / R3 (stick clicks) | L3 = on-screen keyboard, R3 = root menu | Owner |
| Select / Start | Esc / Enter | Owner |
| Stick sampling | 10 ms (device-tree overlay; stock is 60 ms) | Owner |
| On-screen keyboard | wvkbd, patched for d-pad navigation; English (US) + programmer symbols layer | Owner (layouts), Proposed (wvkbd) |
| Menus | bemenu driven by shell scripts, in the style of Sxmo | Proposed |
| Terminal | foot | Proposed |
| Status bar | swaybar fed by a small `rgbstatus` script | Proposed |
| Game mode | Automatic from sway focus events, FN+Start overrides | Owner |
| Bluetooth | Keyboard and headphones/speakers (A2DP) | Owner |
| Audio | ALSA + bluez-alsa, no sound server | Owner |
| WiFi | iwd with an SSID picker in bemenu | Owner |
| Power, short press | Lock session and screen off; any button wakes, no secret | Owner |
| Power, long press | Power menu (reboot, shut down) | Proposed |
| Device-mode USB-C | Serial console gadget | Owner |
| HDMI | TV mode: HDMI only while connected, panel off (kanshi profiles) | Owner (kanshi: Proposed) |
| Updates | Reflash the whole image | Owner |
| User data | Separate `/home` partition the flash script never touches | Owner |
| Extra runtimes | None beyond LFS (C, C++, Perl, Python 3) | Owner |
| Battery | At least 2 h of mixed terminal use and light gaming | Owner |
| LEDs | Red = charging (kernel trigger); green = on, slow blink while locked | Proposed |
| Media | mpv + FFmpeg, software decode, ALSA output | Proposed |

## Hardware inventory

The mainline device tree (`rk3566-powkiddy-rgb20sx.dts` on top of
`rk3566-powkiddy-rk2023.dtsi`) exposes 22 inputs, two LEDs, sound, HDMI, two
USB controllers and the RTL8723DS radios. The reset button is hard-wired and
invisible to software.

| Input | Linux code | Source |
| --- | --- | --- |
| A, B, X, Y | `BTN_EAST`, `BTN_SOUTH`, `BTN_NORTH`, `BTN_WEST` | gpio-keys |
| D-pad | `BTN_DPAD_UP/DOWN/LEFT/RIGHT` | gpio-keys |
| L1, L2, R1, R2 | `BTN_TL`, `BTN_TL2`, `BTN_TR`, `BTN_TR2` (digital, not analog) | gpio-keys |
| Select, Start | `BTN_SELECT`, `BTN_START` | gpio-keys |
| L3, R3 (stick clicks) | `BTN_THUMBL`, `BTN_THUMBR` | gpio-keys |
| Left stick | `ABS_X`, `ABS_Y` | adc-joystick via ADC mux, 60 ms poll, flat 32 |
| Right stick | `ABS_RX`, `ABS_RY` | adc-joystick via ADC mux |
| FN | `BTN_MODE` | adc-keys, SARADC channel 0 |
| Volume + / − | `KEY_VOLUMEUP`, `KEY_VOLUMEDOWN` | gpio-keys, autorepeat on |
| Power | `KEY_POWER` | RK817 power key |

| Function | What the device tree says | Consequence |
| --- | --- | --- |
| Display | 720x720 ST7703 panel on DSI0, PWM backlight | Brightness via `/sys/class/backlight` |
| HDMI | Mini-HDMI connector on VOP0, HDMI audio enabled | TV mode is possible without patches |
| Audio | RK817 codec, speaker and headphones switched in hardware; no microphone on the jack | No jack-detect logic needed; no voice input |
| LEDs | Green (status, PWM) and red (charging, PWM); a third LED lights on 5 V input with no software control | Two software LEDs |
| Vibration | None | No rumble in games |
| USB | One controller fixed in device mode, one host controller with USB 3 PHY | Gadget port and host port are separate connectors |
| WiFi | RTL8723DS on SDIO, always powered | rtw88 driver + firmware |
| Bluetooth | RTL8723DS on UART1 with RTS/CTS | `hci_uart` H5 + firmware |
| Battery | RK817 fuel gauge and charger; 5000 mAh set by the RGB20SX tree | Capacity and charge state in `/sys/class/power_supply` |

## Compositor: sway

sway 1.12 (May 2026) is the base. Its tabbed layout gives each app the whole
720x720 screen, so the sticks never have to move or resize windows. Sxmo, a
mobile interface for Linux phones, already runs sway with menus and an
on-screen keyboard driven by three hardware buttons. labwc (stacking,
Openbox-style) stays the fallback if tiling turns out wrong; both use wlroots,
so the other components carry over.

| Role | Component | Notes |
| --- | --- | --- |
| Compositor | sway 1.12 on wlroots | `workspace_layout tabbed`, IBM Plex Mono SemiBold 12 pt for tab titles, no gaps |
| Seat | seatd | Gives sway the display and input without systemd or elogind |
| Bindings | `bindcode` 191–202 (F13–F24 sent by `padd`) | Key codes, not keysyms, so xkb can't remap them |
| Status bar | swaybar + `rgbstatus` (POSIX shell, i3bar JSON) | Mode badge, WiFi, Bluetooth, battery, clock, short toasts |
| Menus | bemenu, vertical list, 44 px rows | Root, Apps, WiFi, Bluetooth, Display, Power menus as shell scripts |
| On-screen keyboard | wvkbd on layer-shell | Its exclusive zone makes sway shrink tiled windows automatically |
| Terminal | foot | Wayland-native, small; 12x24 cells (60 x 26 characters) |
| HDMI | kanshi | Profiles switch between panel-only and HDMI-only |
| Screenshots | grim | FN+Select |
| X11 programs | Xwayland, started on demand | Optional; not needed by anything in the base set |
| Games | SDL2 with its Wayland backend | Full-screen windows; sway inhibits idle while they are focused |

## Control map

All 20 buttons and both sticks are used. `padd` owns the mapping and the top
bar always shows the active mode. R2 held in pointer mode is a terminal layer,
and FN held is a window layer in every mode but Game.

| Control | Pointer (PTR, default) | Keyboard (KBD, OSK shown) | Menu (bemenu open) | Game (GAME) |
| --- | --- | --- | --- | --- |
| D-pad | Arrow keys; R2+D-pad = PgUp / PgDn / Home / End | Move key focus | Up/down items, right opens submenu, left goes back | Raw |
| Left stick | Pointer, accelerated | Pointer | Pointer | Raw |
| Right stick | Scroll, both axes | Scroll | — | Raw |
| A | Left click, hold to drag; R2+A = Ctrl+C | Type focused key | Activate item | Raw |
| B | Right click; R2+B = Ctrl+D | Backspace | Close menu level | Raw |
| X | Middle click (paste); R2+X = Ctrl+Z | Space | — | Raw |
| Y | Tab; R2+Y = Ctrl+L | Shift; twice = caps lock | — | Raw |
| L1 / R1 | Previous / next tab | Previous / next layer (abc, symbols, F-keys) | — | Raw |
| L2 | Hold: precise pointer, ¼ speed | Ctrl, sticky | — | Raw |
| R2 | Hold: terminal layer (above) | Alt, sticky | — | Raw |
| L3 | Show on-screen keyboard | Hide on-screen keyboard | — | Raw |
| R3 | Open root menu | Open root menu | Close menu | Raw |
| Select | Esc | Esc | Esc | Raw |
| Start | Enter | Enter | Enter | Raw |
| Volume + / − | Volume step; holding repeats | Same | Same | Same |
| Power | Short: lock + screen off, any button wakes. Long: power menu | Same | Same | Same |

FN layer (hold FN; works in Pointer, Keyboard and Menu modes):

| Combo | Action |
| --- | --- |
| FN + A / B | Toggle tabbed / split layout; close window |
| FN + X / Y | Send window to the scratchpad (hide), show it again; toggle full screen |
| FN + L2 / R2 | Toggle floating; resize mode (d-pad resizes, A finishes) |
| FN + L1 / R1 | Previous / next workspace |
| FN + D-pad | Move window in that direction (split layouts) |
| FN + Volume + / − | Brightness up / down |
| FN + R3 | Window list in bemenu |
| FN + L3 | Force the on-screen keyboard while a Bluetooth keyboard is connected |
| FN + Select | Screenshot to `~/shots/` (grim) |
| FN + Start | Enter game mode; in Game mode, the only way out |

## Functional requirements

Each requirement has an ID so issues and commits can refer to it.

**System and boot**

- **SYS-1** LFS on arm64 with SysVinit bootscripts; D-Bus system bus starts before iwd and BlueZ.
- **SYS-2** Boots from microSD via mainline U-Boot and `extlinux.conf`; no initramfs.
- **SYS-3** Auto-login of the single user on tty1 starts sway from the login shell; no display manager.
- **SYS-4** Serial console on UART2 (1500000 baud) and on the USB serial gadget at all times.

**Display and desktop**

- **UI-1** sway 1.12 on wlroots with seatd; GLES2 renderer on Panfrost; Xwayland only on demand.
- **UI-2** sway configured as in the compositor section; swaybar at the top fed by `rgbstatus`.
- **UI-3** Fonts: IBM Plex Mono is the system default (fontconfig maps monospace, sans-serif and serif to it): SemiBold for the bar, tab titles, menus and the on-screen keyboard; 20 px in foot (12 x 26 px cells, 60 x 25 characters); 48 px cursor. The kernel console keeps the Terminus 16x32 bitmap font, as the console cannot use TrueType.
- **UI-4** Brightness adjustable in at least 10 steps and restored after reboot.

**Input daemon (`padd`)**

- **IN-1** Reads all gpio-keys, adc-keys and adc-joystick devices through the kernel evdev interface (no libevdev needed); outputs through one uinput mouse and one uinput keyboard.
- **IN-2** Implements the control map exactly, including the R2 terminal layer and the FN layer.
- **IN-3** Stick dead zone, acceleration curve and precise-pointer factor configurable in `/etc/padd.conf`.
- **IN-4** Mode changes update the mode badge within 100 ms.

**On-screen keyboard**

- **OSK-1** Provided by wvkbd on layer-shell, typing through the virtual-keyboard protocol, patched with a focus cursor that `padd` moves over a control FIFO (d-pad moves, A presses).
- **OSK-2** Layers: US English letters, programmer symbols (braces, brackets, angle brackets, pipe, backslash, tilde and backtick one press away), F1–F12 with Esc/Tab/arrows.
- **OSK-3** Sticky Ctrl and Alt shown in the top bar; shift once or caps lock.
- **OSK-4** Docks at the bottom; its exclusive zone makes sway shrink the tiled windows, and they grow back on hide.
- **OSK-5** Hidden automatically while a Bluetooth keyboard is connected; FN+L3 overrides.

**Game mode**

- **GM-1** Enters automatically when a window whose Wayland app_id or X11 class is in `/etc/padd/games` gets focus (`padd` subscribes to sway IPC window events), and on FN+Start.
- **GM-2** In game mode `padd` releases its grab so SDL sees a standard gamepad; FN+Start, volume and power keep their functions.
- **GM-3** An SDL gamepad mapping for the built-in controls ships in the image.

**Audio**

- **AU-1** ALSA with dmix as the default device; volume keys change the master control.
- **AU-2** bluez-alsa routes playback to a connected A2DP device; the default device follows the connection and falls back to the speaker on disconnect.
- **AU-3** Output-only system: no capture path required.
- **AU-4** Media playback with mpv (audio and video, software decode, up to 720p).

**WiFi**

- **NET-1** iwd with built-in DHCP; networks remembered across reboots.
- **NET-2** bemenu WiFi menu lists scanned networks, connects, and asks for passphrases through the on-screen keyboard.
- **NET-3** Signal and SSID shown in `rgbstatus`.

**Bluetooth**

- **BT-1** BlueZ with the RTL8723DS over UART; firmware from linux-firmware.
- **BT-2** Pairing flow for keyboards (passkey shown large) and for A2DP headphones/speakers, from the bemenu Bluetooth menu.
- **BT-3** Paired devices reconnect automatically.

**Power and lock**

- **PWR-1** Short power press: turn outputs off with swaymsg, grab every input device in `padd`, slow-blink the green LED; any button press restores the screen. No password.
- **PWR-2** Long power press: power menu with Reboot and Shut down, navigable with the d-pad.
- **PWR-3** Battery percentage and charging state in `rgbstatus`; warning at 10 %, clean shutdown at 3 %.
- **PWR-4** Red LED follows charging through the kernel trigger.

**Ports**

- **USB-1** Device-mode port presents a CDC-ACM serial gadget with a login getty.
- **USB-2** Host port accepts USB keyboards, mice and storage (HID and mass storage drivers).
- **HDMI-1** When HDMI is connected: switch output to HDMI only, panel and backlight off; route audio to HDMI. Revert on unplug. Implemented as kanshi profiles whose exec step switches the ALSA default.

**Storage and updates**

- **ST-1** Card layout: U-Boot, FAT boot, ext4 root, ext4 `/home` (rest of the card).
- **ST-2** Updates reflash boot and root only; the flash script refuses to touch `/home`.
- **ST-3** The second microSD slot mounts on insert under `/media`.

**Software set**

- **SW-1** LFS base plus the BLFS packages these requirements need; no extra language runtimes beyond C, C++, Perl and Python 3.
- **SW-2** Image builds reproducibly from the repo's scripts and a pinned package list.

## Non-functional targets

| Target | Value | How it is checked |
| --- | --- | --- |
| Power button to usable desktop | Under 100 s (aim for under 30 s) | Stopwatch from press to swaybar drawn |
| Battery life | At least 2 h of mixed terminal use and light gaming at 50 % brightness, WiFi on | Full charge to 3 % shutdown |
| Idle RAM with desktop, iwd, BlueZ, bluez-alsa | Under 250 MB of the 1 GB | `free -m` after 5 min idle |
| Pointer latency | Stick sampled every 10 ms; pointer moves within 20 ms of stick input | High-speed phone video |
| Legibility | Smallest UI text 24 px tall (about 2.4 mm on the 4" panel) | Visual check |
| Recoverability | A failed kernel or config never blocks booting: previous kernel and rescue entries stay in the boot menu | Boot each entry once per release |
| Image size | Root filesystem under 4 GB so it fits an 8 GB card with `/home` | `du -sh` on the built tree |

## Changes the current kit still needs

The `initial-kit` branch boots the display, SD cards, WiFi and the controls.
These requirements add the following.

**Kernel config fragment**

| Requirement | Options to add |
| --- | --- |
| IN-1 `padd` output | `INPUT_UINPUT=y` |
| USB-1 serial gadget | `USB_GADGET=y`, `USB_CONFIGFS=y`, `USB_CONFIGFS_ACM=y`, dwc3 gadget or dual-role mode |
| USB-2 host port | `USB_XHCI_HCD=y`, `PHY_ROCKCHIP_NANENG_COMBO_PHY=y`, `USB_HID=y`, `USB_STORAGE=m`, `EXFAT_FS=m` |
| HDMI-1 TV mode | `ROCKCHIP_DW_HDMI=y`, `DRM_DW_HDMI_I2S_AUDIO=m`, `SND_SOC_HDMI_CODEC=m` |
| BT-2 keyboards | `UHID=y`, `BT_HIDP=m`, `HID_GENERIC=y` |
| NET-1 iwd | The crypto options on BLFS's iwd page (`CRYPTO_USER_API_HASH`, `_SKCIPHER`, `KEY_DH_OPERATIONS` and others) |
| PWR-1, PWR-4 LEDs | `LEDS_TRIGGERS=y`, `LEDS_TRIGGER_TIMER=y` |

**Device tree**

- Stick sampling 60 ms → 10 ms as an overlay, `rgb20sx-joy10ms.dtbo`, setting
  `poll-interval = <10>` on `adc-joystick`. U-Boot applies it from an
  `fdtoverlays` line in `extlinux.conf`, so the kernel tree stays unpatched.
  The base DTB must be built with `DTC_FLAGS=-@`.

**Scripts and rootfs**

- `make-sdcard.sh`: add partition 3, ext4 `/home`, filling the rest of the card; root gets a fixed 4 GB.
- `install-to-card.sh`: never writes partition 3; refuses `--rootfs` trees that contain `/home` content.
- `rootfs/etc/fstab`: add `PARTUUID=52474253-03 /home`.
- Bootscripts for D-Bus, seatd, iwd, bluetoothd, bluealsa and `padd`, and the USB gadget setup with a getty on `ttyGS0`.
- New components: `padd` (C, evdev + uinput, sway IPC), `rgbstatus` (POSIX shell), the sway config, a kanshi config, the wvkbd d-pad patch, and bemenu scripts for the root, Apps, WiFi, Bluetooth, Display and Power menus.

## Risks and items to verify on hardware

| Risk | Why it matters | Check | Fallback |
| --- | --- | --- | --- |
| wvkbd has no d-pad navigation upstream | OSK-1 depends on a patch: focus cursor plus a control FIFO | Prototype the patch first; it is the largest unknown | `padd` draws its own layer-shell keyboard with the virtual-keyboard protocol |
| `padd` must know when a bemenu menu is open | Menu mode changes what A, B and the d-pad send | Launch every menu through a `padd` wrapper that sets the mode | Treat the menu as plain keyboard input (arrows + Enter) |
| wlroots + Panfrost buffer formats on VOP2 | Others have seen display corruption with compressed (AFBC) buffers on Rockchip | Run sway, foot and an SDL game for an hour | Start sway with `WLR_DRM_NO_MODIFIERS=1` |
| 10 ms stick sampling costs battery | 2 h battery target | Measure current at 60 ms vs 10 ms | Sample at 10 ms only outside Game and Lock modes, if the driver allows changing it at runtime |
| bluez-alsa A2DP stutters while WiFi is busy | RTL8723DS shares one antenna between WiFi and BT | Stream audio during a large download | Prefer 5 GHz WiFi; lower A2DP bitrate |
| HDMI hot-plug | HDMI-1 needs a clean switch both ways | Plug and unplug 10 times | `udev` rule calling `swaymsg output` directly |
| No password on unlock | Anyone holding the device gets the session | Accepted by the owner | Add a button-combo PIN later |
| 100 s boot budget hides slow services | The limit is loose | Log each bootscript's time | Keep the 30 s aim as the real target |

Open points that need no answer now: which games and media files to test
with, and whether to publish images for others.

## Sources

- [sway releases](https://github.com/swaywm/sway/releases) and [sway on Wikipedia](https://en.wikipedia.org/wiki/Sway_(window_manager))
- [Sxmo user guide](https://man.sr.ht/~anjan/sxmo-docs/USERGUIDE.md): sway, bemenu and wvkbd driven by hardware buttons
- [wvkbd](https://github.com/jjsullivan5196/wvkbd), on-screen keyboard for wlroots
- [labwc](https://github.com/labwc/labwc), the stacking fallback
- [Panfrost Wayland compositor milestone](https://gitlab.freedesktop.org/panfrost/mesa/-/milestones/1)
- [`rk3566-powkiddy-rk2023.dtsi`](https://android-kvm.googlesource.com/linux/+/ebc9bee8814d12ec247de117aa2f7fd39ff11127/arch/arm64/boot/dts/rockchip/rk3566-powkiddy-rk2023.dtsi), the shared device tree
- [RGB20SX device tree patch](https://patchwork.kernel.org/project/linux-rockchip/patch/20241001154016.87386-3-macroalpha82@gmail.com), linux-rockchip, Oct 2024
- [Powkiddy RGB20SX review](https://retrododo.com/powkiddy-rgb20sx-review/), Retro Dodo
- [ctwm 4.1.0 change history](https://www.ctwm.org/CHANGES.html) and [ctwm menu keyboard behaviour](https://troubleshooters.com/linux/ctwm/menu_behavior.htm): the window manager this plan replaced
