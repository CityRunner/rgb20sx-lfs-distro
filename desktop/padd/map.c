/* map.c -- padd's state machine: the RGB20SX control map.
 *
 * Inputs: key/button events, stick positions, clock ticks, control-FIFO
 * commands, sway focus changes. Outputs: calls through struct out. No I/O
 * happens here, so test_map.c can check every mapping.
 *
 * The control map itself is in docs/requirements.md ("Control map").
 */
#define _POSIX_C_SOURCE 200809L
#include "padd.h"

#include <linux/input-event-codes.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const char *const mode_names[] = {"PTR", "KBD", "MENU", "GAME", "LOCK"};

/* Face buttons, as the RGB20SX device tree names them. */
#define PAD_A BTN_EAST
#define PAD_B BTN_SOUTH
#define PAD_X BTN_NORTH
#define PAD_Y BTN_WEST

/* Window commands sent to sway as F13-F24, alone or with Shift.
 * sway binds them with bindcode = evdev code + 8 (191-202); keep this table
 * in sync with desktop/sway/config. */
#define WM_MENU KEY_F13
#define WM_OSK KEY_F14
#define WM_TAB_PREV KEY_F15
#define WM_TAB_NEXT KEY_F16
#define WM_LAYOUT KEY_F17
#define WM_KILL KEY_F18
#define WM_SCRATCH_HIDE KEY_F19
#define WM_SCRATCH_SHOW KEY_F20
#define WM_FULLSCREEN KEY_F21
#define WM_NEW_TERM KEY_F22
/* KEY_F23 is free */
#define WM_WINDOWS KEY_F24
/* Shift + ... (Shift+F13 and Shift+F14 are free) */
#define WMS_MOVE_LEFT KEY_F15
#define WMS_MOVE_RIGHT KEY_F16
#define WMS_MOVE_UP KEY_F17
#define WMS_MOVE_DOWN KEY_F18
#define WMS_SHOT KEY_F19
#define WMS_POWER KEY_F20
#define WMS_OSK_FORCE KEY_F21

/* ---- configuration ------------------------------------------------------ */

void
map_conf_defaults(struct padd_conf *c)
{
    c->deadzone = 0.15;
    c->pointer_speed = 900.0;
    c->precise_factor = 0.25;
    c->scroll_speed = 15.0;
    /* The RGB20SX device tree reports both sticks' Y axes upside down. */
    c->invert_lx = false;
    c->invert_ly = true;
    c->invert_rx = false;
    c->invert_ry = true;
    c->long_press_ms = 800;
    c->double_tap_ms = 400;
    c->repeat_delay_ms = 400;
    c->repeat_ms = 110;
    snprintf(c->games_file, sizeof c->games_file, "%s", "/etc/padd/games");
}

static char *
trim(char *s)
{
    char *e;
    while (*s == ' ' || *s == '\t')
        s++;
    e = s + strlen(s);
    while (e > s && (e[-1] == ' ' || e[-1] == '\t' || e[-1] == '\n' || e[-1] == '\r'))
        *--e = '\0';
    return s;
}

