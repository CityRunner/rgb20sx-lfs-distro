/* test-layout.c -- check the RGB20SX wvkbd layout without Wayland.
 *
 * Built by run-layout-test.sh, which provides wvkbd's real keyboard.h,
 * config.rgb20sx.h, layout.rgb20sx.h and the functions below copied out of
 * the patched keyboard.c (kbd_extract.c):
 *   kbd_get_rows, kbd_init_layout, kbd_get_row_length, kbd_get_key,
 *   kbd_switch_layout, kbd_cycle_layer, kbd_focusable .. kbd_focus_move.
 *
 * Checks: every layer has the same row grid; every key fits on the 720 px
 * panel; every symbol key types exactly the character it shows (US keymap,
 * with and without a latched Shift); OSK-2 symbols are on the Symbols layer
 * with no Shift needed, beside a numpad; the control FIFO's layer cycle
 * ignores latched modifiers; d-pad moves land where expected.
 */
#include <linux/input-event-codes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "keyboard.h"
#include "config.h"

/* ---- stand-ins for drawing and Wayland ---------------------------------- */
static int draws, keymaps;
void kbd_draw_key(struct kbd *kb, struct key *k, enum key_draw_type t) { (void)kb; (void)k; (void)t; draws++; }
void kbd_draw_layout(struct kbd *kb) { (void)kb; draws++; }
void drw_fill_rectangle(struct drwsurf *ds, Color c, uint32_t x, uint32_t y, uint32_t w, uint32_t h, int r)
{ (void)ds; (void)c; (void)x; (void)y; (void)w; (void)h; (void)r; }
void create_and_upload_keymap(struct kbd *kb, const char *name, uint32_t u) { (void)kb; (void)name; (void)u; keymaps++; }

#include "kbd_extract.c"

/* ---- US keymap: what a keycode types, plain and shifted ------------------ */
static const struct { int code; char plain, shifted; } us[] = {
    {KEY_1,'1','!'},{KEY_2,'2','@'},{KEY_3,'3','#'},{KEY_4,'4','$'},{KEY_5,'5','%'},
    {KEY_6,'6','^'},{KEY_7,'7','&'},{KEY_8,'8','*'},{KEY_9,'9','('},{KEY_0,'0',')'},
    {KEY_MINUS,'-','_'},{KEY_EQUAL,'=','+'},{KEY_LEFTBRACE,'[','{'},{KEY_RIGHTBRACE,']','}'},
    {KEY_SEMICOLON,';',':'},{KEY_APOSTROPHE,'\'','"'},{KEY_GRAVE,'`','~'},
    {KEY_BACKSLASH,'\\','|'},{KEY_COMMA,',','<'},{KEY_DOT,'.','>'},{KEY_SLASH,'/','?'},
    {KEY_Q,'q','Q'},{KEY_W,'w','W'},{KEY_E,'e','E'},{KEY_R,'r','R'},{KEY_T,'t','T'},
    {KEY_Y,'y','Y'},{KEY_U,'u','U'},{KEY_I,'i','I'},{KEY_O,'o','O'},{KEY_P,'p','P'},
    {KEY_A,'a','A'},{KEY_S,'s','S'},{KEY_D,'d','D'},{KEY_F,'f','F'},{KEY_G,'g','G'},
    {KEY_H,'h','H'},{KEY_J,'j','J'},{KEY_K,'k','K'},{KEY_L,'l','L'},
    {KEY_Z,'z','Z'},{KEY_X,'x','X'},{KEY_C,'c','C'},{KEY_V,'v','V'},{KEY_B,'b','B'},
    {KEY_N,'n','N'},{KEY_M,'m','M'},
};

/* The character a Code key types, following kbd_press_key's modifier rule:
 * code_mod with reset_mod sends exactly code_mod, otherwise mods ^ code_mod. */
static int typed(const struct key *k, uint8_t mods)
{
    uint8_t m = k->code_mod ? (k->reset_mod ? k->code_mod : (mods ^ k->code_mod)) : mods;
    for (size_t i = 0; i < sizeof us / sizeof us[0]; i++)
        if (us[i].code == (int)k->code)
            return (m & Shift) ? us[i].shifted : us[i].plain;
    return -1; /* not a character key (Tab, arrows, F-keys...) */
}

