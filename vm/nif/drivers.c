/* Drivers: machine code behind a port. ADR 14 describes how a library runs; a driver is one that is not called by a function but by
 * what happens to a port. Everything that happens to a port is a job of its process, so no two of its callbacks ever overlap.
 *
 * What the driver knows of the port is here, in a `Door`. What Erlang knows of it, such as its links, is in the process. After each job
 * the engine is told what the driver has changed. */
#include "driver.h"
#include <dlfcn.h>
#include <errno.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

char *erl_errno_id(int code);

/* What the engine wants. The same numbers are in vm/drivers.blood. */
enum { LOAD = 1, DROP, START, COMMAND, CONTROL, CALL, LOOK, DOWN, CLOSE, CONNECT, INFO, EMERGENCY };
/* What it is told of a port after each of them. */
enum { IS_BUSY = 1, IS_CLOSING = 2, HAS_ENDED = 4, UNLINKS = 8, ACKNOWLEDGED = 16, NEW_LIMITS = 32, BEFORE_EOF = 64, REFUSED_SHIFT = 8 };

/* ---- the ports */

#define DOORS 1024
static struct Door *doors[DOORS];
static pthread_mutex_t doors_lock = PTHREAD_MUTEX_INITIALIZER;
/* The port whose job this thread does. */
static _Thread_local struct Door *current;

static size_t place(Word address) { return (address ^ address >> 32) % DOORS; }

struct Door *door_at(Word address)
{
    pthread_mutex_lock(&doors_lock);
    struct Door *d = doors[place(address)];
    while (d && d->address != address) d = d->next;
    if (d) d->count++;
    pthread_mutex_unlock(&doors_lock);
    return d;
}
void door_done(struct Door *d)
{
    if (--d->count) return;
    pthread_mutex_destroy(&d->events_lock);
    free(d->name), free(d->driver_name);
    free(d);
}
struct Door *door_of(ErlDrvPort p)
{
    struct Door *d = current;
    if (d && d->address == (Word)p) return d->ended ? NULL : d;
    /* Another port of the same driver, or a thread that holds the lock of the port, which keeps it. */
    d = door_at((Word)p);
    if (d) door_done(d);
    return d;
}

static struct Door *new_door(struct Driver *driver, const char *name)
{
    struct Door *d = calloc(1, sizeof *d);
    if (!d) abort();
    d->os_pid = -1;
    d->driver = driver;
    d->name = strdup(name), d->driver_name = strdup(driver->does.driver_name);
    d->caller = d->connected = NIL ^ FACE;
    d->count = 1;
    d->last = &d->events;
    d->low = 4096, d->high = 8192;
    pthread_mutex_init(&d->events_lock, NULL);
    return d;
}
static void open_door(struct Door *d, Word address)
{
    pthread_mutex_lock(&doors_lock);
    d->address = address;
    d->next = doors[place(address)];
    doors[place(address)] = d;
    pthread_mutex_unlock(&doors_lock);
}
static void take_from_table(struct Door *d)
{
    pthread_mutex_lock(&doors_lock);
    struct Door **at = &doors[place(d->address)];
    while (*at && *at != d) at = &(*at)->next;
    if (*at) *at = d->next;
    pthread_mutex_unlock(&doors_lock);
}

/* Something has happened to this port, or if it is 0, to a driver. */
static void tell_engine(Word address)
{
    struct Question q = {.what = ASK_WAKE, .a = {address}};
    if (on_seat() || !((address && leave_woken(address)) || leave(&q))) ask(&q);
}

void wake_door(struct Door *d)
{
    if (d == current || atomic_exchange(&d->woken, true)) return;
    tell_engine(d->address);
}

static ErlDrvPort handle_of(struct Door *d) { return (ErlDrvPort)d->address; }

void tell_connected(struct Door *d, struct enif_environment_t *env, ERL_NIF_TERM what)
{
    ERL_NIF_TERM two[2] = {addressed(d->address), what};
    ErlNifPid to = {d->connected};
    enif_send(NULL, &to, env, enif_make_tuple_from_array(env, two, 2));
    enif_free_env(env);
}

void log_text(const char *text) { ask4(NULL, ASK_LOG, (Word)text, strlen(text), 0, 0); }

/* ---- what happened on other threads */

static void drop_event(struct Event *e);
static void add_event(struct Door *d, struct Event e)
{
    struct Event *new = malloc(sizeof *new);
    if (!new) abort();
    *new = e;
    new->next = NULL;
    pthread_mutex_lock(&d->events_lock);
    bool there = !d->ended;
    if (there) *d->last = new, d->last = &new->next;
    pthread_mutex_unlock(&d->events_lock);
    if (there) wake_door(d); else drop_event(new);
}
void file_is_ready(struct Door *d, int file, int way) { add_event(d, (struct Event){.file = file, .way = way}); }
void hand_over(struct Door *d, void *data, void (*release)(void *))
{
    d->driver->users++;
    add_event(d, (struct Event){.file = -1, .data = data, .free = release, .driver = d->driver});
}

static struct Event *take_events(struct Door *d)
{
    pthread_mutex_lock(&d->events_lock);
    struct Event *all = d->events;
    d->events = NULL, d->last = &d->events;
    pthread_mutex_unlock(&d->events_lock);
    return all;
}

/* ---- the end of a port */

/* What another thread has worked out is given back, unless the driver has taken it. */
static void drop_event(struct Event *e)
{
    if (e->file < 0) {
        if (e->free) e->free(e->data);
        if (e->lock) driver_pdl_dec_refc(e->lock);
        driver_done(e->driver);
    }
    free(e);
}