/* "key = value" lines; '#' starts a comment. Unknown keys are reported. */
int
map_conf_load(struct padd_conf *c, const char *path)
{
    FILE *f = fopen(path, "r");
    char line[512];
    int lineno = 0;

    if (!f)
        return -1;
    while (fgets(line, sizeof line, f)) {
        char *hash = strchr(line, '#'), *eq, *k, *v;
        lineno++;
        if (hash)
            *hash = '\0';
        eq = strchr(line, '=');
        if (!eq)
            continue;
        *eq = '\0';
        k = trim(line);
        v = trim(eq + 1);
        if (!strcmp(k, "deadzone"))
            c->deadzone = atof(v);
        else if (!strcmp(k, "pointer_speed"))
            c->pointer_speed = atof(v);
        else if (!strcmp(k, "precise_factor"))
            c->precise_factor = atof(v);
        else if (!strcmp(k, "scroll_speed"))
            c->scroll_speed = atof(v);
        else if (!strcmp(k, "long_press_ms"))
            c->long_press_ms = atoi(v);
        else if (!strcmp(k, "double_tap_ms"))
            c->double_tap_ms = atoi(v);
        else if (!strcmp(k, "repeat_delay_ms"))
            c->repeat_delay_ms = atoi(v);
        else if (!strcmp(k, "repeat_ms"))
            c->repeat_ms = atoi(v);
        else if (!strcmp(k, "invert_lx"))
            c->invert_lx = atoi(v) != 0;
        else if (!strcmp(k, "invert_ly"))
            c->invert_ly = atoi(v) != 0;
        else if (!strcmp(k, "invert_rx"))
            c->invert_rx = atoi(v) != 0;
        else if (!strcmp(k, "invert_ry"))
            c->invert_ry = atoi(v) != 0;
        else if (!strcmp(k, "games_file"))
            snprintf(c->games_file, sizeof c->games_file, "%s", v);
        else
            fprintf(stderr, "padd: %s:%d: unknown setting '%s'\n", path, lineno, k);
    }
    fclose(f);
    if (c->deadzone < 0 || c->deadzone > 0.9)
        c->deadzone = 0.15;
    return 0;
}

int
map_games_load(struct padd *p)
{
    FILE *f = fopen(p->conf.games_file, "r");
    char line[256];

    for (int i = 0; i < p->ngames; i++)
        free(p->games[i]);
    free(p->games);
    p->games = NULL;
    p->ngames = 0;
    if (!f)
        return 0;
    while (fgets(line, sizeof line, f)) {
        char *s = trim(line), **g;
        if (!*s || *s == '#')
            continue;
        g = realloc(p->games, sizeof(char *) * (size_t)(p->ngames + 1));
        if (!g)
            break;
        p->games = g;
        p->games[p->ngames++] = strdup(s);
    }
    fclose(f);
    return p->ngames;
}

void
map_init(struct padd *p, const struct padd_conf *conf, const struct out *out)
{
    memset(p, 0, sizeof *p);
    p->conf = *conf;
    p->out = *out;
    p->mode = MODE_PTR;
    p->menu_return = MODE_PTR;
    p->lock_return = MODE_PTR;
    struct axis def = {0, 1023, 0, 511};
    p->lx = p->ly = p->rx = p->ry = def;
    p->out.state(p->out.ctx, "mode", mode_names[MODE_PTR]);
}

/* ---- output helpers ------------------------------------------------------ */

static void
sync(struct padd *p)
{
    p->out.sync(p->out.ctx);
}

static void
wvkbd(struct padd *p, const char *cmd)
{
    p->out.wvkbd(p->out.ctx, cmd);
}

/* Press and release a key, with an optional modifier around it. */
static void
tap(struct padd *p, int mod, int key)
{
    if (mod)
        p->out.key(p->out.ctx, mod, 1);
    p->out.key(p->out.ctx, key, 1);
    sync(p);
    p->out.key(p->out.ctx, key, 0);
    if (mod)
        p->out.key(p->out.ctx, mod, 0);
    sync(p);
}

static struct held *
held_new(struct padd *p, int pad, enum held_kind kind)
{
    if (p->nheld == MAX_HELD)
        return NULL;
    struct held *h = &p->held[p->nheld++];
    memset(h, 0, sizeof *h);
    h->pad = pad;
    h->kind = kind;
    return h;
}

/* Keys that stay down while the pad button is held (so they repeat). */
static void
hold_key(struct padd *p, int pad, int mod, int key)
{
    struct held *h = held_new(p, pad, HELD_KEYS);
    if (!h)
        return;
    if (mod) {
        p->out.key(p->out.ctx, mod, 1);
        h->codes[h->ncodes++] = mod;
    }
    p->out.key(p->out.ctx, key, 1);
    h->codes[h->ncodes++] = key;
    sync(p);
}

static void
hold_btn(struct padd *p, int pad, int btn)
{
    struct held *h = held_new(p, pad, HELD_BTN);
    if (!h)
        return;
    p->out.btn(p->out.ctx, btn, 1);
    h->codes[h->ncodes++] = btn;
    sync(p);
}

