/* test_map.c -- unit tests for padd's control map (map.c).
 *
 * Every call map.c makes through struct out is recorded as one short line
 * ("key 183 1", "wvkbd up", "state mode KBD", ...). Each test feeds events and
 * compares the recorded lines (sync calls left out) with what the control map
 * in docs/requirements.md says should happen.
 *
 * Build and run: make test
 */
#include "padd.h"

#include <linux/input-event-codes.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

static char logbuf[8192];
static int failures, checks;

static void
logf_(const char *fmt, ...)
{
    va_list ap;
    size_t n = strlen(logbuf);
    va_start(ap, fmt);
    vsnprintf(logbuf + n, sizeof logbuf - n, fmt, ap);
    va_end(ap);
    n = strlen(logbuf);
    if (n + 1 < sizeof logbuf) {
        logbuf[n] = '|';
        logbuf[n + 1] = '\0';
    }
}

static void o_key(void *c, int code, int v) { (void)c; logf_("key %d %d", code, v); }
static void o_btn(void *c, int code, int v) { (void)c; logf_("btn %d %d", code, v); }
static void o_rel(void *c, int code, int v) { (void)c; logf_("rel %d %d", code, v); }
static void o_sync(void *c) { (void)c; }
static void o_wvkbd(void *c, const char *cmd) { (void)c; logf_("wvkbd %s", cmd); }
static void o_spawn(void *c, const char *const argv[]) { (void)c; logf_("spawn %s %s", argv[0], argv[1]); }
static void o_grab(void *c, bool g) { (void)c; logf_("grab %d", g); }
static void o_state(void *c, const char *n, const char *v) { (void)c; logf_("state %s %s", n, v ? v : "-"); }
static void o_bright(void *c, int s) { (void)c; logf_("bright %d", s); }
static void o_lock(void *c, bool l) { (void)c; logf_("lock %d", l); }

static const struct out rec = {o_key, o_btn, o_rel, o_sync, o_wvkbd, o_spawn, o_grab, o_state, o_bright, o_lock, NULL};

static struct padd P;
static uint64_t now = 1000;

static void
fresh(void)
{
    struct padd_conf c;
    map_conf_defaults(&c);
    map_init(&P, &c, &rec);
    static char *games[] = {"nethack", "SuperTux"};
    P.games = games;
    P.ngames = 2;
    now = 1000;
    logbuf[0] = '\0';
}

static void clear(void) { logbuf[0] = '\0'; }
static void down(int code) { map_key(&P, code, 1, now); }
static void up(int code) { map_key(&P, code, 0, now); }
static void press(int code) { down(code); up(code); }

#define EXPECT(what, want)                                                         \
    do {                                                                           \
        checks++;                                                                  \
        if (strcmp(logbuf, want)) {                                                \
            failures++;                                                            \
            printf("FAIL %s\n  want: %s\n  got:  %s\n", what, want, logbuf);       \
        }                                                                          \
        clear();                                                                   \
    } while (0)

#define TRUE(what, cond)                                                           \
    do {                                                                           \
        checks++;                                                                  \
        if (!(cond)) {                                                             \
            failures++;                                                            \
            printf("FAIL %s\n", what);                                             \
        }                                                                          \
    } while (0)

/* Sum of all "rel <code> <n>" lines in the log, then clear it. */
static int
sum_rel(int code)
{
    int total = 0, c, v;
    char *q = logbuf;
    while ((q = strstr(q, "rel ")) && sscanf(q, "rel %d %d", &c, &v) == 2) {
        if (c == code)
            total += v;
        q += 4;
    }
    clear();
    return total;
}

static void
test_pointer_mode(void)
{
    fresh();
    EXPECT("init writes mode", "");
    down(BTN_DPAD_UP);
    EXPECT("d-pad up holds Up", "key 103 1|");
    up(BTN_DPAD_UP);
    EXPECT("d-pad up release", "key 103 0|");
    down(BTN_EAST);
    up(BTN_EAST);
    EXPECT("A = left click, held", "btn 272 1|btn 272 0|");
    press(BTN_SOUTH);
    EXPECT("B = right click", "btn 273 1|btn 273 0|");
    press(BTN_NORTH);
    EXPECT("X = middle click", "btn 274 1|btn 274 0|");
    press(BTN_WEST);
    EXPECT("Y does nothing without a shift lock (Tab is FN+L2)", "");
    press(BTN_TL);
    EXPECT("L1 = previous tab (F15)", "key 185 1|key 185 0|");
    press(BTN_TR);
    EXPECT("R1 = next tab (F16)", "key 186 1|key 186 0|");
    press(BTN_THUMBR);
    EXPECT("R3 = root menu (F13)", "key 183 1|key 183 0|");
    press(BTN_THUMBL);
    EXPECT("L3 = keyboard toggle (F14)", "key 184 1|key 184 0|");
    press(BTN_SELECT);
    EXPECT("Select = Esc", "key 1 1|key 1 0|");
    press(BTN_START);
    EXPECT("Start = Enter", "key 28 1|key 28 0|");
}