/* The port monitors nobody any more. */
static void forget_sights(struct Door *d)
{
    while (d->sights) {
        struct Sight *s = d->sights;
        d->sights = s->next;
        ask4(NULL, ASK_DEMONITOR, s->number, 0, 0, 0);
        free(s);
    }
}
static void end_door(struct Door *d)
{
    if (d->ending) return;
    d->ending = true;
    d->due = 0;
    if (d->driver->does.stop && !d->starting) d->driver->does.stop(d->data);
    pthread_mutex_lock(&d->events_lock);
    d->ended = true;
    pthread_mutex_unlock(&d->events_lock);
    take_from_table(d);
    d->due = 0, d->busy = false;
    forget_files(d);
    /* A thread that has the lock may be reading the queue. The port gives back what it had of the lock. */
    ErlDrvPDL lock = d->lock;
    if (lock) driver_pdl_lock(lock);
    clear_queue(d);
    if (lock) driver_pdl_unlock(lock), driver_pdl_dec_refc(lock);
    free(d->line);
    d->line = NULL;
    forget_sights(d);
    for (struct Event *e = take_events(d), *next; e; e = next) next = e->next, drop_event(e);
    wake_door(d);
}
/* A port that is closing lives until its queue is empty. */
static void after_callback(struct Door *d) { if (d->closing && !d->size) end_door(d); }

static void acknowledge(struct Door *d, Word refused)
{
    d->waits_for_ack = false;
    d->acked = true;
    d->refused = refused;
    wake_door(d);
}

static int fail(ErlDrvPort p, ERL_NIF_TERM reason, bool at_end)
{
    struct Door *d = door_of(p);
    if (!d) return -1;
    if (d->waits_for_ack) acknowledge(d, 0);
    if (at_end) end_lines(d);
    if (d->closing) end_door(d);
    else if (at_end && d->soft_eof) {
        struct enif_environment_t *env = enif_alloc_env();
        tell_connected(d, env, enif_make_atom(env, "eof"));
    } else if (!d->ending) {
        d->reason = shown(at_end ? enif_make_atom(NULL, "normal") : reason);
        d->size = 0;
        end_door(d);
    }
    return 0;
}
EXPORT int driver_failure_eof(ErlDrvPort p) { return fail(p, 0, true); }
EXPORT int driver_failure_atom(ErlDrvPort p, char *why) { return fail(p, enif_make_atom(NULL, why), false); }
EXPORT int driver_failure_posix(ErlDrvPort p, int code) { return driver_failure_atom(p, erl_errno_id(code)); }
EXPORT int driver_failure(ErlDrvPort p, int code) { return fail(p, small((int64_t)code) ^ FACE, code == 0); }
EXPORT int driver_exit(ErlDrvPort p, int code)
{
    struct Door *d = door_of(p);
    if (!d) return -1;
    d->unlinks = true;
    return driver_failure_atom(p, code ? erl_errno_id(code) : "normal");
}

EXPORT void driver_report_exit(ErlDrvPort p, int status)
{
    struct Door *d = door_of(p);
    if (!d) return;
    struct enif_environment_t *env = enif_alloc_env();
    ERL_NIF_TERM two[2] = {enif_make_atom(env, "exit_status"), enif_make_int64(env, status)};
    tell_connected(d, env, enif_make_tuple_from_array(env, two, 2));
}

/* ---- what a driver asks of its port */

EXPORT ErlDrvTermData driver_mk_port(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    return d ? addressed(d->address) : NIL ^ FACE;
}
EXPORT ErlDrvTermData driver_connected(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    return d ? d->connected : NIL ^ FACE;
}
EXPORT ErlDrvTermData driver_caller(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    return d ? d->caller : NIL ^ FACE;
}
EXPORT int get_port_flags(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    return d ? d->flags : 0;
}
EXPORT void set_port_control_flags(ErlDrvPort p, int flags)
{
    struct Door *d = door_of(p);
    if (d) d->control_flags = flags;
}
EXPORT void set_busy_port(ErlDrvPort p, int on)
{
    struct Door *d = door_of(p);
    if (!d || d->busy == !!on) return;
    d->busy = on;
    wake_door(d);
}
EXPORT void erl_drv_busy_msgq_limits(ErlDrvPort p, size_t *low, size_t *high)
{
    struct Door *d = door_of(p);
    size_t l = low ? *low : 0, h = high ? *high : 0;
    if (!d || d->high == BUSY_MSGQ_DISABLED || l == BUSY_MSGQ_DISABLED || h == BUSY_MSGQ_DISABLED) {
        if (d && d->high != BUSY_MSGQ_DISABLED) d->high = d->low = BUSY_MSGQ_DISABLED, d->limits_changed = true, wake_door(d);
        l = h = BUSY_MSGQ_DISABLED;
    } else {
        /* 0 only asks. The one that was set last wins. */
        bool set = l || h;
        if (!l) l = d->low; else if (d->high < l) d->high = l;
        if (!h) h = d->high; else if (l > h) l = h;
        d->low = l, d->high = h;
        if (set) d->limits_changed = true, wake_door(d);
    }
    if (low) *low = l;
    if (high) *high = h;
}
EXPORT int erl_drv_consume_timeslice(ErlDrvPort p, int percent)
{
    struct Door *d = door_of(p);
    if (!d) return -1;
    d->spent += percent < 1 ? 1 : percent > 100 ? 100 : percent;
    return d->spent >= 100;
}
EXPORT void erl_drv_set_os_pid(ErlDrvPort p, long pid)
{
    struct Door *d = door_of(p);
    if (d) d->os_pid = pid;
}
/* What `start` answers instead of an address if it has failed. */
static bool refuses(ErlDrvData data, int code, Word *why)
{
    long n = (long)data;
    if (n != -1 && n != -2 && n != -3) return false;
    *why = shown(enif_make_atom(NULL, n == -1 ? "einval" : n == -2 ? erl_errno_id(code) : "badarg"));
    return true;
}
EXPORT void erl_drv_init_ack(ErlDrvPort p, ErlDrvData data)
{
    int code = errno;
    struct Door *d = door_of(p);
    if (!d || !d->waits_for_ack) return;
    Word why = 0;
    if (refuses(data, code, &why)) {
        d->unlinks = true;
        acknowledge(d, why);
        fail(p, enif_make_atom(NULL, "normal"), false);
    } else acknowledge(d, 0);
    d->data = data;
}