static void
hold_wvkbd(struct padd *p, int pad)
{
    if (held_new(p, pad, HELD_WVKBD)) {
        wvkbd(p, "press");
        /* the key click (rgb-sound checks whether sounds are on) */
        const char *argv[] = {"rgb-sound", "key", NULL};
        p->out.spawn(p->out.ctx, argv);
    }
}

static void
release_one(struct padd *p, struct held *h)
{
    switch (h->kind) {
    case HELD_KEYS:
        for (int i = h->ncodes - 1; i >= 0; i--)
            p->out.key(p->out.ctx, h->codes[i], 0);
        sync(p);
        break;
    case HELD_BTN:
        p->out.btn(p->out.ctx, h->codes[0], 0);
        sync(p);
        break;
    case HELD_WVKBD:
        wvkbd(p, "release");
        break;
    }
}

static void
release_held(struct padd *p, int pad)
{
    for (int i = 0; i < p->nheld; i++) {
        if (p->held[i].pad != pad)
            continue;
        release_one(p, &p->held[i]);
        p->held[i] = p->held[--p->nheld];
        i--;
    }
}

static void
release_all(struct padd *p)
{
    while (p->nheld > 0)
        release_one(p, &p->held[--p->nheld]);
}

static void
write_mods(struct padd *p)
{
    char buf[48] = "";
    if (p->osk_mods & OSK_SLOCK)
        strcat(buf, "SHIFT LOCK ");
    else if (p->osk_mods & OSK_SHIFT)
        strcat(buf, "SHIFT ");
    if (p->osk_mods & OSK_CAPS)
        strcat(buf, "CAPS ");
    if (p->osk_mods & OSK_CTRL)
        strcat(buf, "CTRL ");
    if (p->osk_mods & OSK_ALT)
        strcat(buf, "ALT ");
    if (*buf) {
        buf[strlen(buf) - 1] = '\0';
        p->out.state(p->out.ctx, "mods", buf);
    } else {
        p->out.state(p->out.ctx, "mods", NULL);
    }
}

/* Shift for the d-pad's keys in pointer mode: on while the shift lock is
 * (so the arrows select text). */
static int
lock_shift(const struct padd *p)
{
    return (p->osk_mods & OSK_SLOCK) ? KEY_LEFTSHIFT : 0;
}

static void
shift_lock_off(struct padd *p)
{
    wvkbd(p, "shiftlock off");
    p->osk_mods &= ~(OSK_SHIFT | OSK_SLOCK);
    write_mods(p);
}

/* Latched Ctrl, Alt and Shift end (the keyboard was hidden); the shift
 * lock and caps lock stay. Always writes the mods file (padd's start-up
 * clears a stale one this way). */
static void
unlatch_all(struct padd *p)
{
    if (p->osk_mods & OSK_CTRL)
        wvkbd(p, "mod ctrl");
    if (p->osk_mods & OSK_ALT)
        wvkbd(p, "mod alt");
    if ((p->osk_mods & OSK_SHIFT) && !(p->osk_mods & OSK_SLOCK))
        wvkbd(p, "mod shift");
    p->osk_mods &= OSK_CAPS | OSK_SLOCK | ((p->osk_mods & OSK_SLOCK) ? OSK_SHIFT : 0);
    write_mods(p);
}

/* ---- modes --------------------------------------------------------------- */

static enum mode
base_mode(const struct padd *p)
{
    return p->osk_shown ? MODE_KBD : MODE_PTR;
}

static void
set_mode(struct padd *p, enum mode m)
{
    enum mode old = p->mode;

    if (old == m)
        return;
    release_all(p);
    p->kbd_repeat_code = 0;
    p->acc_x = p->acc_y = p->acc_wheel = p->acc_hwheel = 0;
    if (m == MODE_GAME)
        p->out.grab(p->out.ctx, false);
    else if (old == MODE_GAME)
        p->out.grab(p->out.ctx, true);
    p->mode = m;
    p->out.state(p->out.ctx, "mode", mode_names[m]);
}

