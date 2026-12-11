/* padd.c -- device glue for padd (see padd.h for the overview).
 *
 * - finds the RGB20SX's built-in input devices (gpio-keys, adc-keys,
 *   adc-joystick, RK817 power key) and grabs them, so nothing else sees raw
 *   pad events except in game mode
 * - creates two uinput devices, "padd keyboard" and "padd pointer", and
 *   writes what map.c decides to them
 * - notices hotplugged keyboards (Bluetooth/USB) through inotify
 * - reads commands from $XDG_RUNTIME_DIR/padd.ctl (FIFO)
 * - writes wvkbd commands to $XDG_RUNTIME_DIR/wvkbd.ctl
 * - writes mode/mods/btkbd for the status bar to $XDG_RUNTIME_DIR/rgb20sx/
 * - with --sway, follows window focus over sway IPC for automatic game mode
 *
 * Needs read access to /dev/input/event* and write access to /dev/uinput
 * (group "input", see system/etc/udev/rules.d/70-rgb20sx-padd.rules), and
 * for brightness and the LED, write access to their sysfs files (same rules).
 */
#define _GNU_SOURCE
#include "padd.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#define MAX_DEV 32
#define LONG_BITS (sizeof(long) * 8)
#define NLONGS(n) (((n) + LONG_BITS - 1) / LONG_BITS)

enum role {
    R_PAD = 1,     /* face buttons, d-pad, shoulders, stick clicks */
    R_STICK = 2,   /* adc-joystick */
    R_FN = 4,      /* adc-keys: FN */
    R_VOL = 8,     /* volume keys */
    R_POWER = 16,  /* RK817 power key */
    R_EXTKBD = 32, /* a real keyboard on Bluetooth or USB */
};

struct dev {
    int fd;
    char path[300];
    char name[128];
    unsigned roles;
    bool grabbed;
};

static struct {
    struct padd map;
    struct dev dev[MAX_DEV];
    int ndev;
    int ukbd, uptr;
    int ctl_fd;
    int wvkbd_fd;
    int ino_fd;
    int sig_fd;
    int sway_fd;
    char run_dir[200];
    char ctl_path[256], wvkbd_path[256], state_dir[256];
    uint64_t rescan_at, sway_retry_at;
    bool pad_grab;
    bool use_sway, any_bus, verbose, dry_run;
    char conf_path[256];
    unsigned char sway_buf[1 << 16];
    size_t sway_len;
    size_t sway_skip;
    char badge_mode[16]; /* the mode shown at the top left (sway workspace) */
} G;

static void
logv(const char *fmt, ...)
{
    va_list ap;
    if (!G.verbose)
        return;
    va_start(ap, fmt);
    fprintf(stderr, "padd: ");
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

static void
die(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "padd: ");
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
    exit(1);
}

static uint64_t
now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000 + (uint64_t)ts.tv_nsec / 1000000;
}

static bool
bit(const unsigned long *a, int n)
{
    return (a[n / LONG_BITS] >> (n % LONG_BITS)) & 1;
}

static void
write_file(const char *path, const char *value)
{
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0) {
        logv("can't write %s: %s", path, strerror(errno));
        return;
    }
    if (write(fd, value, strlen(value)) < 0)
        logv("write %s: %s", path, strerror(errno));
    close(fd);
}

static long
read_long(const char *path)
{
    char buf[32] = "";
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return -1;
    ssize_t n = read(fd, buf, sizeof buf - 1);
    close(fd);
    return n > 0 ? strtol(buf, NULL, 10) : -1;
}

/* First entry under a sysfs class directory whose name contains `want`
 * (any entry if want is NULL). */
static bool
find_sysfs(const char *dir, const char *want, char *out, size_t outsz)
{
    DIR *d = opendir(dir);
    struct dirent *e;
    bool found = false;

    if (!d)
        return false;
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.')
            continue;
        if (want && !strstr(e->d_name, want))
            continue;
        snprintf(out, outsz, "%s/%s", dir, e->d_name);
        found = true;
        break;
    }
    closedir(d);
    return found;
}