EXPORT int driver_set_timer(ErlDrvPort p, unsigned long ms)
{
    struct Door *d = door_of(p);
    if (!d || !d->driver->does.timeout) return -1;
    d->due = steady_now() + (int64_t)ms * 1000000;
    wake_door(d);
    return 0;
}
EXPORT int driver_cancel_timer(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    if (!d) return -1;
    d->due = 0;
    return 0;
}
EXPORT int driver_read_timer(ErlDrvPort p, unsigned long *left)
{
    struct Door *d = door_of(p);
    if (!d) return -1;
    int64_t ns = d->due ? d->due - steady_now() : 0;
    *left = ns > 0 ? (unsigned long)((ns + 999999) / 1000000) : 0;
    return 0;
}

EXPORT int driver_select(ErlDrvPort p, ErlDrvEvent event, int mode, int on)
{
    struct Door *d = door_of(p);
    return d ? select_file(d, (int)(intptr_t)event, mode, on) : -1;
}

EXPORT ErlDrvPort driver_create_port(ErlDrvPort creator, ErlDrvTermData pid, char *name, ErlDrvData data)
{
    struct Door *c = on_seat() ? door_of(creator) : NULL;
    if (!c || (shown(pid) & 15) != PID_ADDRESS) return NO_PORT;
    struct Door *d = new_door(c->driver, name);
    d->data = data;
    d->connected = pid;
    Word address = ask4(NULL, ASK_NEW_PORT, (Word)d, address_in(pid), (Word)name, strlen(name));
    if (!address) {
        door_done(d);
        return NO_PORT;
    }
    open_door(d, address);
    return handle_of(d);
}

EXPORT int driver_lock_driver(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    if (!d || !d->driver->handle) return -1;
    ask4(NULL, ASK_LOCK_DRIVER, (Word)d->driver, 0, 0, 0);
    return 0;
}

/* ---- monitors */

static struct Sight **sight_of(struct Door *d, const ErlDrvMonitor *m)
{
    Word number;
    memcpy(&number, m, sizeof number);
    struct Sight **at = &d->sights;
    while (*at && (*at)->number != number) at = &(*at)->next;
    return at;
}
EXPORT int driver_monitor_process(ErlDrvPort p, ErlDrvTermData pid, ErlDrvMonitor *to)
{
    struct Door *d = door_of(p);
    if (!d || !d->driver->does.process_exit) return -1;
    Word number = (shown(pid) & 15) == PID_ADDRESS ? ask4(NULL, ASK_MONITOR, address_in(pid), d->address, 0, 0) : 0;
    if (!number) return 1;
    struct Sight *s = malloc(sizeof *s);
    if (!s) abort();
    *s = (struct Sight){d->sights, number, pid};
    d->sights = s;
    memset(to, 0, sizeof *to);
    memcpy(to, &number, sizeof number);
    return 0;
}
EXPORT int driver_demonitor_process(ErlDrvPort p, const ErlDrvMonitor *m)
{
    struct Door *d = door_of(p);
    if (!d) return -1;
    struct Sight **at = sight_of(d, m), *s = *at;
    if (!s) return 1;
    *at = s->next;
    ask4(NULL, ASK_DEMONITOR, s->number, 0, 0, 0);
    free(s);
    return 0;
}
EXPORT ErlDrvTermData driver_get_monitored_process(ErlDrvPort p, const ErlDrvMonitor *m)
{
    struct Door *d = door_of(p);
    struct Sight *s = d ? *sight_of(d, m) : NULL;
    return s ? s->pid : NIL ^ FACE;
}

/* ---- work on another thread. There is one for it, as `erl` starts it. */

struct Work { struct Work *next; struct Door *door; ErlDrvPDL lock; void (*run)(void *), *data, (*free)(void *); };
static struct Work *work_first, **work_last = &work_first;
static pthread_mutex_t work_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t work_came = PTHREAD_COND_INITIALIZER;

static void *do_work(void *unused)
{
    (void)unused;
    for (;;) {
        pthread_mutex_lock(&work_lock);
        while (!work_first) pthread_cond_wait(&work_came, &work_lock);
        struct Work *w = work_first;
        work_first = w->next;
        if (!work_first) work_last = &work_first;
        pthread_mutex_unlock(&work_lock);
        w->run(w->data);
        add_event(w->door, (struct Event){.file = -1, .data = w->data, .free = w->free, .lock = w->lock, .driver = w->door->driver});
        door_done(w->door);
        free(w);
    }
    return NULL;
}
EXPORT long driver_async(ErlDrvPort p, unsigned *key, void (*run)(void *), void *data, void (*release)(void *))
{
    static bool has_thread;
    static long last;
    struct Door *d = door_of(p);
    if (!d) return -1;
    if (key) *key = 0;
    struct Work *w = malloc(sizeof *w);
    if (!w) abort();
    *w = (struct Work){NULL, d, d->lock, run, data, release};
    d->count++, d->driver->users++;
    if (w->lock) driver_pdl_inc_refc(w->lock);
    pthread_mutex_lock(&work_lock);
    long id = ++last;
    *work_last = w, work_last = &w->next;
    if (!has_thread) {
        pthread_t t;
        has_thread = pthread_create(&t, NULL, do_work, NULL) == 0;
        if (has_thread) pthread_detach(t);
    }
    pthread_cond_signal(&work_came);
    pthread_mutex_unlock(&work_lock);
    return id;
}
EXPORT unsigned driver_async_port_key(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    return d ? (unsigned)(d->address & 0xfffffff) : 0;
}

/* ---- drivers */

/* One that needs the code of a driver is done with it. */
void driver_done(struct Driver *r)
{
    if (--r->users == 0 && r->leaving) tell_engine(0);
}

static struct Driver *drivers;
static pthread_mutex_t drivers_lock = PTHREAD_MUTEX_INITIALIZER;