/* Enter or leave game mode to match game_manual/game_auto. Menus and the
 * lock screen are left alone; this runs again when they end. */
static void
update_game(struct padd *p)
{
    bool want = p->game_manual || p->game_auto;

    if (want && (p->mode == MODE_PTR || p->mode == MODE_KBD))
        set_mode(p, MODE_GAME);
    else if (!want && p->mode == MODE_GAME)
        set_mode(p, base_mode(p));
}

static void
do_lock(struct padd *p)
{
    if (p->mode == MODE_LOCK)
        return;
    p->lock_return = p->mode == MODE_MENU ? p->menu_return : p->mode;
    set_mode(p, MODE_LOCK);
    p->out.lock(p->out.ctx, true);
}

static void
do_unlock(struct padd *p)
{
    if (p->mode != MODE_LOCK)
        return;
    p->out.lock(p->out.ctx, false);
    set_mode(p, p->lock_return);
    update_game(p);
}

/* ---- buttons, per mode --------------------------------------------------- */

static const char *
dpad_word(int code)
{
    switch (code) {
    case BTN_DPAD_UP:
        return "up";
    case BTN_DPAD_DOWN:
        return "down";
    case BTN_DPAD_LEFT:
        return "left";
    case BTN_DPAD_RIGHT:
        return "right";
    }
    return NULL;
}

static int
dpad_arrow(int code)
{
    switch (code) {
    case BTN_DPAD_UP:
        return KEY_UP;
    case BTN_DPAD_DOWN:
        return KEY_DOWN;
    case BTN_DPAD_LEFT:
        return KEY_LEFT;
    case BTN_DPAD_RIGHT:
        return KEY_RIGHT;
    }
    return 0;
}

static void toggle_osk_mod(struct padd *p, const char *cmd, unsigned bit);

/* FN held: window commands, Tab and Caps Lock (works in Pointer, Keyboard
 * and Menu modes). FN+B is free. */
static void
fn_down(struct padd *p, int code)
{
    switch (code) {
    case PAD_A:
        tap(p, 0, WM_LAYOUT);
        break;
    case PAD_X:
        tap(p, 0, p->scratch_hidden ? WM_SCRATCH_SHOW : WM_SCRATCH_HIDE);
        p->scratch_hidden = !p->scratch_hidden;
        break;
    case PAD_Y:
        tap(p, 0, WM_FULLSCREEN);
        break;
    case BTN_TL2:
        /* Tab; Shift+Tab while Shift is latched or locked on the keyboard */
        hold_key(p, code, (p->osk_mods & OSK_SHIFT) ? KEY_LEFTSHIFT : 0, KEY_TAB);
        if ((p->osk_mods & OSK_SHIFT) && !(p->osk_mods & OSK_SLOCK)) {
            wvkbd(p, "mod shift"); /* a latched Shift is used up */
            p->osk_mods &= ~OSK_SHIFT;
            write_mods(p);
        }
        break;
    case BTN_TR2:
        toggle_osk_mod(p, "mod caps", OSK_CAPS);
        break;
    case BTN_TL:
        tap(p, 0, WM_KILL);
        break;
    case BTN_TR:
        tap(p, 0, WM_NEW_TERM);
        break;
    case BTN_DPAD_LEFT:
        tap(p, KEY_LEFTSHIFT, WMS_MOVE_LEFT);
        break;
    case BTN_DPAD_RIGHT:
        tap(p, KEY_LEFTSHIFT, WMS_MOVE_RIGHT);
        break;
    case BTN_DPAD_UP:
        tap(p, KEY_LEFTSHIFT, WMS_MOVE_UP);
        break;
    case BTN_DPAD_DOWN:
        tap(p, KEY_LEFTSHIFT, WMS_MOVE_DOWN);
        break;
    case BTN_THUMBR:
        tap(p, 0, WM_WINDOWS);
        break;
    case BTN_THUMBL:
        tap(p, KEY_LEFTSHIFT, WMS_OSK_FORCE);
        break;
    case BTN_SELECT:
        tap(p, KEY_LEFTSHIFT, WMS_SHOT);
        break;
    case BTN_START:
        p->game_manual = true;
        update_game(p);
        break;
    }
}