/* ---- uinput -------------------------------------------------------------- */

static int
uinput_create(const char *name, bool pointer)
{
    struct uinput_setup us;
    int fd;

    if (G.dry_run)
        return open("/dev/null", O_WRONLY | O_CLOEXEC);
    fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK | O_CLOEXEC);

    if (fd < 0)
        die("can't open /dev/uinput: %s (is the user in group input?)", strerror(errno));
    ioctl(fd, UI_SET_EVBIT, EV_SYN);
    ioctl(fd, UI_SET_EVBIT, EV_KEY);
    if (pointer) {
        ioctl(fd, UI_SET_EVBIT, EV_REL);
        ioctl(fd, UI_SET_KEYBIT, BTN_LEFT);
        ioctl(fd, UI_SET_KEYBIT, BTN_RIGHT);
        ioctl(fd, UI_SET_KEYBIT, BTN_MIDDLE);
        ioctl(fd, UI_SET_RELBIT, REL_X);
        ioctl(fd, UI_SET_RELBIT, REL_Y);
        ioctl(fd, UI_SET_RELBIT, REL_WHEEL);
        ioctl(fd, UI_SET_RELBIT, REL_HWHEEL);
    } else {
        for (int c = KEY_ESC; c <= KEY_F24; c++)
            ioctl(fd, UI_SET_KEYBIT, c);
    }
    memset(&us, 0, sizeof us);
    us.id.bustype = BUS_VIRTUAL;
    us.id.vendor = 0x1209; /* pid.codes */
    us.id.product = pointer ? 0x0002 : 0x0001;
    us.id.version = 1;
    snprintf(us.name, sizeof us.name, "%s", name);
    if (ioctl(fd, UI_DEV_SETUP, &us) < 0 || ioctl(fd, UI_DEV_CREATE) < 0)
        die("can't create uinput device %s: %s", name, strerror(errno));
    return fd;
}

static void
emit(int fd, int type, int code, int value)
{
    struct input_event ev;
    memset(&ev, 0, sizeof ev);
    ev.type = (unsigned short)type;
    ev.code = (unsigned short)code;
    ev.value = value;
    if (write(fd, &ev, sizeof ev) < 0)
        logv("uinput write: %s", strerror(errno));
}

/* ---- struct out: what map.c can do --------------------------------------- */

/* With --dry-run nothing is grabbed or injected; every action is logged. */
#define DRY(...) do { if (G.dry_run) fprintf(stderr, "padd: [dry] " __VA_ARGS__); } while (0)

static void o_key(void *c, int code, int v) { (void)c; DRY("key %d %d\n", code, v); emit(G.ukbd, EV_KEY, code, v); }
static void o_btn(void *c, int code, int v) { (void)c; DRY("btn %d %d\n", code, v); emit(G.uptr, EV_KEY, code, v); }
static void o_rel(void *c, int code, int v) { (void)c; DRY("rel %d %d\n", code, v); emit(G.uptr, EV_REL, code, v); }

static void
o_sync(void *c)
{
    (void)c;
    emit(G.ukbd, EV_SYN, SYN_REPORT, 0);
    emit(G.uptr, EV_SYN, SYN_REPORT, 0);
}

static void
o_wvkbd(void *c, const char *cmd)
{
    char line[64];
    (void)c;
    DRY("wvkbd %s\n", cmd);
    if (G.wvkbd_fd < 0) {
        G.wvkbd_fd = open(G.wvkbd_path, O_WRONLY | O_NONBLOCK | O_CLOEXEC);
        if (G.wvkbd_fd < 0) {
            logv("wvkbd not listening on %s", G.wvkbd_path);
            return;
        }
    }
    snprintf(line, sizeof line, "%s\n", cmd);
    if (write(G.wvkbd_fd, line, strlen(line)) < 0) {
        logv("wvkbd write: %s", strerror(errno));
        close(G.wvkbd_fd);
        G.wvkbd_fd = -1;
    }
}