static struct Driver *new_driver(void *handle, ErlDrvEntry *entry)
{
    struct Driver *r = calloc(1, sizeof *r);
    if (!r) abort();
    r->handle = handle, r->entry = entry, r->does = *entry;
    if (entry->major_version < 3 || (entry->major_version == 3 && entry->minor_version < 2)) r->does.emergency_close = NULL;
    pthread_mutex_lock(&drivers_lock);
    r->next = drivers;
    drivers = r;
    pthread_mutex_unlock(&drivers_lock);
    return r;
}
static void drop_driver(struct Driver *r)
{
    pthread_mutex_lock(&drivers_lock);
    struct Driver **at = &drivers;
    while (*at && *at != r) at = &(*at)->next;
    if (*at) *at = r->next;
    pthread_mutex_unlock(&drivers_lock);
    free(r);
}
/* What the engine has to know of a driver before it calls it. */
static Word abilities(struct Driver *r)
{
    return (r->does.outputv ? 1 : 0) | (r->does.control ? 2 : 0) | (r->does.call ? 4 : 0) | (Word)(r->does.driver_flags & 15) << 4;
}

/* Those that a driver brings along. They have no file of their own and nobody unloads them. */
EXPORT void add_driver_entry(ErlDrvEntry *entry)
{
    struct Driver *r = new_driver(NULL, entry);
    if (entry->init && entry->init()) drop_driver(r);
    else ask4(NULL, ASK_ADD_DRIVER, (Word)r, (Word)entry->driver_name, strlen(entry->driver_name), abilities(r));
}
EXPORT int remove_driver_entry(ErlDrvEntry *entry)
{
    pthread_mutex_lock(&drivers_lock);
    struct Driver *r = drivers;
    while (r && r->entry != entry) r = r->next;
    pthread_mutex_unlock(&drivers_lock);
    if (!r || r->handle) return r ? -1 : 0;
    ask4(NULL, ASK_REMOVE_DRIVER, (Word)r, 0, 0, 0);
    drop_driver(r);
    return 1;
}

/* Those that are always there. */
extern const struct OwnDriver own_ram_files, own_programs, own_files, own_streams, own_datagrams, own_forker;
extern const struct OwnDriver *association_driver(void);
Word vm_nif_own_driver(uint32_t which, Word can[1])
{
    const struct OwnDriver *const all[] = {&own_ram_files, &own_programs, &own_files, &own_streams, &own_datagrams, &own_forker};
    const struct OwnDriver *own = which == 6 ? association_driver() : all[which];
    if (!own) return 0;
    struct Driver *r = new_driver(NULL, own->entry);
    r->start_with = own->start;
    can[0] = abilities(r);
    return (Word)r;
}

enum { NO_INIT = 1, FAILED_INIT, BAD_NAME, NAME_TOO_LONG, INCORRECT_VERSION, NOT_OPENED = 10 };
/* `path` is without its ending. Answers 0, or why not; then the driver, or a text and its length. */
static int load_driver(const char *path, const char *name, Word said[])
{
    char *whole = malloc(strlen(path) + 4);
    if (!whole) abort();
    strcat(strcpy(whole, path), ".so");
    void *handle = open_file_of(whole);
    if (!handle) {
        const char *e = dlerror();
        /* The name of the file in front of it says nothing new. */
        if (e && strstr(e, whole) == e) {
            const char *rest = e + strlen(whole);
            rest += strspn(rest, ": ");
            if (*rest) e = rest;
        }
        said[0] = (Word)strdup(e ? e : "");
        said[1] = strlen((char *)said[0]);
        free(whole);
        return NOT_OPENED;
    }
    free(whole);
    ErlDrvEntry *(*init)(void) = (ErlDrvEntry * (*)(void)) dlsym(handle, "driver_init");
    if (!init) init = (ErlDrvEntry * (*)(void)) dlsym(handle, "_driver_init");
    int why = NO_INIT;
    if (init) {
        ErlDrvEntry *e = init();
        why = FAILED_INIT;
        if (e) {
            why = INCORRECT_VERSION;
            if (e->extended_marker == EXTENDED_MARKER && e->major_version >= DRIVER_OLDEST_MAJOR
                && (e->major_version < DRIVER_MAJOR || (e->major_version == DRIVER_MAJOR && e->minor_version <= DRIVER_MINOR))) {
                why = BAD_NAME;
                if (!strcmp(name, e->driver_name)) {
                    struct Driver *r = new_driver(handle, e);
                    if (!e->init || !e->init()) {
                        said[0] = (Word)r, said[1] = abilities(r);
                        return 0;
                    }
                    drop_driver(r);
                    why = FAILED_INIT;
                }
            }
        }
    }
    dlclose(handle);
    return why;
}

/* ---- what happens to a port */

void write_port(char to[40], Word address)
{
    snprintf(to, 40, "#Port<0.%llu>", (unsigned long long)((((address >> 32) - 1) & 0xffffffff) << 31 | ((address - 1) & 0x7fffffff)));
}

static void missing(struct Door *d, const char *kind, const char *callback)
{
    char port[40], text[1200];
    const char *driver = d->driver_name;
    bool same = !strcmp(driver, d->name);
    write_port(port, d->address);
    snprintf(text, sizeof text, "%s: %s driver '%.255s' %s%.255s%sdoes not implement the %s callback!\n", port, kind, driver, same ? "" : "(", same ? "" : d->name,
             same ? "" : ") ", callback);
    log_text(text);
}

static void look(struct Door *d)
{
    ErlDrvEntry *does = &d->driver->does;
    d->woken = false;
    struct Event *all = take_events(d);
    while (all) {
        struct Event *e = all;
        all = e->next;
        if (d->ended) {
            drop_event(e);
            continue;
        }
        if (e->file < 0) {
            if (does->ready_async) e->free = NULL, does->ready_async(d->data, e->data);
            drop_event(e);
        } else {
            int file = e->file, way = e->way;
            drop_event(e);
            if (!still_selected(d, file, way)) continue;
            ErlDrvEvent event = (ErlDrvEvent)(intptr_t)file;
            void (*run)(ErlDrvData, ErlDrvEvent) = way == ERL_DRV_READ ? does->ready_input : does->ready_output;
            if (run) run(d->data, event);
            else {
                missing(d, way == ERL_DRV_READ ? "Input" : "Output", way == ERL_DRV_READ ? "ready_input()" : "ready_output()");
                select_file(d, file, way | ERL_DRV_USE_NO_CALLBACK, 0);
            }
            if (!d->ended) select_again(d, file, way);
        }
        after_callback(d);
    }
    if (!d->ended && d->due && steady_now() >= d->due) {
        d->due = 0;
        does->timeout(d->data);
        after_callback(d);
    }
}