static void
test_terminal_layer(void)
{
    fresh();
    clear();
    down(BTN_TR2);
    EXPECT("R2 alone sends nothing", "");
    press(BTN_EAST);
    EXPECT("R2+A = Ctrl+C", "key 29 1|key 46 1|key 46 0|key 29 0|");
    press(BTN_SOUTH);
    EXPECT("R2+B = Ctrl+D", "key 29 1|key 32 1|key 32 0|key 29 0|");
    press(BTN_NORTH);
    EXPECT("R2+X = Ctrl+Z", "key 29 1|key 44 1|key 44 0|key 29 0|");
    press(BTN_WEST);
    EXPECT("R2+Y = Ctrl+L", "key 29 1|key 38 1|key 38 0|key 29 0|");
    down(BTN_DPAD_UP);
    up(BTN_TR2); /* letting go of R2 first must still release PgUp */
    up(BTN_DPAD_UP);
    EXPECT("R2+Up = PgUp, released correctly", "key 104 1|key 104 0|");
    press(BTN_DPAD_RIGHT);
    EXPECT("after R2 released, Right = arrow", "key 106 1|key 106 0|");
}

static void
test_fn_layer(void)
{
    fresh();
    clear();
    down(BTN_MODE);
    press(BTN_EAST);
    EXPECT("FN+A = layout toggle (F17)", "key 187 1|key 187 0|");
    press(BTN_SOUTH);
    EXPECT("FN+B is free", "");
    press(BTN_NORTH);
    press(BTN_NORTH);
    EXPECT("FN+X hides then shows (F19, F20)", "key 189 1|key 189 0|key 190 1|key 190 0|");
    press(BTN_WEST);
    EXPECT("FN+Y = fullscreen (F21)", "key 191 1|key 191 0|");
    press(BTN_TL2);
    EXPECT("FN+L2 = Tab", "key 15 1|key 15 0|");
    press(BTN_TR2);
    EXPECT("FN+R2 = caps lock on", "wvkbd mod caps|state mods CAPS|");
    press(BTN_TR2);
    EXPECT("FN+R2 again = caps lock off", "wvkbd mod caps|state mods -|");
    press(BTN_TL);
    EXPECT("FN+L1 = close the tab (F18)", "key 188 1|key 188 0|");
    press(BTN_TR);
    EXPECT("FN+R1 = new terminal (F22)", "key 192 1|key 192 0|");
    press(BTN_DPAD_LEFT);
    EXPECT("FN+Left = move left (Shift+F15)", "key 42 1|key 185 1|key 185 0|key 42 0|");
    press(BTN_DPAD_DOWN);
    EXPECT("FN+Down = move down (Shift+F18)", "key 42 1|key 188 1|key 188 0|key 42 0|");
    press(BTN_THUMBR);
    EXPECT("FN+R3 = window list (F24)", "key 194 1|key 194 0|");
    press(BTN_THUMBL);
    EXPECT("FN+L3 = force keyboard (Shift+F21)", "key 42 1|key 191 1|key 191 0|key 42 0|");
    press(BTN_SELECT);
    EXPECT("FN+Select = screenshot (Shift+F19)", "key 42 1|key 189 1|key 189 0|key 42 0|");
    map_key(&P, KEY_VOLUMEUP, 1, now);
    map_key(&P, KEY_VOLUMEUP, 0, now);
    map_key(&P, KEY_VOLUMEDOWN, 1, now);
    EXPECT("FN+Vol = brightness", "bright 1|bright -1|");
    up(BTN_MODE);
    TRUE("FN+L2 must not leave precise pointer on", !P.l2);
}

static void
test_volume(void)
{
    fresh();
    clear();
    map_key(&P, KEY_VOLUMEUP, 1, now);
    map_key(&P, KEY_VOLUMEUP, 2, now);
    map_key(&P, KEY_VOLUMEUP, 0, now);
    EXPECT("Vol+ press and autorepeat each tap the key",
           "key 115 1|key 115 0|key 115 1|key 115 0|");
}