static int fails, checks;
#define CHECK(cond, ...) do { checks++; if (!(cond)) { fails++; printf("FAIL "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static struct key *find(struct layout *l, const char *label)
{
    for (struct key *k = l->keys; k->type != Last; k++)
        if (k->type != EndRow && !strcmp(k->label, label))
            return k;
    return NULL;
}

static void expect_move(struct kbd *kb, int dx, int dy, const char *want)
{
    kbd_focus_move(kb, dx, dy);
    const char *got = kb->focus ? kb->focus->label : "(null)";
    CHECK(!strcmp(got, want), "move %+d,%+d on %s: got '%s', wanted '%s'",
          dx, dy, kb->layout->name, got, want);
}

int main(void)
{
    const uint32_t W = 720, H = 300;
    struct kbd kb;
    memset(&kb, 0, sizeof kb);
    kb.layouts = layouts;
    kb.layers = layers;
    kb.landscape_layers = landscape_layers;
    kb.schemes = schemes;
    kb.layout = &layouts[layers[0]];

    /* ---- geometry ---- */
    for (int i = 0; i < NumLayouts; i++)
        kbd_init_layout(&layouts[i], W, H);
    for (int li = 0; layers[li] != NumLayouts; li++) {
        struct layout *l = &layouts[layers[li]];
        CHECK(layers[li] == landscape_layers[li], "landscape layer %d differs", li);
        CHECK((int)layers[li] == li, "layout %s id %d is not its layer index %d", l->name, layers[li], li);
        CHECK(kbd_get_rows(l) == 5, "%s has %d rows, want 5", l->name, kbd_get_rows(l));
        uint32_t row_end = 0, rows = 0;
        for (struct key *k = l->keys;; k++) {
            if (k->type == EndRow || k->type == Last) {
                CHECK(row_end == W, "%s row %u ends at %u px, want %u", l->name, rows, row_end, W);
                rows++;
                if (k->type == Last)
                    break;
                continue;
            }
            CHECK(k->label && *k->label, "%s: key with empty label", l->name);
            CHECK(k->x + k->w <= W && k->y + k->h <= H, "%s '%s' off the surface", l->name, k->label);
            CHECK(k->w >= 50, "%s '%s' only %u px wide", l->name, k->label, k->w);
            CHECK(k->scheme < sizeof schemes / sizeof schemes[0], "%s '%s' bad scheme", l->name, k->label);
            if (k->type == Code)
                CHECK(k->code != 0, "%s '%s' has no keycode", l->name, k->label);
            if (k->type == Layout)
                CHECK(k->layout >= layouts && k->layout < layouts + NumLayouts,
                      "%s '%s' points outside layouts", l->name, k->label);
            row_end = k->x + k->w;
        }
        /* the bottom-left key goes to the next layer, like R1 */
        struct key *k = l->keys;
        while (k->type != Last) k++;
        while (k > l->keys && (k - 1)->type != EndRow) k--;
        enum layout_id next = layers[li + 1] == NumLayouts ? layers[0] : layers[li + 1];
        CHECK(k->type == Layout && k->layout == &layouts[next],
              "%s bottom-left key '%s' should switch to %s", l->name, k->label, layouts[next].name);
    }

    /* ---- every key types what it shows, with and without Shift ---- */
    for (int li = 0; layers[li] != NumLayouts; li++) {
        struct layout *l = &layouts[layers[li]];
        for (struct key *k = l->keys; k->type != Last; k++) {
            if (k->type != Code)
                continue;
            int c0 = typed(k, 0), c1 = typed(k, Shift);
            if (c0 < 0)
                continue;
            if (strlen(k->label) == 1)
                CHECK(c0 == k->label[0], "%s '%s' types '%c'", l->name, k->label, c0);
            if (strlen(k->shift_label) == 1)
                CHECK(c1 == k->shift_label[0], "%s '%s' with Shift types '%c', shows '%s'",
                      l->name, k->label, c1, k->shift_label);
        }
    }

    /* ---- OSK-2: programmer symbols one press away on Symbols ---- */
    /* (? and , are on Full: Shift+/ and the , key) */
    const char *need = "{}[]()<>|\\~`'\":;=+-*/_!@#$%^&.0123456789";
    for (const char *c = need; *c; c++) {
        char s[2] = {*c, 0};
        struct key *k = find(&layouts[Symbols], s);
        CHECK(k && typed(k, 0) == *c, "Symbols lacks a no-Shift key for '%c'", *c);
    }
    /* every printable ASCII character is typeable from Full or Symbols */
    for (int c = 33; c < 127; c++) {
        int ok = 0;
        for (int li = Full; li <= Symbols && !ok; li++)
            for (struct key *k = layouts[li].keys; k->type != Last && !ok; k++)
                if (k->type == Code && (typed(k, 0) == c || typed(k, Shift) == c))
                    ok = 1;
        CHECK(ok, "Full and Symbols cannot type '%c'", c);
    }
    const char *fkeys[] = {"F1","F2","F3","F4","F5","F6","F7","F8","F9","F10","F11","F12",
                           "Esc","Ins","Del","Home","End","PgUp","PgDn"};
    for (size_t i = 0; i < sizeof fkeys / sizeof fkeys[0]; i++)
        CHECK(find(&layouts[Function], fkeys[i]), "Function lacks %s", fkeys[i]);
    const char *everywhere[] = {"←", "↓", "↑", "→", "␣"};
    for (int li = 0; layers[li] != NumLayouts; li++)
        for (size_t i = 0; i < sizeof everywhere / sizeof everywhere[0]; i++)
            CHECK(find(&layouts[layers[li]], everywhere[i]), "%s lacks %s",
                  layouts[layers[li]].name, everywhere[i]);

    /* ---- the bottom row's two keys per layer (Tab is FN+L2 on the gamepad) ---- */
    for (int li = 0; layers[li] != NumLayouts; li++)
        CHECK(!find(&layouts[layers[li]], "Tab"), "%s still has Tab", layouts[layers[li]].name);
    struct { int layer; const char *label; int ch; } two[] = {
        {Full, "~", '~'}, {Full, "'", '\''}, {Symbols, ",", ','}, {Symbols, "?", '?'}};
    for (size_t i = 0; i < sizeof two / sizeof two[0]; i++) {
        struct key *k = find(&layouts[two[i].layer], two[i].label);
        CHECK(k && k->y == 4 * layouts[two[i].layer].keyheight && k->w == 72,
              "%s: '%s' not a 1-unit key on the bottom row", layouts[two[i].layer].name, two[i].label);
        CHECK(k && typed(k, 0) == two[i].ch, "%s: '%s' types '%c'", layouts[two[i].layer].name,
              two[i].label, k ? typed(k, 0) : '-');
    }
    const char *ctl[][2] = {{"^C", "c"}, {"^D", "d"}};
    for (int i = 0; i < 2; i++) {
        struct key *k = find(&layouts[Function], ctl[i][0]);
        CHECK(k && k->code_mod == Ctrl && k->reset_mod && typed(k, 0) == ctl[i][1][0] &&
              k->y == 4 * layouts[Function].keyheight && k->w == 72,
              "Function: %s is not Ctrl+%s on the bottom row", ctl[i][0], ctl[i][1]);
    }

    /* ---- control FIFO layer cycle ignores latched modifiers ---- */
    kb.layer_index = 0;
    kb.layout = &layouts[Full];
    kb.mods = Ctrl | Shift;
    kbd_cycle_layer(&kb, 1);
    CHECK(kb.layout == &layouts[Symbols] && kb.layer_index == 1, "next from Full with Ctrl+Shift: %s", kb.layout->name);
    kbd_cycle_layer(&kb, 1);
    CHECK(kb.layout == &layouts[Function], "next from Symbols: %s", kb.layout->name);
    kbd_cycle_layer(&kb, 1);
    CHECK(kb.layout == &layouts[Full] && kb.layer_index == 0, "next from Function wraps: %s", kb.layout->name);
    kbd_cycle_layer(&kb, -1);
    CHECK(kb.layout == &layouts[Function] && kb.layer_index == 2, "prev from Full wraps: %s", kb.layout->name);
    CHECK(kb.mods == (Ctrl | Shift), "latched modifiers changed to %u", kb.mods);
    kb.mods = 0;
    kb.layer_index = 7; /* e.g. after a compose layout: treated as layer 0 */
    kbd_cycle_layer(&kb, 1);
    CHECK(kb.layout == &layouts[Symbols], "out-of-range index: %s", kb.layout->name);

    /* ---- the numpad: 7890 / 456- / 123+ / \ / * =, lighter scheme ---- */
    const char *pad[4][4] = {{"7","8","9","0"}, {"4","5","6","-"}, {"1","2","3","+"}, {"\\","/","*","="}};
    for (int r = 0; r < 4; r++)
        for (int c = 0; c < 4; c++) {
            struct key *k = find(&layouts[Symbols], pad[r][c]);
            CHECK(k && k->scheme == 2, "numpad '%s' missing or not scheme 2", pad[r][c]);
            CHECK(k && k->x == (unsigned)(6 + c) * 72 && k->y == (unsigned)r * layouts[Symbols].keyheight,
                  "numpad '%s' at %u,%u", pad[r][c], k ? k->x : 0, k ? k->y : 0);
        }
    /* the bracket pairs sit one above the other, just left of the numpad */
    const char *pairs[4][2] = {{"(",")"}, {"[","]"}, {"{","}"}, {"<",">"}};
    for (int r = 0; r < 4; r++) {
        struct key *o = find(&layouts[Symbols], pairs[r][0]), *c = find(&layouts[Symbols], pairs[r][1]);
        CHECK(o && c && o->x == 4 * 72 && c->x == 5 * 72 && o->y == c->y,
              "bracket pair %s%s not in columns 5-6 of one row", pairs[r][0], pairs[r][1]);
    }

    /* ---- d-pad moves ---- */
    kb.layout = &layouts[Full];
    kb.layer_index = 0;
    kb.focus = NULL;
    kbd_focus_reset(&kb);
    CHECK(kb.focus && !strcmp(kb.focus->label, "1"), "start key is %s", kb.focus ? kb.focus->label : "-");
    expect_move(&kb, 0, 1, "q");
    expect_move(&kb, 1, 0, "w");
    expect_move(&kb, 1, 0, "e");
    expect_move(&kb, -1, 0, "w");
    expect_move(&kb, 0, 1, "s");
    expect_move(&kb, 1, 0, "d");
    expect_move(&kb, 0, 1, "c");
    expect_move(&kb, 0, 1, "~");     /* c centre 180 px is inside ~ (144-216) */
    expect_move(&kb, 1, 0, "'");
    expect_move(&kb, 1, 0, "␣");     /* space, 288-432 px */
    expect_move(&kb, 1, 0, "←");     /* left arrow, 432-504 px */
    expect_move(&kb, 0, -1, "m");    /* same column */
    expect_move(&kb, 0, 1, "←");
    expect_move(&kb, 0, 1, "7");     /* wraps bottom -> top, same column */
    expect_move(&kb, 0, -1, "←");    /* wraps top -> bottom */
    expect_move(&kb, -1, 0, "␣");
    expect_move(&kb, -1, 0, "'");
    expect_move(&kb, -1, 0, "~");
    expect_move(&kb, -1, 0, "123");
    expect_move(&kb, -1, 0, "→");    /* wraps along the row to right arrow */
    expect_move(&kb, 0, -1, "/");
    /* layer switch keeps the ring where it was */
    kb.focus = find(&layouts[Full], "e");
    kbd_cycle_layer(&kb, 1);
    CHECK(kb.focus && !strcmp(kb.focus->label, "&"), "after R1 on 'e' focus is %s (want &)",
          kb.focus ? kb.focus->label : "-");
    kbd_cycle_layer(&kb, 1);
    /* 'e' centre 180 px: Function's second row has 6 keys of 120 px */
    CHECK(kb.focus && !strcmp(kb.focus->label, "F8"), "after R1 again focus is %s (want F8)",
          kb.focus ? kb.focus->label : "-");
    /* on Symbols, from the numpad's 5 down and right */
    kb.layout = &layouts[Symbols];
    kb.focus = find(&layouts[Symbols], "5");
    expect_move(&kb, 0, 1, "2");
    expect_move(&kb, 1, 0, "3");
    expect_move(&kb, 1, 0, "+");
    expect_move(&kb, 0, 1, "=");

    printf("%s: %d checks, %d failed\n", fails ? "FAILED" : "all passed", checks, fails);
    return fails != 0;
}