/* Gives the driver the bytes it has to write. Those that see pieces get them in binaries of their own, which they may keep. The own ones keep
 * nothing without a copy, and get long binaries where they are. */
static bool is_size(Word w) { return !(w & 15); }
static void command(struct Door *d, struct enif_environment_t *env, ERL_NIF_TERM bytes, ERL_NIF_TERM sizes)
{
    ErlDrvEntry *does = &d->driver->does;
    unsigned char *at;
    size_t size;
    if (!bytes_of(env, bytes, &at, &size, true)) return;
    if (!does->outputv) {
        if (!does->output) return;
        char *copy = memcpy(piece(env, size + 1), at, size);
        does->output(d->data, copy, size);
        return;
    }
    /* A tuple: for each piece its size, below 0 if it shares a binary with others of that kind, or a long binary itself. In front is one
     * without anything, where drivers put a header. */
    const Word *all = shown(sizes) == NIL ? NULL : object(sizes);
    int n = all ? (int)(all[0] >> 8) : 0;
    /* The stream driver only keeps what driver_enqv copies from a vector without binaries. */
    bool borrow = does->outputv == own_streams.entry->outputv;
    size_t shared = 0;
    for (int i = 1; !borrow && i <= n; i++) if (is_size(all[i]) && (int64_t)all[i] < 0) shared += (size_t)-((int64_t)all[i] >> 4);
    ErlIOVec v = {n + 1, size, piece(env, (size_t)(n + 1) * sizeof(SysIOVec)), piece(env, (size_t)(n + 1) * sizeof(ErlDrvBinary *))};
    ErlDrvBinary *common = shared ? driver_alloc_binary(shared) : NULL;
    char *to = common ? common->orig_bytes : NULL;
    v.iov[0] = (SysIOVec){NULL, 0}, v.binv[0] = NULL;
    for (int i = 1; i <= n; i++) {
        int64_t k = (int64_t)all[i] >> 4;
        if (!is_size(all[i])) {
            unsigned char *long_one;
            size_t there;
            bytes_of(env, beside(sizes, all[i]), &long_one, &there, true);
            v.size += there;
            v.iov[i] = (SysIOVec){long_one, there}, v.binv[i] = NULL;
            if (borrow || d->driver->start_with) continue;
            v.binv[i] = driver_alloc_binary(there);
            v.iov[i].iov_base = memcpy(v.binv[i]->orig_bytes, long_one, there);
        } else if (borrow) {
            size_t len = (size_t)(k < 0 ? -k : k);
            v.iov[i] = (SysIOVec){at, len}, v.binv[i] = NULL;
            at += len;
        } else if (k < 0) {
            v.iov[i] = (SysIOVec){memcpy(to, at, (size_t)-k), (size_t)-k}, v.binv[i] = common;
            to -= k, at -= k;
        } else if (k == 0) v.iov[i] = (SysIOVec){NULL, 0}, v.binv[i] = NULL;
        else {
            v.binv[i] = driver_alloc_binary((size_t)k);
            v.iov[i] = (SysIOVec){memcpy(v.binv[i]->orig_bytes, at, (size_t)k), (size_t)k};
            at += k;
        }
    }
    if (borrow) return does->outputv(d->data, &v);
    /* The driver may change the vector, but these are what was made for it. */
    ErlDrvBinary **mine = memcpy(piece(env, (size_t)(n + 1) * sizeof *mine), v.binv, (size_t)(n + 1) * sizeof *mine);
    does->outputv(d->data, &v);
    for (int i = 1; i <= n; i++) if (mine[i] != common) driver_free_binary(mine[i]);
    driver_free_binary(common);
}

/* 0 stands for `badarg`. */
static ERL_NIF_TERM control(struct Door *d, struct enif_environment_t *env, ERL_NIF_TERM bytes, unsigned number)
{
    unsigned char *at;
    size_t size;
    if (!d->driver->does.control || !bytes_of(env, bytes, &at, &size, true)) return 0;
    char here[64], *to = here, *copy = memcpy(piece(env, size + 1), at, size);
    ssize_t n = d->driver->does.control(d->data, number, copy, size, &to, sizeof here);
    if (n < 0) return 0;
    if (!to) return NIL ^ FACE;
    ERL_NIF_TERM t;
    if (!(d->control_flags & PORT_CONTROL_FLAG_BINARY)) {
        t = enif_make_string_len(env, to, (size_t)n, ERL_NIF_LATIN1);
        if (to != here) driver_free(to);
        return t;
    }
    /* In a buffer of its own it is a whole binary, whatever `n` is. */
    ErlDrvBinary *b = to == here ? NULL : (ErlDrvBinary *)to;
    size_t length = b ? (size_t)b->orig_size : (size_t)n;
    unsigned char *into = enif_make_new_binary(env, length, &t);
    if (length) memcpy(into, b ? b->orig_bytes : here, length);
    driver_free_binary(b);
    return t;
}
static ERL_NIF_TERM call(struct Door *d, struct enif_environment_t *env, ERL_NIF_TERM bytes, unsigned number)
{
    unsigned char *at;
    size_t size;
    if (!d->driver->does.call || !bytes_of(env, bytes, &at, &size, true)) return 0;
    char here[256], *to = here, *copy = memcpy(piece(env, size + 1), at, size);
    unsigned flags = 0;
    ssize_t n = d->driver->does.call(d->data, number, copy, size, &to, sizeof here, &flags);
    ERL_NIF_TERM t = 0;
    if (n > 0 && (unsigned char)to[0] == 131 && read_term(env, to, (size_t)n, &t, false, true)) {
        ERL_NIF_TERM two[2] = {enif_make_atom(env, "ok"), t};
        t = enif_make_tuple_from_array(env, two, 2);
    } else t = 0;
    if (to != here && to != copy && !(flags & DRIVER_CALL_KEEP_BUFFER)) driver_free(to);
    return t;
}