static void
o_spawn(void *c, const char *const argv[])
{
    (void)c;
    DRY("spawn %s %s\n", argv[0], argv[1] ? argv[1] : "");
    if (G.dry_run)
        return;
    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        execvp(argv[0], (char *const *)argv);
        _exit(127);
    }
    if (pid < 0)
        logv("fork: %s", strerror(errno));
}

static void
set_grab(struct dev *d, bool on)
{
    if (d->grabbed == on || G.dry_run)
        return;
    if (ioctl(d->fd, EVIOCGRAB, on ? 1 : 0) == 0)
        d->grabbed = on;
    else
        logv("%s grab %d: %s", d->name, on, strerror(errno));
}

static bool
want_grab(const struct dev *d)
{
    if (d->roles & R_EXTKBD)
        return false;
    if (d->roles & (R_PAD | R_STICK))
        return G.pad_grab;
    return true; /* FN, volume, power: always ours */
}

static void
o_grab(void *c, bool on)
{
    (void)c;
    DRY("grab %d\n", on);
    G.pad_grab = on;
    for (int i = 0; i < G.ndev; i++)
        set_grab(&G.dev[i], want_grab(&G.dev[i]));
}

static void badge_send(void);

static void
o_state(void *c, const char *name, const char *value)
{
    char path[300], tmp[310];
    (void)c;
    DRY("state %s %s\n", name, value ? value : "-");
    snprintf(path, sizeof path, "%s/%s", G.state_dir, name);
    if (!value) {
        unlink(path);
        return;
    }
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    FILE *f = fopen(tmp, "w");
    if (!f)
        return;
    fprintf(f, "%s\n", value);
    fclose(f);
    rename(tmp, path);
    if (!strcmp(name, "mode")) {
        snprintf(G.badge_mode, sizeof G.badge_mode, "%s", value);
        badge_send();
    }
}

static void
o_brightness(void *c, int steps)
{
    char dir[300], path[320], val[32];
    long max, cur, step, next;
    (void)c;
    DRY("brightness %+d\n", steps);
    if (G.dry_run)
        return;
    if (!find_sysfs("/sys/class/backlight", NULL, dir, sizeof dir))
        return;
    snprintf(path, sizeof path, "%s/max_brightness", dir);
    max = read_long(path);
    snprintf(path, sizeof path, "%s/brightness", dir);
    cur = read_long(path);
    if (max <= 0 || cur < 0)
        return;
    step = max / 10 > 0 ? max / 10 : 1;
    next = cur + steps * step;
    if (next > max)
        next = max;
    if (next < step)
        next = step; /* never fully dark: that looks like a dead device */
    snprintf(val, sizeof val, "%ld", next);
    write_file(path, val);
}

static void
o_lock(void *c, bool locked)
{
    char led[300], path[320];
    (void)c;
    DRY("lock %d\n", locked);
    if (G.dry_run)
        return;
    if (G.use_sway) {
        const char *argv[] = {"swaymsg", locked ? "output * power off" : "output * power on", NULL};
        o_spawn(NULL, argv);
    }
    if (find_sysfs("/sys/class/leds", "green", led, sizeof led)) {
        snprintf(path, sizeof path, "%s/trigger", led);
        write_file(path, locked ? "timer" : "none");
        if (locked) {
            snprintf(path, sizeof path, "%s/delay_on", led);
            write_file(path, "100");
            snprintf(path, sizeof path, "%s/delay_off", led);
            write_file(path, "1900");
        } else {
            snprintf(path, sizeof path, "%s/brightness", led);
            write_file(path, "255");
        }
    }
}

/* ---- input devices -------------------------------------------------------- */