static void
ptr_down(struct padd *p, int code)
{
    if (p->r2) { /* terminal layer */
        switch (code) {
        case PAD_A:
            tap(p, KEY_LEFTCTRL, KEY_C);
            return;
        case PAD_B:
            tap(p, KEY_LEFTCTRL, KEY_D);
            return;
        case PAD_X:
            tap(p, KEY_LEFTCTRL, KEY_Z);
            return;
        case PAD_Y:
            tap(p, KEY_LEFTCTRL, KEY_L);
            return;
        case BTN_DPAD_UP:
            hold_key(p, code, lock_shift(p), KEY_PAGEUP);
            return;
        case BTN_DPAD_DOWN:
            hold_key(p, code, lock_shift(p), KEY_PAGEDOWN);
            return;
        case BTN_DPAD_LEFT:
            hold_key(p, code, lock_shift(p), KEY_HOME);
            return;
        case BTN_DPAD_RIGHT:
            hold_key(p, code, lock_shift(p), KEY_END);
            return;
        }
    }
    if (dpad_arrow(code)) {
        hold_key(p, code, lock_shift(p), dpad_arrow(code));
        return;
    }
    switch (code) {
    case PAD_A:
        hold_btn(p, code, BTN_LEFT);
        break;
    case PAD_B:
        hold_btn(p, code, BTN_RIGHT);
        break;
    case PAD_X:
        hold_btn(p, code, BTN_MIDDLE);
        break;
    case PAD_Y:
        /* Tab is FN+L2; Y ends a shift lock kept from the keyboard */
        if (p->osk_mods & OSK_SLOCK)
            shift_lock_off(p);
        break;
    case BTN_TL:
        tap(p, 0, WM_TAB_PREV);
        break;
    case BTN_TR:
        tap(p, 0, WM_TAB_NEXT);
        break;
    case BTN_THUMBL:
        tap(p, 0, WM_OSK);
        break;
    case BTN_THUMBR:
        tap(p, 0, WM_MENU);
        break;
    case BTN_SELECT:
        hold_key(p, code, 0, KEY_ESC);
        break;
    case BTN_START:
        hold_key(p, code, 0, KEY_ENTER);
        break;
    }
}

static void
toggle_osk_mod(struct padd *p, const char *cmd, unsigned bit)
{
    wvkbd(p, cmd);
    p->osk_mods ^= bit;
    write_mods(p);
}