static ERL_NIF_TERM information(struct Door *d, struct enif_environment_t *env)
{
    ERL_NIF_TERM list = NIL ^ FACE;
    for (struct Sight *s = d->sights; s; s = s->next) list = enif_make_list_cell(env, s->pid, list);
    ERL_NIF_TERM all[4] = {enif_make_uint64(env, d->size), enif_make_int64(env, d->os_pid), list, enif_make_uint64(env, sizeof *d + d->size + d->line_used)};
    return enif_make_tuple_from_array(env, all, 4);
}

static unsigned number_in(ERL_NIF_TERM t) { return (unsigned)(shown(t) >> 4); }
static ERL_NIF_TERM caller_in(ERL_NIF_TERM t)
{
    Word a;
    return address_of(t, PID, &a) ? addressed(a) : NIL ^ FACE;
}

static ERL_NIF_TERM start(struct enif_environment_t *env, struct Driver *r, const ERL_NIF_TERM a[], struct Door **to)
{
    Word address = 0;
    unsigned char *at;
    size_t size;
    if (!address_of(a[1], PORT, &address) || !bytes_of(env, a[3], &at, &size, true)) abort();
    char *text = memcpy(piece(env, size + 1), at, size);
    text[size] = 0;
    struct Door *d = *to = current = new_door(r, text);
    d->connected = d->caller = caller_in(a[2]);
    d->low = shown(a[6]) >> 4, d->high = shown(a[7]) >> 4;
    if (d->high == 0) d->low = d->high = BUSY_MSGQ_DISABLED;
    d->limits_changed = true;
    open_door(d, address);
    d->starting = true;
    d->waits_for_ack = r->does.driver_flags & ERL_DRV_FLAG_USE_INIT_ACK;
    ErlDrvData data = NULL;
    Word why = 0;
    if (r->does.start || r->start_with) {
        errno = 0;
        data = r->start_with ? r->start_with(handle_of(d), env, a[8]) : r->does.start(handle_of(d), text);
        int code = errno;
        if (refuses(data, code, &why)) {
            /* It never was. */
            d->unlinks = true, d->waits_for_ack = false;
            acknowledge(d, why);
            end_door(d);
            d->reason = shown(enif_make_atom(NULL, "normal"));
            return small((Word)d) ^ FACE;
        }
    }
    d->starting = false;
    d->data = data;
    if (!d->waits_for_ack && !d->acked) acknowledge(d, 0);
    /* Only now, so `start` does not see them. */
    d->flags = (int)number_in(a[4]) & (PORT_FLAG_BINARY | PORT_FLAG_LINE);
    d->soft_eof = number_in(a[4]) & 4;
    d->line_most = shown(a[5]) >> 4;
    after_callback(d);
    return small((Word)d) ^ FACE;
}

/* Does a job, and says in `said` what has become of the port. */
ERL_NIF_TERM drive(struct enif_environment_t *env, Word at, const ERL_NIF_TERM a[], Word said[])
{
    int what = (int)number_in(a[0]);
    struct Door *d = (struct Door *)at;
    ERL_NIF_TERM t = atom(0);
    memset(said, 0, 6 * sizeof *said);
    current = NULL;
    switch (what) {
    case LOAD: {
        char *path = (char *)(shown(a[1]) >> 4), *name = (char *)(shown(a[2]) >> 4);
        t = small(load_driver(path, name, said)) ^ FACE;
        free(path), free(name);
        return t;
    }
    case DROP: {
        struct Driver *r = (struct Driver *)at;
        /* The engine hears of it when nobody needs the code any more. */
        r->leaving = true;
        if (r->users) return small(0) ^ FACE;
        if (r->does.finish) r->does.finish();
        void *handle = r->handle;
        drop_driver(r);
        if (handle) dlclose(handle);
        return small(1) ^ FACE;
    }
    case START: t = start(env, (struct Driver *)at, a, &d); break;
    }
    current = d;
    if (!d->ended) {
        switch (what) {
        case COMMAND: case CONTROL: case CALL:
            d->caller = caller_in(a[1]);
            if (what == COMMAND) command(d, env, a[2], a[3]);
            else t = (what == CONTROL ? control : call)(d, env, a[2], number_in(a[3]));
            d->caller = NIL ^ FACE;
            after_callback(d);
            break;
        case LOOK: look(d); break;
        case DOWN: {
            struct Sight **s = &d->sights;
            Word number = shown(a[1]) >> 4;
            while (*s && (*s)->number != number) s = &(*s)->next;
            if (!*s) break;
            ErlDrvMonitor m;
            memset(&m, 0, sizeof m);
            memcpy(&m, &number, sizeof number);
            d->driver->does.process_exit(d->data, &m);
            /* It is known until here, unless the driver has ended it. */
            s = sight_of(d, &m);
            if (*s) {
                struct Sight *old = *s;
                *s = old->next;
                free(old);
            }
            after_callback(d);
            break;
        }
        case CLOSE:
            /* If it may, the driver writes what it has first. It hears of nobody any more. */
            forget_sights(d);
            d->busy = false;
            d->closing = number_in(a[1]) && d->size;
            if (d->closing && d->driver->does.flush) d->driver->does.flush(d->data);
            if (!d->closing || !d->size) end_door(d);
            break;
        case CONNECT: d->connected = caller_in(a[1]); break;
        case INFO: t = information(d, env); break;
        case EMERGENCY: if (d->driver->does.emergency_close) d->driver->does.emergency_close(d->data); break;
        }
    } else if (what != START) t = 0;
    said[0] = (d->busy ? IS_BUSY : 0) | (d->closing ? IS_CLOSING : 0) | (d->ended ? HAS_ENDED : 0) | (d->unlinks ? UNLINKS : 0)
              | (d->acked ? ACKNOWLEDGED | d->refused >> 4 << REFUSED_SHIFT : 0) | (d->limits_changed ? NEW_LIMITS : 0)
              | (d->before_eof ? BEFORE_EOF : 0);
    said[1] = (Word)d->due, said[2] = d->bytes_in, said[3] = d->reason, said[4] = d->low, said[5] = d->high;
    d->unlinks = d->acked = d->limits_changed = d->before_eof = false;
    d->bytes_in = 0;
    env->spent += d->spent;
    d->spent = 0;
    current = NULL;
    /* From now on the engine does not need it. */
    if (d->ended) door_done(d);
    return t;
}