static unsigned
classify(int fd, char *name, size_t namesz)
{
    unsigned long ev[NLONGS(EV_CNT)], key[NLONGS(KEY_CNT)], abs[NLONGS(ABS_CNT)];
    struct input_id id;
    unsigned roles = 0;

    memset(ev, 0, sizeof ev);
    memset(key, 0, sizeof key);
    memset(abs, 0, sizeof abs);
    if (ioctl(fd, EVIOCGNAME(namesz), name) < 0)
        snprintf(name, namesz, "?");
    if (!strncmp(name, "padd ", 5))
        return 0; /* our own uinput devices */
    if (ioctl(fd, EVIOCGID, &id) < 0 || ioctl(fd, EVIOCGBIT(0, sizeof ev), ev) < 0)
        return 0;
    if (bit(ev, EV_KEY))
        ioctl(fd, EVIOCGBIT(EV_KEY, sizeof key), key);
    if (bit(ev, EV_ABS))
        ioctl(fd, EVIOCGBIT(EV_ABS, sizeof abs), abs);

    bool alpha = bit(ev, EV_KEY) && bit(key, KEY_A) && bit(key, KEY_Z) && bit(key, KEY_SPACE);
    bool builtin = id.bustype == BUS_HOST || G.any_bus;

    if (alpha && (id.bustype == BUS_BLUETOOTH || id.bustype == BUS_USB))
        roles |= R_EXTKBD;
    if (!builtin || alpha)
        return roles;
    if (bit(ev, EV_KEY) && (bit(key, BTN_SOUTH) || bit(key, BTN_DPAD_UP)))
        roles |= R_PAD;
    if (bit(ev, EV_ABS) && bit(abs, ABS_X) && bit(abs, ABS_RX) && !bit(ev, EV_REL))
        roles |= R_STICK;
    if (bit(ev, EV_KEY) && bit(key, BTN_MODE))
        roles |= R_FN;
    if (bit(ev, EV_KEY) && (bit(key, KEY_VOLUMEUP) || bit(key, KEY_VOLUMEDOWN)))
        roles |= R_VOL;
    if (bit(ev, EV_KEY) && bit(key, KEY_POWER))
        roles |= R_POWER;
    return roles;
}

static void
read_axes(int fd)
{
    static const int codes[] = {ABS_X, ABS_Y, ABS_RX, ABS_RY};
    struct axis *axes[] = {&G.map.lx, &G.map.ly, &G.map.rx, &G.map.ry};
    for (int i = 0; i < 4; i++) {
        struct input_absinfo ai;
        if (ioctl(fd, EVIOCGABS(codes[i]), &ai) < 0 || ai.maximum <= ai.minimum)
            continue;
        axes[i]->min = ai.minimum;
        axes[i]->max = ai.maximum;
        axes[i]->flat = ai.flat;
        axes[i]->value = ai.value;
    }
}

static bool
dev_open(const char *path)
{
    for (int i = 0; i < G.ndev; i++)
        if (!strcmp(G.dev[i].path, path))
            return true;
    return false;
}

static void
update_ext_kbd(void)
{
    bool present = false;
    for (int i = 0; i < G.ndev; i++)
        if (G.dev[i].roles & R_EXTKBD)
            present = true;
    map_ext_kbd(&G.map, present);
}

static void
scan_devices(void)
{
    DIR *d = opendir("/dev/input");
    struct dirent *e;

    if (!d)
        return;
    while ((e = readdir(d)) && G.ndev < MAX_DEV) {
        char path[300], name[128];
        int fd;
        unsigned roles;

        if (strncmp(e->d_name, "event", 5))
            continue;
        snprintf(path, sizeof path, "/dev/input/%s", e->d_name);
        if (dev_open(path))
            continue;
        fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0)
            continue;
        roles = classify(fd, name, sizeof name);
        if (!roles) {
            close(fd);
            continue;
        }
        struct dev *dv = &G.dev[G.ndev++];
        memset(dv, 0, sizeof *dv);
        dv->fd = fd;
        snprintf(dv->path, sizeof dv->path, "%s", path);
        snprintf(dv->name, sizeof dv->name, "%s", name);
        dv->roles = roles;
        if (roles & R_STICK)
            read_axes(fd);
        set_grab(dv, want_grab(dv));
        logv("using %s \"%s\" roles=0x%x%s", path, name, roles, dv->grabbed ? " (grabbed)" : "");
    }
    closedir(d);
    update_ext_kbd();
}