static void
kbd_down(struct padd *p, int code, uint64_t now)
{
    const char *dir = dpad_word(code);

    if (dir) {
        wvkbd(p, dir);
        p->kbd_repeat_code = code;
        p->kbd_repeat_next_ms = now + (uint64_t)p->conf.repeat_delay_ms;
        return;
    }
    switch (code) {
    case PAD_A:
        hold_wvkbd(p, code);
        /* wvkbd drops latched Shift/Ctrl/Alt after the next key; mirror it.
         * A locked Shift stays. */
        if ((p->osk_mods & (OSK_CTRL | OSK_ALT)) ||
            ((p->osk_mods & OSK_SHIFT) && !(p->osk_mods & OSK_SLOCK))) {
            p->osk_mods &= OSK_CAPS | OSK_SLOCK | ((p->osk_mods & OSK_SLOCK) ? OSK_SHIFT : 0);
            write_mods(p);
        }
        break;
    case PAD_B:
        hold_key(p, code, 0, KEY_BACKSPACE);
        break;
    case PAD_X:
        hold_key(p, code, 0, KEY_SPACE);
        break;
    case PAD_Y:
        if (p->osk_mods & OSK_SLOCK) {
            /* third tap: the lock ends */
            shift_lock_off(p);
            p->y_last_ms = 0;
        } else if ((p->osk_mods & OSK_SHIFT) && p->y_last_ms &&
                   now - p->y_last_ms <= (uint64_t)p->conf.double_tap_ms) {
            /* second tap: the latched Shift becomes a shift lock (Shift
             * stays on after each key, and for the d-pad in pointer mode) */
            wvkbd(p, "shiftlock on");
            p->osk_mods |= OSK_SLOCK;
            write_mods(p);
            p->y_last_ms = 0;
        } else {
            toggle_osk_mod(p, "mod shift", OSK_SHIFT);
            p->y_last_ms = (p->osk_mods & OSK_SHIFT) ? now : 0;
        }
        break;
    case BTN_TL:
        wvkbd(p, "layer prev");
        break;
    case BTN_TR:
        wvkbd(p, "layer next");
        break;
    case BTN_TL2:
        toggle_osk_mod(p, "mod ctrl", OSK_CTRL);
        break;
    case BTN_TR2:
        toggle_osk_mod(p, "mod alt", OSK_ALT);
        break;
    case BTN_THUMBL:
        tap(p, 0, WM_OSK);
        break;
    case BTN_THUMBR:
        tap(p, 0, WM_MENU);
        break;
    case BTN_SELECT:
        hold_key(p, code, 0, KEY_ESC);
        break;
    case BTN_START:
        hold_key(p, code, 0, KEY_ENTER);
        break;
    }
}

static void
menu_down(struct padd *p, int code)
{
    switch (code) {
    case BTN_DPAD_UP:
        hold_key(p, code, 0, KEY_UP);
        break;
    case BTN_DPAD_DOWN:
        hold_key(p, code, 0, KEY_DOWN);
        break;
    case BTN_DPAD_RIGHT:
    case PAD_A:
    case BTN_START:
        tap(p, 0, KEY_ENTER);
        break;
    case BTN_DPAD_LEFT:
    case PAD_B:
    case BTN_SELECT:
        tap(p, 0, KEY_ESC);
        break;
    case BTN_THUMBR:
        /* R3 toggles the menu as in the other modes: it goes to sway (F13),
         * not to the focused window, so it reaches a menu that lost focus
         * or was hidden, and closes one that is open. */
        tap(p, 0, WM_MENU);
        break;
    }
}

void
map_key(struct padd *p, int code, int value, uint64_t now)
{
    bool down = value == 1;

    if (code == KEY_POWER) {
        if (down) {
            p->power_down_ms = now ? now : 1;
            p->power_long_done = false;
        } else if (value == 0) {
            if (p->power_down_ms && !p->power_long_done) {
                if (p->mode == MODE_LOCK)
                    do_unlock(p);
                else
                    do_lock(p);
            }
            p->power_down_ms = 0;
        }
        return;
    }

    if (p->mode == MODE_LOCK) { /* any button wakes; the press is swallowed */
        if (down)
            do_unlock(p);
        return;
    }

    if (code == BTN_MODE) {
        if (value != 2)
            p->fn = down;
        return;
    }

    if (code == KEY_VOLUMEUP || code == KEY_VOLUMEDOWN) {
        if (value == 0)
            return;
        if (p->fn)
            p->out.brightness(p->out.ctx, code == KEY_VOLUMEUP ? 1 : -1);
        else
            tap(p, 0, code);
        return;
    }

    if (value == 2)
        return;

    if (!down) {
        if (code == BTN_TL2)
            p->l2 = false;
        if (code == BTN_TR2)
            p->r2 = false;
        if (p->kbd_repeat_code == code)
            p->kbd_repeat_code = 0;
        release_held(p, code);
        return;
    }

    if (p->mode == MODE_GAME) {
        if (p->fn && code == BTN_START) {
            p->game_manual = false;
            p->game_auto = false; /* until sway focuses another window */
            set_mode(p, base_mode(p));
        }
        return;
    }

    if (p->fn && p->mode != MODE_GAME) {
        fn_down(p, code);
        return;
    }

    if (code == BTN_TL2)
        p->l2 = true;
    if (code == BTN_TR2)
        p->r2 = true;

    switch (p->mode) {
    case MODE_PTR:
        ptr_down(p, code);
        break;
    case MODE_KBD:
        kbd_down(p, code, now);
        break;
    case MODE_MENU:
        menu_down(p, code);
        break;
    default:
        break;
    }
}