/* ---- the system */

EXPORT void driver_system_info(ErlNifSysInfo *to, size_t size)
{
    /* The oldest drivers know of the first six fields. */
    if (size < offsetof(ErlNifSysInfo, async_threads)) abort();
    enif_system_info(to, size);
}
EXPORT int erl_drv_getenv(const char *key, char *value, size_t *size) { return enif_getenv(key, value, size); }
EXPORT int erl_drv_putenv(const char *key, char *value)
{
    ask4(NULL, ASK_SET_VARIABLE, (Word)key, strlen(key), (Word)value, strlen(value));
    return 0;
}
EXPORT void dtrace_drvport_str(ErlDrvPort p, char *to)
{
    struct Door *d = door_of(p);
    write_port(to, d ? d->address : 0);
}

#ifdef __linux__
/* OTP 29 can learn names from the running libc even with older build headers.
 * Keep the lookup optional on systems without this GNU extension. */
extern const char *strerrorname_np(int) __attribute__((weak));
#endif

EXPORT char *erl_errno_id(int code)
{
    switch (code) {
    case EPERM: return "eperm"; case ENOENT: return "enoent"; case ESRCH: return "esrch";
    case EINTR: return "eintr"; case EIO: return "eio"; case ENXIO: return "enxio";
    case E2BIG: return "e2big"; case ENOEXEC: return "enoexec"; case EBADF: return "ebadf";
    case ECHILD: return "echild"; case EDEADLK: return "edeadlk"; case ENOMEM: return "enomem";
    case EACCES: return "eacces"; case EFAULT: return "efault"; case ENOTBLK: return "enotblk";
    case EBUSY: return "ebusy"; case EEXIST: return "eexist"; case EXDEV: return "exdev";
    case ENODEV: return "enodev"; case ENOTDIR: return "enotdir"; case EISDIR: return "eisdir";
    case EINVAL: return "einval"; case ENFILE: return "enfile"; case EMFILE: return "emfile";
    case ENOTTY: return "enotty"; case ETXTBSY: return "etxtbsy"; case EFBIG: return "efbig";
    case ENOSPC: return "enospc"; case ESPIPE: return "espipe"; case EROFS: return "erofs";
    case EMLINK: return "emlink"; case EPIPE: return "epipe"; case EDOM: return "edom";
    case ERANGE: return "erange"; case EAGAIN: return "eagain"; case EINPROGRESS: return "einprogress";
    case EALREADY: return "ealready"; case ENOTSOCK: return "enotsock"; case EDESTADDRREQ: return "edestaddrreq";
    case EMSGSIZE: return "emsgsize"; case EPROTOTYPE: return "eprototype"; case ENOPROTOOPT: return "enoprotoopt";
    case EPROTONOSUPPORT: return "eprotonosupport"; case ESOCKTNOSUPPORT: return "esocktnosupport"; case ENOTSUP: return "enotsup";
    case EPFNOSUPPORT: return "epfnosupport"; case EAFNOSUPPORT: return "eafnosupport"; case EADDRINUSE: return "eaddrinuse";
    case EADDRNOTAVAIL: return "eaddrnotavail"; case ENETDOWN: return "enetdown"; case ENETUNREACH: return "enetunreach";
    case ENETRESET: return "enetreset"; case ECONNABORTED: return "econnaborted"; case ECONNRESET: return "econnreset";
    case ENOBUFS: return "enobufs"; case EISCONN: return "eisconn"; case ENOTCONN: return "enotconn";
    case ESHUTDOWN: return "eshutdown"; case ETOOMANYREFS: return "etoomanyrefs"; case ETIMEDOUT: return "etimedout";
    case ECONNREFUSED: return "econnrefused"; case ELOOP: return "eloop"; case ENAMETOOLONG: return "enametoolong";
    case EHOSTDOWN: return "ehostdown"; case EHOSTUNREACH: return "ehostunreach"; case ENOTEMPTY: return "enotempty";
    case EUSERS: return "eusers"; case EDQUOT: return "edquot"; case ESTALE: return "estale";
    case EREMOTE: return "eremote"; case ENOLCK: return "enolck"; case ENOSYS: return "enosys";
    case EOVERFLOW: return "eoverflow"; case ECANCELED: return "ecanceled"; case EIDRM: return "eidrm";
    case ENOMSG: return "enomsg"; case EILSEQ: return "eilseq"; case EBADMSG: return "ebadmsg";
    case EMULTIHOP: return "emultihop"; case ENODATA: return "enodata"; case ENOLINK: return "enolink";
    case ENOSR: return "enosr"; case ENOSTR: return "enostr"; case EPROTO: return "eproto";
    case ETIME: return "etime"; case ENOTRECOVERABLE: return "enotrecoverable"; case EOWNERDEAD: return "eownerdead";
#ifdef __linux__
    case ECHRNG: return "echrng";
    case EL2NSYNC: return "el2nsync";
    case EL3HLT: return "el3hlt";
    case EL3RST: return "el3rst";
    case ELNRNG: return "elnrng";
    case EUNATCH: return "eunatch";
    case ENOCSI: return "enocsi";
    case EL2HLT: return "el2hlt";
    case EBADE: return "ebade";
    case EBADR: return "ebadr";
    case EXFULL: return "exfull";
    case ENOANO: return "enoano";
    case EBADRQC: return "ebadrqc";
    case EBADSLT: return "ebadslt";
    case EBFONT: return "ebfont";
    case ENONET: return "enonet";
    case ENOPKG: return "enopkg";
    case EADV: return "eadv";
    case ESRMNT: return "esrmnt";
    case ECOMM: return "ecomm";
    case EDOTDOT: return "edotdot";
    case ENOTUNIQ: return "enotuniq";
    case EBADFD: return "ebadfd";
    case EREMCHG: return "eremchg";
    case ELIBACC: return "elibacc";
    case ELIBBAD: return "elibbad";
    case ELIBSCN: return "elibscn";
    case ELIBMAX: return "elibmax";
    case ELIBEXEC: return "elibexec";
    case EUCLEAN: return "euclean";
    case ENOTNAM: return "enotnam";
    case ENAVAIL: return "enavail";
    case EREMOTEIO: return "eremoteio";
#endif
#ifdef __APPLE__
    case EOPNOTSUPP: return "eopnotsupp"; case EPROCLIM: return "eproclim"; case EBADRPC: return "ebadrpc"; case ERPCMISMATCH: return "erpcmismatch";
    case EPROGUNAVAIL: return "eprogunavail"; case EPROGMISMATCH: return "eprogmismatch"; case EPROCUNAVAIL: return "eprocunavail";
    case EFTYPE: return "eftype";
#endif
    }
#if defined(__linux__) && (defined(BLEAM_OTP28_HAS_EFTYPE) || defined(BLOOM_OTP28_HAS_EFTYPE))
    /* OTP 28 compiled its table from its own headers. Our stock 28.5 lacks this name. */
    if (code == EFTYPE && interface_minor() < 18) return "eftype";
#endif
    /* Only OTP 29 knows these, and calls all others by their number. */
    if (interface_minor() < 18) return "unknown";
#ifdef __linux__
    switch (code) {
    case ERESTART: return "erestart";
    case ESTRPIPE: return "estrpipe";
    case EISNAM: return "eisnam";
    case ENOMEDIUM: return "enomedium";
    case EMEDIUMTYPE: return "emediumtype";
    case ENOKEY: return "enokey";
    case EKEYEXPIRED: return "ekeyexpired";
    case EKEYREVOKED: return "ekeyrevoked";
    case EKEYREJECTED: return "ekeyrejected";
    case ERFKILL: return "erfkill";
    case EHWPOISON: return "ehwpoison";
    }
    if (strerrorname_np) {
        const char *id = strerrorname_np(code);
        if (id && !strcmp(id, "EFTYPE")) return "eftype";
    }
#ifdef EFTYPE
    else if (code == EFTYPE) return "eftype";
#endif
#endif
#ifdef __APPLE__
    switch (code) {
    case EAUTH: return "eauth"; case ENEEDAUTH: return "eneedauth"; case EPWROFF: return "epwroff"; case EDEVERR: return "edeverr";
    case EBADEXEC: return "ebadexec"; case EBADARCH: return "ebadarch"; case ESHLIBVERS: return "eshlibvers"; case EBADMACHO: return "ebadmacho";
    case ENOATTR: return "enoattr"; case ENOPOLICY: return "enopolicy"; case EQFULL: return "eqfull";
    }
#endif
    static _Thread_local char other[24];
    snprintf(other, sizeof other, "errno_%d", code);
    return other;
}