static void
dev_close(int i)
{
    logv("lost %s \"%s\"", G.dev[i].path, G.dev[i].name);
    close(G.dev[i].fd);
    G.dev[i] = G.dev[--G.ndev];
    update_ext_kbd();
}

/* Returns false when the device went away. */
static bool
dev_read(struct dev *d)
{
    struct input_event ev[64];
    ssize_t n;

    while ((n = read(d->fd, ev, sizeof ev)) > 0) {
        size_t cnt = (size_t)n / sizeof ev[0];
        uint64_t t = now_ms();
        for (size_t i = 0; i < cnt; i++) {
            if (d->roles & R_EXTKBD) {
                /* a real keyboard only matters to padd for waking the screen */
                if (ev[i].type == EV_KEY && ev[i].value == 1 && G.map.mode == MODE_LOCK)
                    map_ctl(&G.map, "unlock", t);
                continue;
            }
            if (ev[i].type == EV_KEY)
                map_key(&G.map, ev[i].code, ev[i].value, t);
            else if (ev[i].type == EV_ABS)
                map_abs(&G.map, ev[i].code, ev[i].value);
        }
    }
    return !(n < 0 && errno == ENODEV);
}

/* ---- control FIFO ---------------------------------------------------------- */

static void
ctl_open(void)
{
    if (mkfifo(G.ctl_path, 0600) < 0 && errno != EEXIST)
        die("can't create %s: %s", G.ctl_path, strerror(errno));
    /* read-write, so the FIFO never reports end-of-file between writers */
    G.ctl_fd = open(G.ctl_path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (G.ctl_fd < 0)
        die("can't open %s: %s", G.ctl_path, strerror(errno));
}

static void
ctl_read(void)
{
    static char buf[512];
    static size_t len;
    ssize_t n;

    while ((n = read(G.ctl_fd, buf + len, sizeof buf - 1 - len)) > 0) {
        char *start = buf, *nl;
        len += (size_t)n;
        buf[len] = '\0';
        while ((nl = strchr(start, '\n'))) {
            *nl = '\0';
            if (*start) {
                logv("ctl: %s", start);
                map_ctl(&G.map, start, now_ms());
            }
            start = nl + 1;
        }
        len = strlen(start);
        memmove(buf, start, len + 1);
        if (len == sizeof buf - 1)
            len = 0;
    }
}

/* ---- sway IPC: window focus for automatic game mode ------------------------ */

#define IPC_COMMAND 0
#define IPC_SUBSCRIBE 2
#define IPC_EVENT_WINDOW 0x80000003u

static void
sway_send(uint32_t type, const char *payload)
{
    unsigned char hdr[14];
    uint32_t len = (uint32_t)strlen(payload);
    memcpy(hdr, "i3-ipc", 6);
    memcpy(hdr + 6, &len, 4);
    memcpy(hdr + 10, &type, 4);
    if (write(G.sway_fd, hdr, sizeof hdr) < 0 || write(G.sway_fd, payload, len) < 0)
        logv("sway write: %s", strerror(errno));
}

static void
sway_connect(void)
{
    const char *sock = getenv("SWAYSOCK");
    struct sockaddr_un sa;

    G.sway_retry_at = 0;
    if (!sock || !*sock) {
        logv("SWAYSOCK not set; automatic game mode off");
        G.use_sway = false;
        return;
    }
    G.sway_fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    memset(&sa, 0, sizeof sa);
    sa.sun_family = AF_UNIX;
    snprintf(sa.sun_path, sizeof sa.sun_path, "%s", sock);
    if (G.sway_fd < 0 || connect(G.sway_fd, (struct sockaddr *)&sa, sizeof sa) < 0) {
        logv("can't connect to sway: %s", strerror(errno));
        if (G.sway_fd >= 0)
            close(G.sway_fd);
        G.sway_fd = -1;
        G.sway_retry_at = now_ms() + 2000;
        return;
    }
    G.sway_len = 0;
    G.sway_skip = 0;
    sway_send(IPC_SUBSCRIBE, "[\"window\"]");
    logv("connected to sway");
    badge_send();
}

/* The mode badge at the top left of the bar is sway's one workspace button:
 * rgb-theme writes, per mode, the sway command that names the workspace
 * after the mode's icon and colours the button
 * ($XDG_CONFIG_HOME/rgb20sx/theme/badges, "MODE command" per line). */
static void
badge_send(void)
{
    const char *xdg = getenv("XDG_CONFIG_HOME"), *home = getenv("HOME");
    char path[512], line[512];
    size_t n = strlen(G.badge_mode);
    FILE *f;

    if (G.sway_fd < 0 || !n)
        return;
    if (xdg && *xdg)
        snprintf(path, sizeof path, "%s/rgb20sx/theme/badges", xdg);
    else if (home && *home)
        snprintf(path, sizeof path, "%s/.config/rgb20sx/theme/badges", home);
    else
        return;
    if (!(f = fopen(path, "r")))
        return;
    while (fgets(line, sizeof line, f)) {
        if (strncmp(line, G.badge_mode, n) || line[n] != ' ')
            continue;
        line[strcspn(line, "\n")] = '\0';
        sway_send(IPC_COMMAND, line + n + 1);
        break;
    }
    fclose(f);
}

/* Value of the first "key": "string" after `from` (NULL if null/absent). */
static bool
json_str(const char *from, const char *key, char *out, size_t outsz)
{
    char pat[64];
    const char *p;
    size_t n = 0;

    snprintf(pat, sizeof pat, "\"%s\"", key);
    p = strstr(from, pat);
    if (!p)
        return false;
    p += strlen(pat);
    while (*p == ' ' || *p == ':')
        p++;
    if (*p != '"')
        return false;
    for (p++; *p && *p != '"' && n + 1 < outsz; p++) {
        if (*p == '\\' && p[1])
            p++;
        out[n++] = *p;
    }
    out[n] = '\0';
    return true;
}

static void
sway_event(uint32_t type, char *json)
{
    char change[32], app_id[128], cls[128];
    const char *cont;

    if (type != IPC_EVENT_WINDOW)
        return;
    if (!json_str(json, "change", change, sizeof change) || strcmp(change, "focus"))
        return;
    cont = strstr(json, "\"container\"");
    if (!cont)
        return;
    bool has_app = json_str(cont, "app_id", app_id, sizeof app_id);
    bool has_cls = json_str(cont, "class", cls, sizeof cls);
    logv("focus: app_id=%s class=%s", has_app ? app_id : "-", has_cls ? cls : "-");
    map_focus(&G.map, has_app ? app_id : NULL, has_cls ? cls : NULL);
}

static void
sway_read(void)
{
    ssize_t n;
    size_t room;

    if (G.sway_len >= sizeof G.sway_buf - 1)
        G.sway_len = 0; /* can't happen: oversized messages are skipped */
    room = sizeof G.sway_buf - 1 - G.sway_len;
    if (room > sizeof G.sway_buf - 1)
        room = sizeof G.sway_buf - 1;
    n = read(G.sway_fd, &G.sway_buf[G.sway_len], room);

    if (n <= 0) {
        logv("sway connection closed");
        close(G.sway_fd);
        G.sway_fd = -1;
        G.sway_retry_at = now_ms() + 2000;
        return;
    }
    G.sway_len += (size_t)n;
    for (;;) {
        uint32_t len, type;
        if (G.sway_skip) { /* rest of a message too big for the buffer */
            size_t k = G.sway_skip < G.sway_len ? G.sway_skip : G.sway_len;
            memmove(G.sway_buf, G.sway_buf + k, G.sway_len - k);
            G.sway_len -= k;
            G.sway_skip -= k;
            if (G.sway_skip)
                return;
        }
        if (G.sway_len < 14)
            return;
        memcpy(&len, G.sway_buf + 6, 4);
        memcpy(&type, G.sway_buf + 10, 4);
        if (14 + (size_t)len >= sizeof G.sway_buf) {
            G.sway_skip = 14 + (size_t)len;
            continue;
        }
        if (G.sway_len < 14 + (size_t)len)
            return;
        char saved = (char)G.sway_buf[14 + len];
        G.sway_buf[14 + len] = '\0';
        sway_event(type, (char *)G.sway_buf + 14);
        G.sway_buf[14 + len] = (unsigned char)saved;
        memmove(G.sway_buf, G.sway_buf + 14 + len, G.sway_len - 14 - len);
        G.sway_len -= 14 + len;
    }
}

/* ---- main ---------------------------------------------------------------- */

static void
usage(void)
{
    fprintf(stderr,
            "usage: padd [--sway] [--config FILE] [--any-bus] [--dry-run] [-v]\n"
            "  --sway         follow sway window focus for automatic game mode\n"
            "  --config FILE  settings (default /etc/padd.conf)\n"
            "  --any-bus      accept pads on any bus, e.g. a USB gamepad for testing on a PC\n"
            "  -v             log what padd does to stderr\n"
            "  --dry-run      don't grab or inject anything; log every action instead\n"
            "Signals: HUP reloads the settings and the games list.\n");
}

static void
setup_paths(void)
{
    const char *rt = getenv("XDG_RUNTIME_DIR");
    if (rt && *rt)
        snprintf(G.run_dir, sizeof G.run_dir, "%s", rt);
    else
        snprintf(G.run_dir, sizeof G.run_dir, "/tmp/padd-%u", (unsigned)getuid());
    mkdir(G.run_dir, 0700);
    snprintf(G.ctl_path, sizeof G.ctl_path, "%s/padd.ctl", G.run_dir);
    snprintf(G.wvkbd_path, sizeof G.wvkbd_path, "%s/wvkbd.ctl", G.run_dir);
    snprintf(G.state_dir, sizeof G.state_dir, "%s/rgb20sx", G.run_dir);
    mkdir(G.state_dir, 0700);
}

static void
single_instance(void)
{
    char path[300];
    snprintf(path, sizeof path, "%s/padd.lock", G.run_dir);
    int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (fd < 0 || flock(fd, LOCK_EX | LOCK_NB) < 0)
        die("another padd is already running (%s)", path);
    /* fd stays open for the life of the process */
}

static void
load_settings(struct padd_conf *conf)
{
    map_conf_defaults(conf);
    if (map_conf_load(conf, G.conf_path) < 0)
        logv("no %s, using defaults", G.conf_path);
}

int
main(int argc, char **argv)
{
    struct padd_conf conf;
    sigset_t mask;
    struct out out = {o_key, o_btn, o_rel, o_sync, o_wvkbd, o_spawn,
                      o_grab, o_state, o_brightness, o_lock, NULL};

    snprintf(G.conf_path, sizeof G.conf_path, "%s", "/etc/padd.conf");
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--sway"))
            G.use_sway = true;
        else if (!strcmp(argv[i], "--any-bus"))
            G.any_bus = true;
        else if (!strcmp(argv[i], "-v"))
            G.verbose = true;
        else if (!strcmp(argv[i], "--dry-run"))
            G.dry_run = G.verbose = true;
        else if (!strcmp(argv[i], "--config") && i + 1 < argc)
            snprintf(G.conf_path, sizeof G.conf_path, "%s", argv[++i]);
        else {
            usage();
            return !strcmp(argv[i], "--help") || !strcmp(argv[i], "-h") ? 0 : 2;
        }
    }

    setup_paths();
    single_instance();
    load_settings(&conf);

    signal(SIGCHLD, SIG_IGN); /* spawned helpers reap themselves */
    signal(SIGPIPE, SIG_IGN);
    sigemptyset(&mask);
    sigaddset(&mask, SIGINT);
    sigaddset(&mask, SIGTERM);
    sigaddset(&mask, SIGHUP);
    sigprocmask(SIG_BLOCK, &mask, NULL);
    G.sig_fd = signalfd(-1, &mask, SFD_CLOEXEC | SFD_NONBLOCK);

    G.wvkbd_fd = -1;
    G.sway_fd = -1;
    G.pad_grab = true;
    G.ukbd = uinput_create("padd keyboard", false);
    G.uptr = uinput_create("padd pointer", true);

    map_init(&G.map, &conf, &out);
    logv("%d games listed in %s", map_games_load(&G.map), conf.games_file);
    map_ctl(&G.map, "osk off", now_ms()); /* clean status files */
    ctl_open();

    G.ino_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (G.ino_fd >= 0)
        inotify_add_watch(G.ino_fd, "/dev/input", IN_CREATE | IN_DELETE | IN_ATTRIB);
    scan_devices();
    if (G.ndev == 0)
        fprintf(stderr, "padd: no built-in controls found yet; waiting for devices\n");
    if (G.use_sway)
        sway_connect();

    for (;;) {
        struct pollfd pf[MAX_DEV + 4];
        int npf = 0, base, timeout = -1;
        uint64_t t = now_ms();

        pf[npf++] = (struct pollfd){G.sig_fd, POLLIN, 0};
        pf[npf++] = (struct pollfd){G.ctl_fd, POLLIN, 0};
        pf[npf++] = (struct pollfd){G.ino_fd, POLLIN, 0};
        pf[npf++] = (struct pollfd){G.sway_fd, POLLIN, 0}; /* -1 is ignored */
        base = npf;
        for (int i = 0; i < G.ndev; i++)
            pf[npf++] = (struct pollfd){G.dev[i].fd, POLLIN, 0};

        if (map_wants_tick(&G.map))
            timeout = 10;
        if (G.rescan_at)
            timeout = (timeout < 0 || G.rescan_at - t < (uint64_t)timeout)
                          ? (int)(G.rescan_at > t ? G.rescan_at - t : 0) : timeout;
        if (G.sway_retry_at && (timeout < 0 || G.sway_retry_at - t < (uint64_t)timeout))
            timeout = (int)(G.sway_retry_at > t ? G.sway_retry_at - t : 0);

        if (poll(pf, (nfds_t)npf, timeout) < 0 && errno != EINTR)
            die("poll: %s", strerror(errno));

        if (pf[0].revents & POLLIN) {
            struct signalfd_siginfo si;
            if (read(G.sig_fd, &si, sizeof si) == sizeof si) {
                if (si.ssi_signo == SIGHUP) {
                    load_settings(&conf);
                    G.map.conf = conf;
                    logv("reloaded; %d games", map_games_load(&G.map));
                } else {
                    break;
                }
            }
        }
        if (pf[1].revents & POLLIN)
            ctl_read();
        if (pf[2].revents & POLLIN) {
            char buf[4096];
            while (read(G.ino_fd, buf, sizeof buf) > 0)
                ;
            G.rescan_at = now_ms() + 300; /* let udev set permissions first */
        }
        if (G.sway_fd >= 0 && (pf[3].revents & (POLLIN | POLLHUP)))
            sway_read();
        for (int i = npf - 1; i >= base; i--) {
            if (!(pf[i].revents & (POLLIN | POLLHUP | POLLERR)))
                continue;
            int di = i - base;
            if (di < G.ndev && G.dev[di].fd == pf[i].fd && !dev_read(&G.dev[di]))
                dev_close(di);
        }

        t = now_ms();
        if (map_wants_tick(&G.map))
            map_tick(&G.map, t);
        if (G.rescan_at && t >= G.rescan_at) {
            G.rescan_at = 0;
            scan_devices();
        }
        if (G.use_sway && G.sway_fd < 0 && G.sway_retry_at && t >= G.sway_retry_at)
            sway_connect();
    }

    logv("exiting");
    o_grab(NULL, false);
    ioctl(G.ukbd, UI_DEV_DESTROY);
    ioctl(G.uptr, UI_DEV_DESTROY);
    return 0;
}