/* ---- sticks -------------------------------------------------------------- */

void
map_abs(struct padd *p, int code, int value)
{
    switch (code) {
    case ABS_X:
        p->lx.value = value;
        break;
    case ABS_Y:
        p->ly.value = value;
        break;
    case ABS_RX:
        p->rx.value = value;
        break;
    case ABS_RY:
        p->ry.value = value;
        break;
    }
}

static double
norm(const struct axis *a)
{
    double half = (a->max - a->min) / 2.0;
    double centre = (a->max + a->min) / 2.0;
    double n;

    if (half <= 0)
        return 0;
    n = (a->value - centre) / half;
    return n > 1 ? 1 : n < -1 ? -1 : n;
}

/* Stick deflection with a round dead zone and a squared response curve.
 * Returns 0..1 and the direction in *dx, *dy (unit vector). */
static double
stick(const struct padd *p, const struct axis *ax, const struct axis *ay,
      bool inv_x, bool inv_y, double *dx, double *dy)
{
    double x = norm(ax) * (inv_x ? -1 : 1), y = norm(ay) * (inv_y ? -1 : 1);
    double mag = hypot(x, y), dz = p->conf.deadzone, s;

    if (mag <= dz)
        return 0;
    s = (mag - dz) / (1 - dz);
    if (s > 1)
        s = 1;
    *dx = x / mag;
    *dy = y / mag;
    return s * s;
}

static bool
sticks_live(const struct padd *p)
{
    double dx, dy;
    return stick(p, &p->lx, &p->ly, p->conf.invert_lx, p->conf.invert_ly, &dx, &dy) > 0 || stick(p, &p->rx, &p->ry, p->conf.invert_rx, p->conf.invert_ry, &dx, &dy) > 0;
}

bool
map_wants_tick(const struct padd *p)
{
    if (p->power_down_ms && !p->power_long_done)
        return true;
    if (p->mode == MODE_KBD && p->kbd_repeat_code)
        return true;
    if (p->mode == MODE_PTR || p->mode == MODE_KBD || p->mode == MODE_MENU)
        return sticks_live(p);
    return false;
}

/* Move by the whole-number part of an accumulator, keep the rest. */
static int
take(double *acc)
{
    int n = (int)*acc;
    *acc -= n;
    return n;
}

void
map_tick(struct padd *p, uint64_t now)
{
    double dt = p->last_tick_ms ? (now - p->last_tick_ms) / 1000.0 : 0.01;
    double dx = 0, dy = 0, s;
    bool moved = false;

    p->last_tick_ms = now;
    if (dt > 0.05)
        dt = 0.01; /* first tick after a pause: one normal step, not a jump */

    if (p->power_down_ms && !p->power_long_done &&
        now - p->power_down_ms >= (uint64_t)p->conf.long_press_ms) {
        p->power_long_done = true;
        do_unlock(p);
        tap(p, KEY_LEFTSHIFT, WMS_POWER);
    }

    if (p->mode == MODE_KBD && p->kbd_repeat_code && now >= p->kbd_repeat_next_ms) {
        wvkbd(p, dpad_word(p->kbd_repeat_code));
        p->kbd_repeat_next_ms = now + (uint64_t)p->conf.repeat_ms;
    }

    if (p->mode != MODE_PTR && p->mode != MODE_KBD && p->mode != MODE_MENU)
        return;

    s = stick(p, &p->lx, &p->ly, p->conf.invert_lx, p->conf.invert_ly, &dx, &dy);
    if (s > 0) {
        double v = s * p->conf.pointer_speed * (p->l2 ? p->conf.precise_factor : 1.0) * dt;
        int mx, my;
        p->acc_x += dx * v;
        p->acc_y += dy * v;
        mx = take(&p->acc_x);
        my = take(&p->acc_y);
        if (mx)
            p->out.rel(p->out.ctx, REL_X, mx);
        if (my)
            p->out.rel(p->out.ctx, REL_Y, my);
        moved = mx || my;
    } else {
        p->acc_x = p->acc_y = 0;
    }

    s = stick(p, &p->rx, &p->ry, p->conf.invert_rx, p->conf.invert_ry, &dx, &dy);
    if (s > 0) {
        double v = s * p->conf.scroll_speed * dt;
        int w, hw;
        p->acc_wheel += -dy * v; /* stick up = wheel up (positive) */
        p->acc_hwheel += dx * v;
        w = take(&p->acc_wheel);
        hw = take(&p->acc_hwheel);
        if (w)
            p->out.rel(p->out.ctx, REL_WHEEL, w);
        if (hw)
            p->out.rel(p->out.ctx, REL_HWHEEL, hw);
        moved = moved || w || hw;
    } else {
        p->acc_wheel = p->acc_hwheel = 0;
    }

    if (moved)
        sync(p);
}