/* ---- the same as for libraries, by other names */

EXPORT ErlNifTime erl_drv_monotonic_time(int unit) { return enif_monotonic_time(unit); }
EXPORT ErlNifTime erl_drv_time_offset(int unit) { return enif_time_offset(unit); }
EXPORT ErlNifTime erl_drv_convert_time_unit(ErlNifTime t, int from, int to) { return enif_convert_time_unit(t, from, to); }
#define SAME(answer, name, parameters, arguments) answer enif_##name parameters; EXPORT answer erl_drv_##name parameters { return enif_##name arguments; }
#define SAME_VOID(name, parameters, arguments) void enif_##name parameters; EXPORT void erl_drv_##name parameters { enif_##name arguments; }
SAME(ErlNifMutex *, mutex_create, (char *name), (name))
SAME_VOID(mutex_destroy, (ErlNifMutex *m), (m))
SAME(int, mutex_trylock, (ErlNifMutex *m), (m))
SAME_VOID(mutex_lock, (ErlNifMutex *m), (m))
SAME_VOID(mutex_unlock, (ErlNifMutex *m), (m))
SAME(char *, mutex_name, (ErlNifMutex *m), (m))
SAME(ErlNifCond *, cond_create, (char *name), (name))
SAME_VOID(cond_destroy, (ErlNifCond *c), (c))
SAME_VOID(cond_signal, (ErlNifCond *c), (c))
SAME_VOID(cond_broadcast, (ErlNifCond *c), (c))
SAME_VOID(cond_wait, (ErlNifCond *c, ErlNifMutex *m), (c, m))
SAME(char *, cond_name, (ErlNifCond *c), (c))
SAME(ErlNifRWLock *, rwlock_create, (char *name), (name))
SAME_VOID(rwlock_destroy, (ErlNifRWLock *l), (l))
SAME(int, rwlock_tryrlock, (ErlNifRWLock *l), (l))
SAME_VOID(rwlock_rlock, (ErlNifRWLock *l), (l))
SAME_VOID(rwlock_runlock, (ErlNifRWLock *l), (l))
SAME(int, rwlock_tryrwlock, (ErlNifRWLock *l), (l))
SAME_VOID(rwlock_rwlock, (ErlNifRWLock *l), (l))
SAME_VOID(rwlock_rwunlock, (ErlNifRWLock *l), (l))
SAME(char *, rwlock_name, (ErlNifRWLock *l), (l))
SAME(int, tsd_key_create, (char *name, ErlNifTSDKey *to), (name, to))
SAME_VOID(tsd_key_destroy, (ErlNifTSDKey k), (k))
SAME_VOID(tsd_set, (ErlNifTSDKey k, void *data), (k, data))
SAME(void *, tsd_get, (ErlNifTSDKey k), (k))
SAME(ErlNifThreadOpts *, thread_opts_create, (char *name), (name))
SAME_VOID(thread_opts_destroy, (ErlNifThreadOpts *o), (o))
SAME(int, thread_create, (char *name, ErlNifTid *to, void *(*run)(void *), void *argument, ErlNifThreadOpts *o), (name, to, run, argument, o))
SAME(ErlNifTid, thread_self, (void), ())
SAME(int, equal_tids, (ErlNifTid a, ErlNifTid b), (a, b))
SAME(char *, thread_name, (ErlNifTid t), (t))
SAME_VOID(thread_exit, (void *answer), (answer))
SAME(int, thread_join, (ErlNifTid t, void **answer), (t, answer))
