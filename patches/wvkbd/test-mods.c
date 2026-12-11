/* test-mods.c -- unit test for patch 0004's modifier functions
 * (kbd_set_mod, kbd_shift_lock), compiled against stand-ins for wvkbd's
 * structures and the virtual-keyboard protocol. Run by run-mod-test.sh. */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
enum { Shift = 1, CapsLock = 2, Ctrl = 4, Alt = 8 };
enum { WL_KEYBOARD_KEY_STATE_RELEASED = 0, WL_KEYBOARD_KEY_STATE_PRESSED = 1 };
struct zwp_virtual_keyboard_v1 { int dummy; };
struct kbd { uint8_t mods; bool shift_locked; struct zwp_virtual_keyboard_v1 *vkbd; };
static int key_events, mod_events;
static uint32_t last_mods;
static void zwp_virtual_keyboard_v1_key_mods(struct zwp_virtual_keyboard_v1 *v, uint32_t t, uint32_t m, int s) {
    (void)v; (void)t; (void)m; (void)s; key_events++;
}
static void zwp_virtual_keyboard_v1_modifiers(struct zwp_virtual_keyboard_v1 *v, uint32_t d, uint32_t l, uint32_t k, uint32_t g) {
    (void)v; (void)l; (void)k; (void)g; last_mods = d; mod_events++;
}
void kbd_set_mod(struct kbd *kb, uint8_t code, bool on, uint32_t time);
#include "mods_extract.c"

static int fails, checks;
static void check(bool ok, const char *what) {
    checks++;
    if (!ok) { printf("FAIL %s\n", what); fails++; }
}
/* What kbd_unpress_key decides after an ordinary key: Shift drops unless locked. */
static void type_key(struct kbd *kb) {
    bool unlatch_shift = (kb->mods & Shift) == Shift && !kb->shift_locked;
    if (unlatch_shift) kb->mods ^= Shift;
}

int main(void) {
    struct zwp_virtual_keyboard_v1 v;
    struct kbd kb = {0, false, &v};

    kbd_set_mod(&kb, Shift, true, 0);
    check(kb.mods == Shift && last_mods == Shift, "latched Shift is on and sent");
    type_key(&kb);
    check(kb.mods == 0, "latched Shift ends after one key");

    kbd_set_mod(&kb, Shift, true, 0);
    kbd_shift_lock(&kb, true, 0);
    check(kb.mods == Shift && kb.shift_locked, "latched Shift becomes a lock");
    type_key(&kb); type_key(&kb);
    check(kb.mods == Shift, "locked Shift stays after keys");
    kbd_shift_lock(&kb, false, 0);
    check(kb.mods == 0 && !kb.shift_locked && last_mods == 0, "unlock turns Shift off");

    kbd_shift_lock(&kb, true, 0);
    check(kb.mods == Shift && kb.shift_locked, "lock from nothing turns Shift on");
    kbd_set_mod(&kb, Shift, false, 0);
    check(!kb.shift_locked, "Shift off ends the lock");

    int before = key_events;
    kbd_set_mod(&kb, CapsLock, true, 0);
    kbd_set_mod(&kb, CapsLock, true, 0);
    check(kb.mods == CapsLock && key_events == before + 1, "setting caps twice sends it once");
    kbd_set_mod(&kb, CapsLock, false, 0);
    check(kb.mods == 0, "caps off");

    printf("%d checks, %d failed\n", checks, fails);
    return fails != 0;
}