/* ---- commands and events from outside ------------------------------------ */

void
map_ctl(struct padd *p, const char *cmd, uint64_t now)
{
    (void)now;
    if (!strcmp(cmd, "mode menu")) {
        if (p->mode == MODE_PTR || p->mode == MODE_KBD) {
            p->menu_return = p->mode;
            set_mode(p, MODE_MENU);
        }
    } else if (!strcmp(cmd, "mode pop")) {
        if (p->mode == MODE_MENU) {
            set_mode(p, p->menu_return);
            update_game(p);
        }
    } else if (!strcmp(cmd, "osk on")) {
        p->osk_shown = true;
        wvkbd(p, "focus on");
        if (p->mode == MODE_PTR)
            set_mode(p, MODE_KBD);
        else if (p->mode == MODE_MENU)
            p->menu_return = MODE_KBD;
    } else if (!strcmp(cmd, "osk off")) {
        /* Latched modifiers end with the keyboard; caps lock and the shift
         * lock stay (the lock keeps working on the d-pad). */
        p->osk_shown = false;
        unlatch_all(p);
        if (p->mode == MODE_KBD)
            set_mode(p, MODE_PTR);
        else if (p->mode == MODE_MENU && p->menu_return == MODE_KBD)
            p->menu_return = MODE_PTR;
    } else if (!strcmp(cmd, "osk restart")) {
        /* A new wvkbd (theme change) starts with no modifiers: give it the
         * locks padd still shows; latched ones are dropped. */
        p->osk_mods &= OSK_CAPS | OSK_SLOCK | ((p->osk_mods & OSK_SLOCK) ? OSK_SHIFT : 0);
        if (p->osk_mods & OSK_CAPS)
            wvkbd(p, "mod caps");
        if (p->osk_mods & OSK_SLOCK)
            wvkbd(p, "shiftlock on");
        write_mods(p);
    } else if (!strcmp(cmd, "lock")) {
        do_lock(p);
    } else if (!strcmp(cmd, "unlock")) {
        do_unlock(p);
    }
}

static bool
is_game(const struct padd *p, const char *name)
{
    if (!name || !*name)
        return false;
    for (int i = 0; i < p->ngames; i++)
        if (!strcmp(p->games[i], name))
            return true;
    return false;
}

void
map_focus(struct padd *p, const char *app_id, const char *wm_class)
{
    p->game_manual = false; /* a manual override ends when focus moves */
    p->game_auto = is_game(p, app_id) || is_game(p, wm_class);
    update_game(p);
}

void
map_ext_kbd(struct padd *p, bool present)
{
    if (present == p->ext_kbd)
        return;
    p->ext_kbd = present;
    p->out.state(p->out.ctx, "btkbd", present ? "1" : NULL);
    if (present && p->osk_shown) {
        const char *argv[] = {"rgb-osk", "hide", NULL};
        p->out.spawn(p->out.ctx, argv);
    }
}
