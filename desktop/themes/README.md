# Themes

One file per colour theme:

| File | Theme |
|---|---|
| `gruvbox.theme` | Gruvbox dark (the default) |
| `catppuccin.theme` | Catppuccin Mocha |
| `tokyonight.theme` | Tokyo Night (night) |
| `dracula.theme` | Dracula |
| `gameboy.theme` | Game Boy: the four greens of the 1989 screen; every terminal colour folds onto them |
| `cga.theme` | CGA: the IBM PC's 16 colours, black background |
| `bw.theme` | Black & White: white and greys on black |

Installed to `/usr/share/rgb20sx/themes`. Menu › System › Themes switches
between them, and so does `rgb-theme NAME`. A theme of your own goes in
`~/.config/rgb20sx/themes/NAME.theme`.

A theme is plain shell assignments, with colours as `rrggbb` (no `#`).
`rgb-theme` checks that every name is set, then writes the active theme's
files to `~/.config/rgb20sx/theme`:

| File | Read by |
|---|---|
| `colors.sh` | the prompt, the bar (`rgbstatus`), the menus (fzf), the on-screen keyboard |
| `foot.ini` | the terminal (`include=` in `~/.config/foot/foot.ini`) |
| `sway.conf` | window borders, tabs and the bar (`include` in `~/.config/sway/config`) |

htop, eza, nano, less and NetHack use the terminal's 16 colours, so they
follow the theme too, as do yazi's file-type colours. Open terminals are
recoloured at once; yazi's own colours (`~/.config/yazi/theme.toml`, also
written by `rgb-theme`) change when it starts again.

## Names

| Name | Used for |
|---|---|
| `THEME_NAME` | the name in the menu (quote it if it has spaces) |
| `BG`, `FG` | terminal background and text |
| `CURSOR`, `SELECTION` | terminal cursor and selected text's background |
| `C0` … `C15` | the terminal's 16 colours (0-7 normal, 8-15 bright) |
| `BAR` | bar, desktop and keyboard background |
| `RAISED`, `RAISED2`, `RAISED3` | inactive tabs and the keyboard's special keys; the other split's tab and the letter keys; the keyboard's numpad |
| `DIM`, `BRIGHT` | quiet text and icons; the strongest text |
| `ACCENT`, `ON_ACCENT` | mode badge, prompt arrow, menu prompt, pressed key; text on it |
| `SEL`, `ON_SEL` | focused tab, menu selection, current workspace; text on it |
| `BORDER` | focused window border (the menu's) |
| `INFO`, `WARN` | keyboard mode and Bluetooth connected; game or lock mode and low battery |
| `URGENT`, `OK`, `ERR` | urgent windows; the prompt's ✔ and ✖ |
| `P_USER`, `P_DIR`, `P_GIT` (+ `_FG`) | prompt segments and their text |
| `P_STAT`, `P_TIME` (+ `_FG`), `P_DUR` | the prompt's right side: status, clock, run time |