static void
test_keyboard_mode(void)
{
    fresh();
    clear();
    map_ctl(&P, "osk on", now);
    EXPECT("osk on: focus ring + mode KBD", "wvkbd focus on|state mode KBD|");
    press(BTN_DPAD_RIGHT);
    EXPECT("d-pad moves the focus ring", "wvkbd right|");
    down(BTN_EAST);
    up(BTN_EAST);
    EXPECT("A presses and releases the focused key, with a click", "wvkbd press|spawn rgb-sound key|wvkbd release|");
    press(BTN_SOUTH);
    EXPECT("B = Backspace", "key 14 1|key 14 0|");
    press(BTN_NORTH);
    EXPECT("X = Space", "key 57 1|key 57 0|");
    press(BTN_TL);
    press(BTN_TR);
    EXPECT("L1/R1 switch layers", "wvkbd layer prev|wvkbd layer next|");
    press(BTN_TL2);
    EXPECT("L2 latches Ctrl", "wvkbd mod ctrl|state mods CTRL|");
    press(BTN_EAST);
    EXPECT("typing a key drops the latched Ctrl", "wvkbd press|spawn rgb-sound key|state mods -|wvkbd release|");
    press(BTN_WEST);
    EXPECT("Y = shift", "wvkbd mod shift|state mods SHIFT|");
    now += 200;
    press(BTN_WEST);
    EXPECT("Y twice quickly = shift lock", "wvkbd shiftlock on|state mods SHIFT LOCK|");
    press(BTN_EAST);
    EXPECT("typing keeps the shift lock", "wvkbd press|spawn rgb-sound key|wvkbd release|");
    now += 1000;
    press(BTN_WEST);
    EXPECT("Y again ends the shift lock", "wvkbd shiftlock off|state mods -|");
    press(BTN_WEST);
    now += 1000;
    press(BTN_WEST);
    EXPECT("Y, then Y after a pause: Shift on and off", "wvkbd mod shift|state mods SHIFT|wvkbd mod shift|state mods -|");
    press(BTN_WEST);
    down(BTN_MODE);
    press(BTN_TL2);
    up(BTN_MODE);
    EXPECT("latched Shift + FN+L2 = Shift+Tab, Shift used up",
           "wvkbd mod shift|state mods SHIFT|key 42 1|key 15 1|wvkbd mod shift|state mods -|key 15 0|key 42 0|");
    press(BTN_START);
    press(BTN_SELECT);
    EXPECT("Start/Select = Enter/Esc", "key 28 1|key 28 0|key 1 1|key 1 0|");
    press(BTN_THUMBL);
    EXPECT("L3 asks sway to toggle the keyboard", "key 184 1|key 184 0|");
    map_ctl(&P, "osk off", now);
    EXPECT("osk off: back to pointer", "state mods -|state mode PTR|");
}

/* The shift lock outlives the keyboard: the d-pad selects in pointer mode,
 * and Y there ends it. Caps lock and the lock survive "osk off"; latched
 * Ctrl does not. A restarted wvkbd gets the locks again. */
static void
test_shift_lock(void)
{
    fresh();
    map_ctl(&P, "osk on", now);
    press(BTN_TL2);
    press(BTN_WEST);
    now += 100;
    press(BTN_WEST);
    down(BTN_MODE);
    press(BTN_TR2);
    up(BTN_MODE);
    clear();
    map_ctl(&P, "osk off", now);
    EXPECT("osk off drops latched Ctrl, keeps the shift lock and caps",
           "wvkbd mod ctrl|state mods SHIFT LOCK CAPS|state mode PTR|");
    press(BTN_DPAD_RIGHT);
    EXPECT("pointer mode: Right with the lock = Shift+Right", "key 42 1|key 106 1|key 106 0|key 42 0|");
    down(BTN_TR2);
    press(BTN_DPAD_RIGHT);
    up(BTN_TR2);
    EXPECT("R2+Right with the lock = Shift+End", "key 42 1|key 107 1|key 107 0|key 42 0|");
    down(BTN_MODE);
    press(BTN_TL2);
    up(BTN_MODE);
    EXPECT("FN+L2 with the lock = Shift+Tab, lock stays", "key 42 1|key 15 1|key 15 0|key 42 0|");
    map_ctl(&P, "osk restart", now);
    EXPECT("osk restart gives the new wvkbd the locks",
           "wvkbd mod caps|wvkbd shiftlock on|state mods SHIFT LOCK CAPS|");
    press(BTN_WEST);
    EXPECT("pointer mode: Y ends the lock", "wvkbd shiftlock off|state mods CAPS|");
    press(BTN_DPAD_RIGHT);
    EXPECT("then Right is plain again", "key 106 1|key 106 0|");
}

