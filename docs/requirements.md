# RGB20SX system requirements

The system is a pocket terminal, dev box and native-games machine: sway on
Wayland, on Arch Linux ARM with systemd, PipeWire and iwd. Every physical
button has a job. In the "Set by" column, *Owner* marks decisions the project
owner made and *Proposed* marks defaults picked during design that are open
to change. [Status](#status) says which requirements the image meets so far.

## Decisions at a glance

| Area | Decision | Set by |
| --- | --- | --- |
| Purpose | Terminal / dev box, native Linux games, media; stays open for experiments | Owner |
| Compositor | sway (Wayland, tiling), tabbed layout by default | Owner |
| Session | libseat on systemd-logind, no X server; Xwayland only for X11-only programs | Proposed |
| Base system | Arch Linux ARM (aarch64); kernel, U-Boot, Mali-only Mesa, padd and wvkbd built by this repo | Owner |
| Images | Two flavours: minimal (desktop only) and dev (compilers, gdb, git, vim, man pages, SSH) | Proposed |
| Init | systemd (Arch default); autologin on tty1 starts sway | Proposed |
| Boot time | Under 100 s from power button to usable desktop | Owner |
| L3 / R3 (stick clicks) | L3 = on-screen keyboard, R3 = root menu | Owner |
| Select / Start | Esc / Enter | Owner |
| Stick sampling | 10 ms (device-tree overlay; stock is 60 ms) | Owner |
| On-screen keyboard | wvkbd, patched for d-pad navigation; English (US) + programmer symbols layer | Owner (layouts), Proposed (wvkbd) |
| Orientation | Command line first: sway hosts terminals; menus, WiFi, Bluetooth, mixer and media are terminal programs | Owner |
| Menus | fzf lists in a floating terminal, driven by shell scripts | Owner |
| Terminal | foot | Proposed |
| Status bar | swaybar fed by a small `rgbstatus` script | Proposed |
| Game mode | Automatic from sway focus events, FN+Start overrides | Owner |
| Bluetooth | Keyboard and headphones/speakers (A2DP) | Owner |
| Audio | PipeWire + WirePlumber; ALSA tools for the codec | Proposed |
| Look | Colour themes: Gruvbox (default), Catppuccin Mocha, Tokyo Night, Dracula, Game Boy, CGA, Black & White, switched from the menu; short interface sounds that can be switched off; icons in the menus; IBM Plex Mono as the system font; powerline-style two-line prompt, eza listings with icons | Owner |
| WiFi | iwd, managed in impala (TUI) | Owner |
| Power, short press | Lock session and screen off; any button wakes, no secret | Owner |
| Power, long press | Power menu (reboot, shut down) | Proposed |
| Device-mode USB-C | Serial console gadget | Owner |
| HDMI | TV mode: HDMI only while connected, panel off (kanshi profiles) | Owner (kanshi: Proposed) |
| Updates | `pacman -Syu` for packages; kernel and boot files by a new image | Proposed |
| User data | Separate `/home` partition that an update never touches | Owner |
| Extra runtimes | None added on purpose; what Arch's packages bring (C, C++, Perl, Python 3) | Owner |
| Battery | At least 2 h of mixed terminal use and light gaming | Owner |
| LEDs | Red = charging (kernel trigger); green = on, slow blink while locked | Proposed |
| Media | In the terminal: chafa (pictures), pw-play (music); no video player | Owner |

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

sway, as packaged by Arch Linux ARM, is the base. Its tabbed layout gives
each app the whole 720x720 screen, so the sticks never have to move or resize
windows. The approach follows Sxmo, a mobile interface for Linux phones that
runs sway with menus and an on-screen keyboard driven by hardware buttons.

| Role | Component | Notes |
| --- | --- | --- |
| Compositor | sway on wlroots | `workspace_layout tabbed`, IBM Plex Mono SemiBold 12 pt for tab titles, the theme's colours, no gaps |
| Seat | libseat via systemd-logind | Gives sway the display and input; no separate seat daemon |
| Bindings | `bindcode` 191–202 (F13–F24 sent by `padd`) | Key codes, not keysyms, so xkb can't remap them |
| Status bar | swaybar + `rgbstatus` (POSIX shell, i3bar JSON) | Icons (Symbols Nerd Font): mode badge, Bluetooth, volume, WiFi, battery; clock, short toasts |
| Menus | fzf in a floating foot window (`rgbmenu-open`), titled "menu", 2 px border | Root, Apps, Games, WiFi, Bluetooth, System (Themes, Sounds), Help, Power and window menus as shell scripts, with icons; the window fits its list; R3 toggles, and brings back a hidden menu |
| WiFi, Bluetooth, mixer | impala, bluetui, wiremix in terminal tabs | Opened from the menu; letters through the on-screen keyboard |
| Media | chafa, pw-play (`rgb-media`) | Pictures as sixel graphics in foot, music through PipeWire; yazi previews pictures and opens both on Enter; samples in `~/media/samples` |
| On-screen keyboard | wvkbd on layer-shell | Its exclusive zone makes sway shrink tiled windows automatically |
| Terminal | foot | Wayland-native, small, sixel graphics; IBM Plex Mono 15 px, 9 px cells: 80 columns, about 33 rows |
| HDMI | kanshi | Profiles switch between panel-only and HDMI-only |
| Screenshots | grim | FN+Select |
| X11 programs | Xwayland, started on demand | Optional; not needed by anything in the base set |
| Games | SDL2 with its Wayland backend | Full-screen windows; sway inhibits idle while they are focused |

## Control map

All 20 buttons but FN+B and both sticks are used. `padd` owns the mapping
and the top bar always shows the active mode, as an icon at the top left
(sway's one workspace; there are no other workspaces). R2 held in pointer mode is a terminal layer,
and FN held is a window layer in every mode but Game.

| Control | Pointer (PTR, default) | Keyboard (KBD, OSK shown) | Menu (a menu open) | Game (GAME) |
| --- | --- | --- | --- | --- |
| D-pad | Arrow keys; R2+D-pad = PgUp / PgDn / Home / End; with the shift lock, all with Shift (select text) | Move key focus | Up/down items, right opens submenu, left goes back | Raw |
| Left stick | Pointer, accelerated | Pointer | Pointer | Raw |
| Right stick | Scroll, both axes | Scroll | — | Raw |
| A | Left click, hold to drag; R2+A = Ctrl+C | Type focused key | Activate item | Raw |
| B | Right click; R2+B = Ctrl+D | Backspace | Close menu level | Raw |
| X | Middle click (paste); R2+X = Ctrl+Z | Space | — | Raw |
| Y | Ends the shift lock; R2+Y = Ctrl+L | Shift; twice = shift lock (kept after hiding); again = off | — | Raw |
| L1 / R1 | Previous / next tab | Previous / next layer (abc, symbols, F-keys) | — | Raw |
| L2 | Hold: precise pointer, ¼ speed | Ctrl, sticky | — | Raw |
| R2 | Hold: terminal layer (above) | Alt, sticky | — | Raw |
| L3 | Show on-screen keyboard | Hide on-screen keyboard | — | Raw |
| R3 | Open root menu | Open root menu | Close menu (or bring back a hidden one) | Raw |
| Select | Esc | Esc | Esc | Raw |
| Start | Enter | Enter | Enter | Raw |
| Volume + / − | Volume step; holding repeats | Same | Same | Same |
| Power | Short: lock + screen off, any button wakes. Long: power menu | Same | Same | Same |

FN layer (hold FN; works in Pointer, Keyboard and Menu modes):

| Combo | Action |
| --- | --- |
| FN + L1 / R1 | Close the tab (window); open a new terminal |
| FN + L2 / R2 | Tab (Shift+Tab while Shift is on); Caps Lock on / off |
| FN + A | Toggle tabbed / split layout (FN + B is free) |
| FN + X / Y | Send window to the scratchpad (hide), show it again; toggle full screen |
| FN + D-pad | Move window in that direction (tab order, split layouts) |
| FN + Volume + / − | Brightness up / down |
| FN + R3 | Window list (menu) |
| FN + L3 | Force the on-screen keyboard while a Bluetooth keyboard is connected |
| FN + Select | Screenshot to `~/shots/` (grim) |
| FN + Start | Enter game mode; in Game mode, the only way out |

## Functional requirements

Each requirement has an ID so issues and commits can refer to it.

**System and boot**

- **SYS-1** Arch Linux ARM (aarch64) with systemd; our mainline kernel replaces `linux-aarch64`; iwd, BlueZ, systemd-resolved and timesyncd enabled. The rootfs tarball is accepted only if signed by the Arch Linux ARM Build System key.
- **SYS-2** Boots from microSD via mainline U-Boot and `extlinux.conf`; no initramfs.
- **SYS-3** Auto-login of the single user on tty1 starts sway from the login shell; no display manager.
- **SYS-4** Serial console on UART2 (1500000 baud) and on the USB serial gadget at all times.

**Display and desktop**

- **UI-1** sway on wlroots with libseat (systemd-logind); GLES2 renderer on Panfrost; Xwayland only on demand.
- **UI-2** sway configured as in the compositor section; swaybar at the top fed by `rgbstatus`.
- **UI-3** Fonts: IBM Plex Mono is the system default (fontconfig maps monospace, sans-serif and serif to it): SemiBold for the bar, tab titles and the on-screen keyboard; 15 px in foot (9 px cells: 80 columns across the 720 px panel), which also draws the menus; 48 px cursor. The kernel console keeps the Terminus 16x32 bitmap font, as the console cannot use TrueType.
- **UI-4** Brightness adjustable in at least 10 steps and restored after reboot.
- **UI-5** One colour theme everywhere: sway, bar, menus, terminal, on-screen keyboard, prompt. Gruvbox, Catppuccin Mocha, Tokyo Night, Dracula, Game Boy, CGA and Black & White, switched in Menu › System › Themes; open terminals change at once, the choice survives reboots. Text and background pairs at least 4.5:1 (dimmed icons and inactive tabs 3.4:1; Game Boy's dimmed text 2.7:1).

**Input daemon (`padd`)**

- **IN-1** Reads all gpio-keys, adc-keys and adc-joystick devices through the kernel evdev interface; outputs through one uinput mouse and one uinput keyboard.
- **IN-2** Implements the control map exactly, including the R2 terminal layer and the FN layer.
- **IN-3** Stick dead zone, acceleration curve and precise-pointer factor configurable in `/etc/padd.conf`.
- **IN-4** Mode changes update the mode badge within 100 ms.

**On-screen keyboard**

- **OSK-1** Provided by wvkbd on layer-shell, typing through the virtual-keyboard protocol, patched with a focus cursor that `padd` moves over a control FIFO (d-pad moves, A presses).
- **OSK-2** Layers, 10 columns: US English letters; "123" with programmer symbols (braces, brackets, angle brackets, pipe, backslash, tilde and backtick one press away, bracket pairs side by side) and a numpad (7890 / 456- / 123+ / \ / * =); F1–F12 with Esc and arrows. The bottom row's two keys per layer: `~ '` (abc), `, ?` (123), `^C ^D` (Fn). Tab is FN+L2.
- **OSK-3** Sticky Ctrl and Alt shown in the top bar; Shift once, or a shift lock (Y twice) that also gives Shift to the d-pad's keys in pointer mode, for selecting text; Caps Lock on FN+R2.
- **OSK-4** Docks at the bottom; its exclusive zone makes sway shrink the tiled windows, and they grow back on hide.
- **OSK-5** Hidden automatically while a Bluetooth keyboard is connected; FN+L3 overrides.

**Game mode**

- **GM-1** Enters automatically when a window whose Wayland app_id or X11 class is in `/etc/padd/games` gets focus (`padd` subscribes to sway IPC window events), and on FN+Start.
- **GM-2** In game mode `padd` releases its grab so SDL sees a standard gamepad; FN+Start, volume and power keep their functions.
- **GM-3** An SDL gamepad mapping for the built-in controls ships in the image.

**Audio**

- **AU-1** PipeWire's default output; volume keys change it with `wpctl` (plain ALSA as the fallback). Without a chosen default, WirePlumber picks Bluetooth, then the built-in speaker/headphones, then HDMI (only TV mode chooses HDMI); a new output starts at 60 %. rtkit gives PipeWire real-time priority.
- **AU-2** PipeWire's BlueZ support routes playback to a connected A2DP device; the default output follows the connection and falls back to the speaker on disconnect.
- **AU-3** Output-only system: no capture path required.
- **AU-4** Media in the terminal: pictures with chafa (sixel graphics), music with pw-play (WAV, FLAC, Ogg Vorbis, Opus, MP3). No video: a player with FFmpeg adds about 330 MB.

**WiFi**

- **NET-1** iwd with built-in DHCP; networks remembered across reboots.
- **NET-2** WiFi in impala (TUI for iwd): scan, connect, passphrases typed with the on-screen keyboard. Menu › WiFi turns the radio off (rfkill, kept across reboots) and on, showing only the switch that applies.
- **NET-3** WiFi state in `rgbstatus`: off, on but not connected, or connected with the signal in four steps (link state from sysfs, signal from `iw`).

**Bluetooth**

- **BT-1** BlueZ with the RTL8723DS over UART; firmware from linux-firmware.
- **BT-2** Pairing keyboards and A2DP headphones/speakers in bluetui (TUI for BlueZ). Menu › Bluetooth turns the radio off (rfkill, kept across reboots) and on, showing only the switch that applies.
- **BT-3** Paired devices reconnect automatically.

**Power and lock**

- **PWR-1** Short power press: turn outputs off with swaymsg, grab every input device in `padd`, slow-blink the green LED; any button press restores the screen. No password.
- **PWR-2** Long power press: power menu with Reboot and Shut down, navigable with the d-pad.
- **PWR-3** Battery percentage and charging state in `rgbstatus`; warning at 10 %, clean shutdown at 3 %.
- **PWR-4** Red LED follows charging through the kernel trigger.

**Ports**

- **USB-1** Device-mode port presents a CDC-ACM serial gadget with a login getty.
- **USB-2** Host port accepts USB keyboards, mice and storage (HID and mass storage drivers).
- **HDMI-1** When HDMI is connected: switch output to HDMI only, panel and backlight off; route audio to HDMI. Revert on unplug. Implemented as kanshi profiles whose exec step switches the PipeWire default output.

**Storage and updates**

- **ST-1** Card layout: U-Boot, FAT boot, ext4 root, ext4 `/home` grown to fill the card on first boot.
- **ST-2** An update writes only U-Boot, boot and root from a new image; `/home` is left alone.
- **ST-3** The second microSD slot mounts on insert under `/media`.

**Software set**

- **SW-1** Arch Linux ARM base plus `config/packages.txt` (and `packages-dev.txt` for dev); only what these lists need stays in the image.
- **SW-2** The image builds from the repo's scripts in CI; every download is checked by signature (Arch rootfs) or pinned SHA-256 or commit (Mesa, font, kernel, U-Boot, wvkbd).

## Non-functional targets

| Target | Value | How it is checked |
| --- | --- | --- |
| Power button to usable desktop | Under 100 s (aim for under 30 s) | Stopwatch from press to swaybar drawn |
| Battery life | At least 2 h of mixed terminal use and light gaming at 50 % brightness, WiFi on | Full charge to 3 % shutdown |
| Idle RAM with desktop, iwd, BlueZ, PipeWire | Under 300 MB of the 1 GB (zram swap on top) | `free -m` after 5 min idle |
| Pointer latency | Stick sampled every 10 ms; pointer moves within 20 ms of stick input | High-speed phone video |
| Legibility | Terminal text 15 px (80 columns); bar, tabs and keyboard at least 16 px | Visual check |
| Recoverability | A failed kernel or config never blocks booting: previous kernel and rescue entries stay in the boot menu | Boot each entry once per release |
| Image size | Minimal: root under 1 GB, download under 200 MB (now 873 MB and 177 MB) | `size-report-minimal.txt` from CI |

## Status

Every image is built and checked in CI (partitions, first-boot resize,
kernel options, no LLVM in Mesa); **nothing has run on the device yet**.
Everything not listed below is in the image.

| Requirement | Status |
| --- | --- |
| SYS-4, USB-1 USB serial gadget | Not yet: needs `USB_GADGET`/`USB_CONFIGFS_ACM`, dwc3 dual-role and a unit that starts a getty on `ttyGS0`. UART2 already has a login |
| Stick sampling at 10 ms | Not yet: a DT overlay setting `poll-interval = <10>` on `adc-joystick`, loaded by an `fdtoverlays` line (DTB built with `DTC_FLAGS=-@`); the stock 60 ms applies |
| UI-4 brightness restored after reboot | Not yet: steps work, the level is not saved |
| GM-3 SDL gamepad mapping | Not yet |
| PWR-3 shutdown at 3 % | Not yet: the bar warns at 10 % |
| ST-2 update that keeps `/home` | Not yet: writing an image replaces the whole card |
| ST-3 second microSD slot on `/media` | Not yet |
| Kernel updates with pacman | Not yet: the kernel is not a package |
| PWR-1 LED blink rate | Kernel default: the timer trigger's delay files are root-only |

## Risks and items to verify on hardware

| Risk | Why it matters | Check | Fallback |
| --- | --- | --- | --- |
| The wvkbd d-pad patch is only unit-tested | OSK-1 depends on it | Drive the keyboard with the d-pad on the device | `padd` draws its own layer-shell keyboard with the virtual-keyboard protocol |
| `padd` must know when a menu is open | Menu mode changes what A, B and the d-pad send | Launch every menu through a `padd` wrapper that sets the mode | Treat the menu as plain keyboard input (arrows + Enter) |
| wlroots + Panfrost buffer formats on VOP2 | Others have seen display corruption with compressed (AFBC) buffers on Rockchip | Run sway, foot and an SDL game for an hour | Start sway with `WLR_DRM_NO_MODIFIERS=1` |
| 10 ms stick sampling costs battery | 2 h battery target | Measure current at 60 ms vs 10 ms | Sample at 10 ms only outside Game and Lock modes, if the driver allows changing it at runtime |
| Bluetooth audio stutters while WiFi is busy | RTL8723DS shares one antenna between WiFi and BT | Stream audio during a large download | Prefer 5 GHz WiFi; lower A2DP bitrate |
| HDMI hot-plug | HDMI-1 needs a clean switch both ways | Plug and unplug 10 times | `udev` rule calling `swaymsg output` directly |
| No password on unlock | Anyone holding the device gets the session | Accepted by the owner | Add a button-combo PIN later |
| 100 s boot budget hides slow services | The limit is loose | `systemd-analyze blame` | Keep the 30 s aim as the real target |
| Mali-only Mesa lacks something an app needs | No Vulkan, VA or X11/GLX in `mesa-panfrost` | Run the apps and games you care about | Build with `RGB_MESA=arch` |

Open points that need no answer now: which games and media files to test
with, and whether to publish images for others.

## Sources

- [Arch Linux ARM](https://archlinuxarm.org/platforms/armv8/generic), generic aarch64 rootfs and package signing
- [sway releases](https://github.com/swaywm/sway/releases)
- [Sxmo user guide](https://man.sr.ht/~anjan/sxmo-docs/USERGUIDE.md): sway and wvkbd driven by hardware buttons, the model for the menus
- [wvkbd](https://github.com/jjsullivan5196/wvkbd), on-screen keyboard for wlroots
- [Mesa](https://www.mesa3d.org/) and its Panfrost driver for Mali GPUs
- [Gruvbox](https://github.com/morhetz/gruvbox), [Catppuccin](https://catppuccin.com), [Tokyo Night](https://github.com/folke/tokyonight.nvim) and [Dracula](https://draculatheme.com), colour themes (Game Boy, CGA and Black & White are our own palettes after the hardware); [IBM Plex](https://github.com/IBM/plex), the font
- [Panfrost Wayland compositor milestone](https://gitlab.freedesktop.org/panfrost/mesa/-/milestones/1)
- [`rk3566-powkiddy-rk2023.dtsi`](https://android-kvm.googlesource.com/linux/+/ebc9bee8814d12ec247de117aa2f7fd39ff11127/arch/arm64/boot/dts/rockchip/rk3566-powkiddy-rk2023.dtsi), the shared device tree
- [RGB20SX device tree patch](https://patchwork.kernel.org/project/linux-rockchip/patch/20241001154016.87386-3-macroalpha82@gmail.com), linux-rockchip, Oct 2024
- [Powkiddy RGB20SX review](https://retrododo.com/powkiddy-rgb20sx-review/), Retro Dodo
