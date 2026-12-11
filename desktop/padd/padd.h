/* padd -- gamepad daemon for the Powkiddy RGB20SX desktop.
 *
 * Turns the built-in controls into a pointer, keys, window commands for sway
 * and on-screen keyboard navigation, following the control map in
 * docs/requirements.md (requirements IN-1 .. IN-4, OSK-*, GM-*, PWR-1/2).
 *
 * The program is split in two:
 *   map.c   the state machine: button/stick events in, actions out. No I/O,
 *           so it is unit-tested (test_map.c) without devices.
 *   padd.c  the glue: evdev devices, uinput, FIFOs, sway IPC, sysfs.
 */
#ifndef PADD_H
#define PADD_H

#include <stdbool.h>
#include <stdint.h>

enum mode { MODE_PTR, MODE_KBD, MODE_MENU, MODE_GAME, MODE_LOCK };

extern const char *const mode_names[];

struct padd_conf {
    double deadzone;       /* fraction of stick travel ignored around centre */
    double pointer_speed;  /* pixels per second at full tilt */
    double precise_factor; /* pointer speed multiplier while L2 is held */
    double scroll_speed;   /* wheel steps per second at full tilt */
    bool invert_lx, invert_ly, invert_rx, invert_ry; /* flip an axis's direction */
    int long_press_ms;     /* power key: shorter = lock, longer = power menu */
    int double_tap_ms;     /* Y twice within this = shift lock (keyboard mode) */
    int repeat_delay_ms;   /* d-pad held in keyboard mode: first repeat */
    int repeat_ms;         /* ... then one move every this many ms */
    char games_file[256];  /* app_id / class per line: games get game mode */
};

/* Everything the state machine can do. padd.c fills these with real I/O;
 * the tests record the calls. */
struct out {
    void (*key)(void *ctx, int code, int value);   /* virtual keyboard: 1 down, 0 up */
    void (*btn)(void *ctx, int code, int value);   /* virtual pointer buttons */
    void (*rel)(void *ctx, int code, int value);   /* virtual pointer motion / wheel */
    void (*sync)(void *ctx);                       /* end of one batch of events */
    void (*wvkbd)(void *ctx, const char *cmd);     /* line for wvkbd's --ctl FIFO */
    void (*spawn)(void *ctx, const char *const argv[]);
    void (*grab)(void *ctx, bool grabbed);         /* pad + sticks exclusive to padd */
    void (*state)(void *ctx, const char *name, const char *value); /* NULL = remove */
    void (*brightness)(void *ctx, int steps);
    void (*lock)(void *ctx, bool locked);          /* screen off/on + LED */
    void *ctx;
};

enum held_kind { HELD_KEYS, HELD_BTN, HELD_WVKBD };

struct held {
    int pad;           /* pad button code that caused it */
    enum held_kind kind;
    int codes[3];      /* keys pressed in order (released in reverse) */
    int ncodes;
};

struct axis {
    int min, max, flat;
    int value;
};

#define MAX_HELD 16

struct padd {
    struct padd_conf conf;
    struct out out;

    enum mode mode;
    enum mode menu_return; /* where "mode pop" goes back to */
    enum mode lock_return; /* where unlocking goes back to */

    bool osk_shown;
    bool game_manual;  /* FN+Start forced game mode on */
    bool game_auto;    /* the focused window is listed as a game */
    bool ext_kbd;      /* a Bluetooth or USB keyboard is connected */
    bool fn, l2, r2;   /* modifier buttons currently held */
    bool scratch_hidden;
    unsigned osk_mods; /* OSK_* bits latched on the on-screen keyboard */

    uint64_t power_down_ms; /* 0 = power key not held */
    bool power_long_done;
    uint64_t y_last_ms;

    int kbd_repeat_code;    /* d-pad direction held in keyboard mode, 0 = none */
    uint64_t kbd_repeat_next_ms;

    struct axis lx, ly, rx, ry;
    double acc_x, acc_y, acc_wheel, acc_hwheel;
    uint64_t last_tick_ms;

    struct held held[MAX_HELD];
    int nheld;

    char **games;
    int ngames;
};

#define OSK_SHIFT 1u
#define OSK_CAPS 2u
#define OSK_CTRL 4u
#define OSK_ALT 8u
#define OSK_SLOCK 16u /* Shift locked (Y twice): with OSK_SHIFT */

void map_init(struct padd *p, const struct padd_conf *conf, const struct out *out);
void map_conf_defaults(struct padd_conf *c);
int map_conf_load(struct padd_conf *c, const char *path);   /* 0 ok, -1 no file */
int map_games_load(struct padd *p);                          /* number of games */

/* A key/button event from a built-in device. value: 1 down, 0 up, 2 repeat. */
void map_key(struct padd *p, int code, int value, uint64_t now_ms);
/* An absolute-axis event from the sticks. */
void map_abs(struct padd *p, int code, int value);
/* Call every ~10 ms while map_wants_tick() is true. */
void map_tick(struct padd *p, uint64_t now_ms);
bool map_wants_tick(const struct padd *p);
/* One line from padd's control FIFO: "mode menu", "mode pop", "osk on",
 * "osk off", "osk restart", "lock", "unlock". */
void map_ctl(struct padd *p, const char *cmd, uint64_t now_ms);
/* sway focused a window with this app_id or X11 class (either may be NULL). */
void map_focus(struct padd *p, const char *app_id, const char *wm_class);
/* An external keyboard appeared or went away. */
void map_ext_kbd(struct padd *p, bool present);

#endif