static void
test_keyboard_repeat(void)
{
    fresh();
    map_ctl(&P, "osk on", now);
    clear();
    down(BTN_DPAD_DOWN);
    TRUE("held d-pad wants ticks", map_wants_tick(&P));
    now += 300;
    map_tick(&P, now);
    EXPECT("no repeat before the delay", "wvkbd down|");
    now += 150;
    map_tick(&P, now);
    now += 110;
    map_tick(&P, now);
    EXPECT("repeats after the delay", "wvkbd down|wvkbd down|");
    up(BTN_DPAD_DOWN);
    TRUE("released d-pad stops ticks", !map_wants_tick(&P));
}

static void
test_menu_mode(void)
{
    fresh();
    clear();
    map_ctl(&P, "mode menu", now);
    EXPECT("menu mode", "state mode MENU|");
    press(BTN_DPAD_DOWN);
    EXPECT("Down = arrow", "key 108 1|key 108 0|");
    press(BTN_DPAD_RIGHT);
    press(BTN_EAST);
    EXPECT("Right and A = Enter", "key 28 1|key 28 0|key 28 1|key 28 0|");
    press(BTN_DPAD_LEFT);
    press(BTN_SOUTH);
    press(BTN_SELECT);
    EXPECT("Left, B, Select = Esc", "key 1 1|key 1 0|key 1 1|key 1 0|key 1 1|key 1 0|");
    press(BTN_THUMBR);
    EXPECT("R3 = menu toggle (F13), also in menu mode", "key 183 1|key 183 0|");
    press(BTN_NORTH);
    EXPECT("X does nothing in menus", "");
    map_ctl(&P, "mode pop", now);
    EXPECT("pop back to pointer", "state mode PTR|");

    map_ctl(&P, "osk on", now);
    map_ctl(&P, "mode menu", now);
    clear();
    map_ctl(&P, "mode pop", now);
    EXPECT("pop back to keyboard when it was shown", "state mode KBD|");
}

static void
test_game_mode(void)
{
    fresh();
    clear();
    map_focus(&P, "foot", NULL);
    EXPECT("non-game focus: nothing", "");
    map_focus(&P, "nethack", NULL);
    EXPECT("game focus: release grab, mode GAME", "grab 0|state mode GAME|");
    press(BTN_EAST);
    press(BTN_DPAD_UP);
    EXPECT("game mode: pad goes to the game only", "");
    map_key(&P, KEY_VOLUMEDOWN, 1, now);
    EXPECT("volume still works in game mode", "key 114 1|key 114 0|");
    down(BTN_MODE);
    press(BTN_START);
    up(BTN_MODE);
    EXPECT("FN+Start leaves game mode", "grab 1|state mode PTR|");
    map_focus(&P, "foot", NULL);
    map_focus(&P, NULL, "SuperTux");
    EXPECT("X11 class also counts", "grab 0|state mode GAME|");
    map_focus(&P, "foot", NULL);
    EXPECT("focus leaves the game", "grab 1|state mode PTR|");
    down(BTN_MODE);
    press(BTN_START);
    up(BTN_MODE);
    EXPECT("FN+Start forces game mode", "grab 0|state mode GAME|");
}

static void
test_power_and_lock(void)
{
    fresh();
    clear();
    down(BTN_EAST); /* holding a click while locking must not leave it stuck */
    map_key(&P, KEY_POWER, 1, now);
    now += 200;
    map_key(&P, KEY_POWER, 0, now);
    EXPECT("short power: release held, lock", "btn 272 1|btn 272 0|state mode LOCK|lock 1|");
    up(BTN_EAST);
    press(BTN_DPAD_UP);
    EXPECT("locked: first button only wakes", "lock 0|state mode PTR|");
    press(BTN_DPAD_UP);
    EXPECT("after wake buttons work", "key 103 1|key 103 0|");

    map_key(&P, KEY_POWER, 1, now);
    TRUE("power held wants ticks", map_wants_tick(&P));
    now += 500;
    map_tick(&P, now);
    EXPECT("not long yet", "");
    now += 400;
    map_tick(&P, now);
    EXPECT("long power: power menu (Shift+F20)", "key 42 1|key 190 1|key 190 0|key 42 0|");
    map_key(&P, KEY_POWER, 0, now);
    EXPECT("release after long press doesn't lock", "");

    map_ctl(&P, "lock", now);
    map_key(&P, KEY_POWER, 1, now);
    map_key(&P, KEY_POWER, 0, now + 100);
    EXPECT("menu lock, then power short unlocks", "state mode LOCK|lock 1|lock 0|state mode PTR|");
}

