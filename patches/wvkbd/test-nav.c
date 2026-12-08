#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
enum key_type { Pad = 0, Code, Mod, Copy, Layout, BackLayer, NextLayer, Compose, EndRow, Last };
enum key_draw_type { None = 0, Unpress, Press, Swipe };
typedef union { uint8_t bgra[4]; uint32_t color; } Color;
struct clr_scheme { Color high; Color bg; };
struct key { const char *label; enum key_type type; uint32_t code; uint8_t scheme; uint32_t x, y, w, h; };
struct layout { struct key *keys; };
struct drwsurf { int dummy; };
struct kbd { struct layout *layout; struct key *focus; bool focus_visible; uint8_t mods; uint8_t compose;
             struct clr_scheme *schemes; struct drwsurf *surf; };
#define KBD_FOCUS_RING 3
static int draws;
void kbd_draw_key(struct kbd *kb, struct key *k, enum key_draw_type t) { (void)kb; (void)k; (void)t; draws++; }
/* The last full-cell clear, to check the old key loses its focus ring. */
static uint32_t fill_x, fill_y, fill_w, fill_h;
void drw_fill_rectangle(struct drwsurf *d, Color c, uint32_t x, uint32_t y, uint32_t w, uint32_t h, int r) {
    (void)d; (void)c; (void)r; fill_x = x; fill_y = y; fill_w = w; fill_h = h;
}
struct key *kbd_get_key(struct kbd *kb, uint32_t x, uint32_t y) {
    for (struct key *k = kb->layout->keys; k->type != Last; k++)
        if (k->type != EndRow && k->type != Pad && x >= k->x && y >= k->y && x < k->x + k->w && y < k->y + k->h) return k;
    return NULL;
}
void kbd_focus_reset(struct kbd *kb);
#include "nav_extract.c"
/* Layout like the design mockup: 3 rows of 10 keys (64 px + 6 gap), last row wide keys */
static struct key keys[64];
static int nk;
static void add(const char *l, enum key_type t, uint32_t x, uint32_t y, uint32_t w) { keys[nk++] = (struct key){l, t, 0, 0, x, y, w, 52}; }
static int fails;
static void expect(struct kbd *kb, const char *move, int dx, int dy, const char *want) {
    struct key *old = kb->focus;
    fill_w = fill_h = 0;
    kbd_focus_move(kb, dx, dy);
    const char *got = kb->focus ? kb->focus->label : "(null)";
    if (strcmp(got, want)) { printf("FAIL %-6s -> %s (wanted %s)\n", move, got, want); fails++; }
    else printf("ok   %-6s -> %s\n", move, got);
    if (old && kb->focus != old &&
        (fill_x != old->x || fill_y != old->y || fill_w != old->w || fill_h != old->h)) {
        printf("FAIL %-6s: old key %s not cleared (ring would stay)\n", move, old->label); fails++;
    }
}
int main(void) {
    const char *rows[3] = {"qwertyuiop", "asdfghjkl-", "^zxcvbnm./"};
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 10; c++) { char *l = malloc(2); l[0] = rows[r][c]; l[1] = 0; add(l, Code, c * 70, r * 58, 64); }
        add("", EndRow, 0, 0, 0);
    }
    add("pad", Pad, 0, 174, 20);
    add("ctrl", Mod, 20, 174, 76); add("alt", Mod, 102, 174, 76); add("tab", Code, 184, 174, 76);
    add("space", Code, 266, 174, 236); add("bksp", Code, 508, 174, 100); add("enter", Code, 614, 174, 76);
    add("", EndRow, 0, 0, 0); add("", Last, 0, 0, 0);
    struct layout lay = { keys };
    struct clr_scheme sch = { .high = {.color = 0xff00ff}, .bg = {.color = 0} };
    struct drwsurf surf;
    struct kbd kb = { &lay, NULL, false, 0, 0, &sch, &surf };
    kbd_focus_reset(&kb);
    printf("start on %s\n", kb.focus->label);
    expect(&kb, "right", 1, 0, "w");
    expect(&kb, "left", -1, 0, "q");
    expect(&kb, "left", -1, 0, "p");      /* wraps to row end */
    expect(&kb, "right", 1, 0, "q");      /* wraps back */
    expect(&kb, "down", 0, 1, "a");
    expect(&kb, "down", 0, 1, "^");
    expect(&kb, "down", 0, 1, "ctrl");    /* pad is skipped */
    expect(&kb, "down", 0, 1, "q");       /* wraps to top row */
    expect(&kb, "up", 0, -1, "ctrl");     /* wraps to bottom row */
    expect(&kb, "right", 1, 0, "alt");
    expect(&kb, "right", 1, 0, "tab");
    expect(&kb, "right", 1, 0, "space");
    expect(&kb, "up", 0, -1, "b");        /* space centre x=384, 'b' centre 382 */
    expect(&kb, "up", 0, -1, "h");
    expect(&kb, "right", 1, 0, "j");
    for (int i = 0; i < 2; i++) kbd_focus_move(&kb, 1, 0);   /* k l */
    expect(&kb, "right", 1, 0, "-");
    expect(&kb, "right", 1, 0, "a");      /* wraps */
    expect(&kb, "left", -1, 0, "-");      /* wraps back */
    expect(&kb, "down", 0, 1, "/");
    expect(&kb, "down", 0, 1, "enter");   /* nearest wide key below */
    expect(&kb, "left", -1, 0, "bksp");
    printf("%s, %d redraws\n", fails ? "FAILED" : "all passed", draws);
    return fails != 0;
}