static void
test_sticks(void)
{
    fresh();
    clear();
    TRUE("centred sticks: no ticks", !map_wants_tick(&P));
    map_abs(&P, ABS_X, 1023); /* full right */
    TRUE("deflected stick wants ticks", map_wants_tick(&P));
    for (int t = 1000; t < 1100; t += 10)
        map_tick(&P, (uint64_t)t);
    {
        int px = sum_rel(REL_X);
        TRUE("full right for 100 ms moves ~90 px at 900 px/s", px >= 88 && px <= 90);
    }
    down(BTN_TL2);
    for (int t = 1100; t < 1200; t += 10)
        map_tick(&P, (uint64_t)t);
    {
        int px = sum_rel(REL_X);
        TRUE("L2 held: quarter speed, ~22 px in 100 ms", px >= 21 && px <= 23);
    }
    up(BTN_TL2);
    map_abs(&P, ABS_X, 511 + 40); /* inside the dead zone */
    map_tick(&P, 1210);
    EXPECT("dead zone: no motion", "");
    map_abs(&P, ABS_X, 511);
    map_abs(&P, ABS_Y, 1023); /* left stick: the device reports up as max */
    for (int t = 1220; t <= 1310; t += 10)
        map_tick(&P, (uint64_t)t);
    {
        int py = sum_rel(REL_Y);
        TRUE("left stick up (invert_ly) moves the pointer up", py <= -88 && py >= -90);
    }
    P.conf.invert_ly = false;
    for (int t = 1320; t <= 1410; t += 10)
        map_tick(&P, (uint64_t)t);
    {
        int py = sum_rel(REL_Y);
        TRUE("invert_ly = 0: same reading moves it down", py >= 88 && py <= 90);
    }
    P.conf.invert_ly = true;
    map_abs(&P, ABS_Y, 511);
    map_tick(&P, 1420);
    clear();
    map_abs(&P, ABS_RY, 1023); /* right stick full up (reported as max) */
    for (int t = 1430; t <= 1530; t += 10)
        map_tick(&P, (uint64_t)t);
    EXPECT("right stick up scrolls up ~1.5 steps in 100 ms", "rel 8 1|");
    map_abs(&P, ABS_RY, 511);
    map_focus(&P, "nethack", NULL);
    map_abs(&P, ABS_X, 1023);
    clear();
    TRUE("game mode: sticks don't tick", !map_wants_tick(&P));
}

static void
test_ext_keyboard(void)
{
    fresh();
    map_ctl(&P, "osk on", now);
    clear();
    map_ext_kbd(&P, true);
    EXPECT("keyboard arrives while OSK shown: hide it", "state btkbd 1|spawn rgb-osk hide|");
    map_ext_kbd(&P, false);
    EXPECT("keyboard leaves", "state btkbd -|");
}

static void
test_conf(void)
{
    struct padd_conf c;
    FILE *f = fopen("/tmp/padd-test.conf", "w");
    fputs("# test\npointer_speed = 1200\ndeadzone=0.2 # comment\ngames_file = /tmp/g\n", f);
    fclose(f);
    map_conf_defaults(&c);
    TRUE("conf loads", map_conf_load(&c, "/tmp/padd-test.conf") == 0);
    TRUE("pointer_speed read", c.pointer_speed == 1200);
    TRUE("deadzone read with trailing comment", c.deadzone > 0.199 && c.deadzone < 0.201);
    TRUE("games_file read", !strcmp(c.games_file, "/tmp/g"));
    TRUE("missing conf is not an error for defaults", map_conf_load(&c, "/nonexistent") == -1);
}

int
main(void)
{
    test_pointer_mode();
    test_terminal_layer();
    test_fn_layer();
    test_volume();
    test_keyboard_mode();
    test_shift_lock();
    test_keyboard_repeat();
    test_menu_mode();
    test_game_mode();
    test_power_and_lock();
    test_sticks();
    test_ext_keyboard();
    test_conf();
    printf("%d checks, %d failed\n", checks, failures);
    return failures != 0;
}
