#ifdef __APPLE__
/* Waiting for files, for the objects of libraries and for the ports of drivers. A thread of its own waits. It sends the messages, or tells
 * the port.
 *
 * On macOS the kernel remembers the sockets, with `kqueue`. Whoever wants one tells the kernel, and the thread sleeps on. For everything else it
 * uses `select` and is told of each change, because terminals and devices may mean something else to `kqueue`, or nothing. */
#ifdef __APPLE__
#define _DARWIN_UNLIMITED_SELECT
#endif
#include "driver.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/event.h>
#endif

enum { READ, WRITE, ERROR, WAYS };
enum { FOR_INPUT = 1 << READ, FOR_OUTPUT = 1 << WRITE, FOR_ANYTHING = (1 << WAYS) - 1 };
/* Somebody waits for a file: a process once, or a port as long as it wants. */
struct Wait {
    /* `on` is false while a port that wants it is being told. The thread `asked` the operating system for it, if that does not remember it. */
    bool wants, on, asked;
    struct Door *door;
    ErlNifPid to;
    struct enif_environment_t *env;
    ERL_NIF_TERM message;
};
struct File {
    /* Among those that the kernel does not remember. */
    struct File *next;
    int fd;
    /* The kernel remembers it, under this number, since another file can come to have the same `fd`. It has yet to say something about these ways. */
    bool known;
    uintptr_t serial;
    int asked;
    struct Wait wait[WAYS];
    /* The object of a library that it belongs to. NULL if ports wait for it. */
    struct Resource *resource;
    /* Its port wants to keep it, also when it does not wait for anything. */
    bool used;
    /* The thread waits for it at this moment, in this place. If it is given up meanwhile, the one that has to hear of that, the object
     * or this driver, hears of it when the thread is back. */
    bool polled, stopping;
    size_t place;
    /* It was closed already when somebody asked for it, and that is reported. If it is closed later nothing is heard of it, until somebody
     * asks for its number again. */
    bool closed, lost;
    struct Driver *driver;
};
/* All of them by their `fd`, and in a list those that the kernel does not remember. */
static struct File **files, *others;
static size_t files_room;
static pthread_mutex_t files_lock = PTHREAD_MUTEX_INITIALIZER;
static const short polls[WAYS] = {POLLIN, POLLOUT, POLLPRI};

static struct File *file_at(int fd) { return fd >= 0 && (size_t)fd < files_room ? files[fd] : NULL; }

static void *watch_files(void *none);
/* What wakes the thread: an event of the kernel's, or a byte in a pipe. */
#ifdef __APPLE__
static int kernel = -1;
static void open_alarm(void)
{
    kernel = kqueue();
    if (kernel < 0) abort();
    fcntl(kernel, F_SETFD, FD_CLOEXEC);
    struct kevent alarm;
    EV_SET(&alarm, 0, EVFILT_USER, EV_ADD | EV_CLEAR, 0, 0, NULL);
    if (kevent(kernel, &alarm, 1, NULL, 0, NULL)) abort();
}
static void ring(void)
{
    struct kevent alarm;
    EV_SET(&alarm, 0, EVFILT_USER, 0, NOTE_TRIGGER, 0, NULL);
    kevent(kernel, &alarm, 1, NULL, 0, NULL);
}
static bool can_be_known(int fd)
{
    struct stat about;
    return !fstat(fd, &about) && S_ISSOCK(about.st_mode);
}
/* Tells the kernel what is wanted of a file, in any case about these `ways`. It says each thing once. */
static void tell_kernel(struct File *f, int ways)
{
    static const int16_t kinds[WAYS] = {EVFILT_READ, EVFILT_WRITE, EVFILT_EXCEPT};
    for (int w = 0; w < WAYS; w++) {
        bool on = f->wait[w].on, asked = f->asked >> w & 1;
        /* Those that are asked for already can be asked for again: it may have been closed, and be another socket now. */
        if (on ? asked && !(ways >> w & 1) : !asked) continue;
        struct kevent one;
        EV_SET(&one, (uintptr_t)f->fd, kinds[w], on ? EV_ADD | EV_ONESHOT : EV_DELETE, on && w == ERROR ? NOTE_OOB : 0, 0, (void *)f->serial);
        /* If this fails it has been closed. Then nobody hears of it any more, as with the BEAM. */
        kevent(kernel, &one, 1, NULL, 0, NULL);
        f->asked = on ? f->asked | 1 << w : f->asked & ~(1 << w);
    }
}
#else
static int alarm_pipe[2] = {-1, -1};
static void open_alarm(void)
{
    if (pipe(alarm_pipe)) abort();
    for (int i = 0; i < 2; i++) fcntl(alarm_pipe[i], F_SETFL, O_NONBLOCK), fcntl(alarm_pipe[i], F_SETFD, FD_CLOEXEC);
}
static void ring(void) { (void)!write(alarm_pipe[1], "", 1); }
static bool can_be_known(int fd) { (void)fd; return false; }
static void tell_kernel(struct File *f, int ways) { (void)f, (void)ways; }
#endif

static struct File *new_file(int fd)
{
    static uintptr_t serial;
    if (!serial) {
        /* The first one of all. */
        open_alarm();
        pthread_t thread;
        if (pthread_create(&thread, NULL, watch_files, NULL)) abort();
        pthread_detach(thread);
    }
    struct File *f = calloc(1, sizeof *f);
    if (!f) abort();
    if ((size_t)fd >= files_room) {
        size_t room = 2 * (size_t)fd + 64;
        files = realloc(files, room * sizeof *files);
        if (!files) abort();
        memset(files + files_room, 0, (room - files_room) * sizeof *files);
        files_room = room;
    }
    f->fd = fd, f->serial = ++serial, f->closed = fcntl(fd, F_GETFD) < 0, f->known = can_be_known(fd);
    if (!f->known) f->next = others, others = f;
    return files[fd] = f;
}
static void drop_file(struct File *f)
{
    if (f->known) {
        for (int w = 0; w < WAYS; w++) f->wait[w].on = false;
        tell_kernel(f, 0);
    } else {
        struct File **at = &others;
        while (*at != f) at = &(*at)->next;
        *at = f->next;
    }
    files[f->fd] = NULL;
    free(f);
}
/* Somebody wants it again. It can have been closed without a word, and its number can be that of something else now. */
static void look_what_it_is(struct File *f)
{
    if (!f->known || can_be_known(f->fd)) return;
    f->known = false, f->asked = 0, f->next = others, others = f;
}
/* What is wanted of a file has changed. The thread sees that by itself only if the kernel tells it. */
static void look_again(void) { ring(); }
static bool wanted(const struct File *f) { return f->wait[READ].wants || f->wait[WRITE].wants || f->wait[ERROR].wants; }

/* Takes these ways to wait away from those who have them, and with the last one everything else. What comes back has to be given back
 * without the lock, because that may have to wait for the engine. */
static struct File take(struct File *f, int ways)
{
    struct File was = {.fd = f->fd};
    for (int w = 0; w < WAYS; w++) if (ways >> w & 1) was.wait[w] = f->wait[w], f->wait[w] = (struct Wait){0};
    if (wanted(f)) return was;
    was.resource = f->resource, was.stopping = f->stopping, was.driver = f->driver;
    f->resource = NULL, f->driver = NULL, f->stopping = f->used = false;
    return was;
}
static void give_back(struct File *was)
{
    for (int w = 0; w < WAYS; w++) {
        if (was->wait[w].door) door_done(was->wait[w].door);
        if (was->wait[w].env) enif_free_env(was->wait[w].env);
    }
    if (was->driver) driver_done(was->driver);
    if (was->resource) release(was->resource);
}

/* ---- what the log says about files, in the words of OTP */

static ERL_NIF_TERM module_of(struct Resource *r) { return atom(r->type->module); }
static ERL_NIF_TERM type_of(struct Resource *r) { return enif_make_atom(NULL, r->type->name); }

struct Text { char *at; size_t used, room; };
static void add(struct Text *t, const char *format, ...)
{
    for (;;) {
        va_list args;
        va_start(args, format);
        size_t n = (size_t)enif_vsnprintf(t->at + t->used, t->room - t->used, format, args);
        va_end(args);
        if (t->used + n < t->room) { t->used += n; return; }
        t->at = realloc(t->at, t->room = t->used + n + 200);
        if (!t->at) abort();
    }
}
static void log_and_free(struct Text *t)
{
    log_text(t->at);
    free(t->at);
}
static const char *driver_name(struct Door *d) { return d && !d->ended ? d->driver_name : "<unknown>"; }
static const char *port_name(struct Door *d) { return d && !d->ended ? d->name : "<unknown>"; }
static void add_port(struct Text *t, struct Door *d, const char *kind)
{
    char port[40];
    write_port(port, d->address);
    if (strcmp(d->driver_name, d->name)) add(t, "%s (%s) %s%s ", d->driver_name, d->name, kind, port);
    else add(t, "%s %s%s ", d->name, kind, port);
}
static struct Text port_selects(struct Door *d, int fd, int mode, int on)
{
    struct Text t = {0};
    add(&t, "driver_select(%p, %d,%s%s%s%s, %d) by ", (void *)d->address, fd, mode & ERL_DRV_READ ? " ERL_DRV_READ" : "", mode & ERL_DRV_WRITE ? " ERL_DRV_WRITE" : "",
        mode & ERL_DRV_USE ? " ERL_DRV_USE" : "", mode & (ERL_DRV_USE_NO_CALLBACK & ~ERL_DRV_USE) ? "_NO_CALLBACK" : "", on);
    add_port(&t, d, "driver ");
    return t;
}
static struct Text object_selects(struct Resource *r, int fd, int flags, ERL_NIF_TERM message)
{
    struct Text t = {0};
    add(&t, "enif_select(_, %d,%s%s%s, %T:%T, %T) ", fd, flags & ERL_NIF_SELECT_READ ? " READ" : "", flags & ERL_NIF_SELECT_WRITE ? " WRITE" : "",
        flags & ERL_NIF_SELECT_STOP ? " STOP" : flags & ERL_NIF_SELECT_CANCEL ? " CANCEL" : "", module_of(r), type_of(r), message);
    return t;
}
/* These ports have ended and have left the file behind. Whether nobody else had it. */
static bool log_left(struct File *was)
{
    static const char *const kinds[2] = {"Input", "Output"};
    bool all = !was->resource;
    for (int w = READ; w <= WRITE; w++) {
        struct Door *d = was->wait[w].door;
        if (!d) continue;
        if (!d->ended) { all = false; continue; }
        struct Text t = {0};
        char port[40];
        write_port(port, d->address);
        add(&t, "%s: %s: %s driver gone away without deselecting!\n", port, port_name(d), kinds[w]);
        log_and_free(&t);
    }
    return all;
}
/* Somebody else has taken this file over. */
static void log_taken(struct Text t, struct File *was)
{
    if (log_left(was)) return free(t.at);
    add(&t, "stealing control of fd=%d from ", was->fd);
    if (was->resource) {
        static const char *const kinds[WAYS] = {"in", "out", "err"};
        const char *with = "with";
        add(&t, "resource %T:%T", module_of(was->resource), type_of(was->resource));
        for (int w = 0; w < WAYS; w++) if (was->wait[w].wants) add(&t, " %s %s-pid %T", with, kinds[w], was->wait[w].to.pid), with = "and";
    } else {
        struct Door *in = was->wait[READ].door, *out = was->wait[WRITE].door;
        if (in && !in->ended) add(&t, "input driver "), add_port(&t, in, ""); else in = NULL;
        if (out && !out->ended) add(&t, in ? "and output driver " : "output driver "), add_port(&t, out, "");
    }
    add(&t, "\n");
    log_and_free(&t);
}
/* It should have been stopped, and that is called off, or repeated. */
static void log_before_stop(struct Text t, struct File *was)
{
    if (was->driver) add(&t, "called before stop_select was called for driver '%s'\n", was->driver->does.driver_name);
    else if (was->resource) add(&t, "called before stop was called for NIF resource %T:%T\n", module_of(was->resource), type_of(was->resource));
    else add(&t, "ignored repeated call\n");
    log_and_free(&t);
}
/* It has been closed while somebody waited for it. */
static void log_closed(struct File *was)
{
    struct Text t = {0};
    struct Door *in = was->wait[READ].door, *out = was->wait[WRITE].door;
    bool reads = was->wait[READ].wants, writes = was->wait[WRITE].wants;
    if (!reads && !writes) add(&t, "Bad fd in erts_poll()! fd=%d\n", was->fd);
    else {
        add(&t, "Bad %s fd in erts_poll()! fd=%d, ", reads && writes ? "input/output" : reads ? "input" : "output", was->fd);
        char a[40], b[40];
        if (in) write_port(a, in->address);
        if (out) write_port(b, out->address);
        if (was->resource) add(&t, "resource={%T,%T}\n", module_of(was->resource), type_of(was->resource));
        else if (reads && writes && in != out) add(&t, "ports=%s/%s, drivers=%s/%s, names=%s/%s\n", a, b, driver_name(in), driver_name(out), port_name(in), port_name(out));
        else add(&t, "port=%s, driver=%s, name=%s\n", reads ? a : b, driver_name(reads ? in : out), port_name(reads ? in : out));
    }
    log_and_free(&t);
}
/* Files with such numbers cannot exist. */
static bool too_large(int fd) { return fd >= getdtablesize(); }
static void log_too_large(struct Text t, int fd)
{
    add(&t, "failed: fd=%d is larger than the largest allowed fd=%d\n", fd, getdtablesize() - 1);
    log_and_free(&t);
}

/* ---- the thread */

/* `poll`, which on macOS does not know devices such as /dev/tty. There it is made of `select`. */
static void wait_for(struct pollfd *all, size_t n)
{
#ifdef __APPLE__
    static fd_mask *sets[3];
    static size_t room;
    static const short kinds[3] = {POLLIN, POLLOUT, POLLPRI};
    int most = 0;
    for (size_t i = 0; i < n; i++) if (all[i].fd > most) most = all[i].fd;
    size_t words = (size_t)most / NFDBITS + 1;
    if (words > room) {
        room = 2 * words;
        for (int k = 0; k < 3; k++) if (!(sets[k] = realloc(sets[k], room * sizeof(fd_mask)))) abort();
    }
    for (int k = 0; k < 3; k++) memset(sets[k], 0, words * sizeof(fd_mask));
    for (size_t i = 0; i < n; i++) {
        for (int k = 0; k < 3; k++) if (all[i].events & kinds[k]) sets[k][all[i].fd / NFDBITS] |= (fd_mask)1 << all[i].fd % NFDBITS;
    }
    int found = select(most + 1, (fd_set *)sets[0], (fd_set *)sets[1], (fd_set *)sets[2], NULL);
    bool closed = found < 0 && errno == EBADF;
    for (size_t i = 0; i < n; i++) {
        if (closed && fcntl(all[i].fd, F_GETFD) < 0) all[i].revents = POLLNVAL;
        for (int k = 0; k < 3 && found > 0; k++) if (sets[k][all[i].fd / NFDBITS] >> all[i].fd % NFDBITS & 1) all[i].revents |= kinds[k];
    }
#else
    poll(all, (nfds_t)n, -1);
#endif
}

static void stop_waiting(struct Driver *driver, int fd)
{
    if (driver->does.stop_select) return driver->does.stop_select((ErlDrvEvent)(intptr_t)fd, NULL);
    struct Text t = {0};
    add(&t, "Driver does not implement stop_select callback (event=%d, private=%p)!\n", fd, NULL);
    log_and_free(&t);
}

/* What has happened to a file, and to whom that has to be said. */
struct Ready { struct File file; enum { STOPPED, CLOSED, LEFT, READY } what; };

/* Takes out what those are waiting for who can go on in these `ways`. False if that is nobody. */
static bool take_ready(struct File *f, int ways, struct Ready *to)
{
    int ready = 0, left = 0;
    for (int w = 0; w < WAYS; w++) {
        struct Wait *one = &f->wait[w];
        if (!one->on || !(ways >> w & 1)) continue;
        if (one->door && one->door->ended) left |= 1 << w; else ready |= 1 << w;
    }
    if (left) {
        *to = (struct Ready){.what = LEFT, .file = take(f, left)};
        if (!wanted(f)) drop_file(f);
        return true;
    }
    if (!ready) return false;
    *to = (struct Ready){.what = READY, .file = {.fd = f->fd}};
    for (int w = 0; w < WAYS; w++) {
        if (!(ready >> w & 1)) continue;
        to->file.wait[w] = f->wait[w];
        /* A port is told until it no longer wants to be. A process is told once. */
        if (f->wait[w].door) f->wait[w].on = false, f->wait[w].door->count++; else f->wait[w] = (struct Wait){0};
    }
    return true;
}
/* The same for a file that the thread has asked for itself. */
static bool take_other(struct File *f, short seen, struct Ready *to)
{
    if (seen & POLLNVAL && !f->stopping && !f->closed) {
        f->lost = true;
        for (int w = 0; w < WAYS; w++) f->wait[w].on = false;
        return false;
    }
    if (f->stopping || seen & POLLNVAL) {
        to->what = f->stopping ? STOPPED : CLOSED;
        to->file = take(f, FOR_ANYTHING);
        drop_file(f);
        return true;
    }
    int ways = 0;
    for (int w = 0; w < WAYS; w++) if (f->wait[w].asked && seen & (polls[w] | POLLERR | POLLHUP)) ways |= 1 << w;
    return take_ready(f, ways, to);
}
static void say_ready(struct Ready *r)
{
    struct File *f = &r->file;
    switch (r->what) {
    case STOPPED: if (f->driver) stop_waiting(f->driver, f->fd); else stop_object(f->resource, f->fd, false); break;
    case CLOSED: log_closed(f); break;
    case LEFT: log_left(f); break;
    case READY:
        for (int w = WAYS - 1; w >= 0; w--) {
            struct Wait *one = &f->wait[w];
            if (one->door) file_is_ready(one->door, f->fd, w == READ ? ERL_DRV_READ : ERL_DRV_WRITE);
            else if (one->env) enif_send(NULL, &one->to, one->env, one->message);
        }
    }
    give_back(f);
}

static void *watch_files(void *none)
{
    (void)none;
    enum { AT_ONCE = 64 };
    struct pollfd *all = NULL;
    struct Ready *found = NULL;
    size_t most = 0;
    for (;;) {
        size_t n = 1;
        pthread_mutex_lock(&files_lock);
        for (struct File *f = others; f; f = f->next) n++;
        if (n > most) {
            most = 2 * n;
            all = realloc(all, most * sizeof *all);
            found = realloc(found, (most + AT_ONCE) * sizeof *found);
            if (!all || !found) abort();
        }
        n = 1;
        for (struct File *f = others; f; f = f->next) {
            short events = 0;
            for (int w = 0; w < WAYS; w++) if ((f->wait[w].asked = f->wait[w].on)) events |= polls[w];
            if (!events) continue;
            f->polled = true, f->place = n;
            all[n++] = (struct pollfd){f->fd, events, 0};
        }
        pthread_mutex_unlock(&files_lock);
#ifdef __APPLE__
        struct kevent heard[AT_ONCE];
        int events;
        if (n == 1) events = kevent(kernel, NULL, 0, heard, AT_ONCE, NULL);
        else {
            /* What the kernel remembers is a file itself, which can be read if it has something to say. */
            all[0] = (struct pollfd){kernel, POLLIN, 0};
            wait_for(all, n);
            events = kevent(kernel, NULL, 0, heard, AT_ONCE, &(struct timespec){0});
        }
#else
        all[0] = (struct pollfd){alarm_pipe[0], POLLIN, 0};
        wait_for(all, n);
        if (all[0].revents & POLLIN) {
            char some[64];
            while (read(alarm_pipe[0], some, sizeof some) == sizeof some) { }
        }
#endif
        size_t many = 0;
        pthread_mutex_lock(&files_lock);
        for (struct File *f = others, *next; f; f = next) {
            next = f->next;
            short seen = f->polled ? all[f->place].revents : 0;
            f->polled = false;
            /* There were no more files than this when the thread began to wait. */
            if (many < most) many += take_other(f, seen, &found[many]);
        }
#ifdef __APPLE__
        for (int i = 0; i < events; i++) {
            struct File *f = heard[i].filter == EVFILT_USER ? NULL : file_at((int)heard[i].ident);
            if (!f || !f->known || (void *)f->serial != heard[i].udata) continue;
            int way = 1 << (heard[i].filter == EVFILT_READ ? READ : heard[i].filter == EVFILT_WRITE ? WRITE : ERROR);
            f->asked &= ~way;
            many += take_ready(f, way, &found[many]);
        }
#endif
        pthread_mutex_unlock(&files_lock);
        for (size_t i = 0; i < many; i++) say_ready(&found[i]);
    }
    return NULL;
}

/* ---- objects of libraries */

/* The message `{select, Object, Reference, Which}` in an environment of its own. */
static ERL_NIF_TERM ready_message(struct enif_environment_t *env, struct Resource *r, ERL_NIF_TERM reference, int way)
{
    static const char *const which[WAYS] = {"ready_input", "ready_output", "ready_error"};
    ERL_NIF_TERM all[4] = {enif_make_atom(env, "select"), enif_make_resource(env, r->bytes), enif_make_copy(env, reference), enif_make_atom(env, which[way])};
    return enif_make_tuple_from_array(env, all, 4);
}

EXPORT int enif_select_x(ErlNifEnv *env, ErlNifEvent fd, int flags, void *at, const ErlNifPid *pid, ERL_NIF_TERM message, ErlNifEnv *of)
{
    enum { IMPOSSIBLE = (int)0x80000000 };
    struct Resource *r = resource_of(at);
    static const int bits[WAYS] = {ERL_NIF_SELECT_READ, ERL_NIF_SELECT_WRITE, ERL_NIF_SELECT_ERROR};
    static const int cancelled[WAYS] = {ERL_NIF_SELECT_READ_CANCELLED, ERL_NIF_SELECT_WRITE_CANCELLED, ERL_NIF_SELECT_ERROR_CANCELLED};
    bool stop = flags & ERL_NIF_SELECT_STOP, on = !(flags & (ERL_NIF_SELECT_STOP | ERL_NIF_SELECT_CANCEL));
    if (fd < 0) return IMPOSSIBLE | ERL_NIF_SELECT_INVALID_EVENT;
    if (too_large(fd)) return log_too_large(object_selects(r, fd, flags, message), fd), IMPOSSIBLE | ERL_NIF_SELECT_INVALID_EVENT;
    if (!can_stop(r)) return IMPOSSIBLE | ERL_NIF_SELECT_FAILED;
    /* Made without the lock, because that may have to wait for the engine. */
    struct File new = {0};
    if (on) {
        ErlNifPid to;
        if (pid) to = *pid; else if (env && env->self) enif_self(env, &to); else return IMPOSSIBLE | ERL_NIF_SELECT_FAILED;
        for (int w = 0; w < WAYS; w++) {
            if (!(flags & bits[w])) continue;
            struct enif_environment_t *own = enif_alloc_env();
            new.wait[w] = (struct Wait){.wants = true, .on = true, .to = to, .env = own};
            new.wait[w].message = flags & ERL_NIF_SELECT_CUSTOM_MSG ? enif_make_copy(own, message) : ready_message(own, r, message, w);
        }
    }
    int answer = 0;
    pthread_mutex_lock(&files_lock);
    struct File *f = file_at(fd);
    if (!f && !on) {
        pthread_mutex_unlock(&files_lock);
        if (!stop) return 0;
        return stop_object(r, fd, true) ? ERL_NIF_SELECT_STOP_CALLED : IMPOSSIBLE | ERL_NIF_SELECT_FAILED;
    }
    if (!f) f = new_file(fd); else if (on) look_what_it_is(f);
    if (f->stopping) {
        /* Whoever wants it now has changed their mind, or it has been closed and this is another file with its number. */
        struct File was = {0};
        if (on || (stop && f->resource != r)) was = take(f, FOR_ANYTHING);
        pthread_mutex_unlock(&files_lock);
        log_before_stop(object_selects(r, fd, flags, message), &was);
        give_back(&was), give_back(&new);
        return ERL_NIF_SELECT_STOP_SCHEDULED;
    }
    struct File other = {0}, gone = {0};
    if (f->resource != r) other = take(f, FOR_ANYTHING);
    bool stolen = other.resource || wanted(&other);
    if (on) {
        if (!f->resource) f->resource = r, r->count++;
        for (int w = 0; w < WAYS; w++) if (new.wait[w].on) gone.wait[w] = f->wait[w], f->wait[w] = new.wait[w];
    } else {
        for (int w = 0; w < WAYS; w++) {
            if (!stop && !(flags & bits[w])) continue;
            if (f->wait[w].wants) answer |= cancelled[w];
            gone.wait[w] = f->wait[w], f->wait[w] = (struct Wait){0};
        }
        if (stop) {
            answer |= f->polled ? ERL_NIF_SELECT_STOP_SCHEDULED : ERL_NIF_SELECT_STOP_CALLED;
            if (!f->polled) gone.resource = f->resource, drop_file(f);
            else if (f->stopping = true, !f->resource) f->resource = r, r->count++;
        } else if (!f->resource) drop_file(f);
    }
    f = file_at(fd);
    bool known = f && f->known;
    if (known) tell_kernel(f, on ? FOR_ANYTHING : 0);
    pthread_mutex_unlock(&files_lock);
    if (stolen) log_taken(object_selects(r, fd, flags, message), &other);
    bool missed = (answer & ERL_NIF_SELECT_STOP_CALLED) && !stop_object(r, fd, true);
    give_back(&other), give_back(&gone);
    /* A message of its own environment is used up. */
    if (on && of && flags & ERL_NIF_SELECT_CUSTOM_MSG) enif_clear_env(of);
    if (!known && !(answer & ERL_NIF_SELECT_STOP_CALLED)) look_again();
    return missed ? IMPOSSIBLE | ERL_NIF_SELECT_FAILED : answer;
}
/* The reference should be one, or an atom, but OTP does not look. */
EXPORT int enif_select(ErlNifEnv *env, ErlNifEvent fd, int flags, void *at, const ErlNifPid *pid, ERL_NIF_TERM reference)
{
    return enif_select_x(env, fd, flags & ~ERL_NIF_SELECT_CUSTOM_MSG, at, pid, reference, NULL);
}

/* ---- ports of drivers */

int select_file(struct Door *d, int fd, int mode, int on)
{
    if (fd < 0) return -1;
    if (too_large(fd)) return log_too_large(port_selects(d, fd, mode, on), fd), -1;
    bool give_up = !on && (mode & ERL_DRV_USE_NO_CALLBACK) == ERL_DRV_USE;
    pthread_mutex_lock(&files_lock);
    struct File *f = file_at(fd);
    if (!f && !on) {
        pthread_mutex_unlock(&files_lock);
        if (give_up) stop_waiting(d->driver, fd);
        return 0;
    }
    if (give_up) mode |= ERL_DRV_READ | ERL_DRV_WRITE;
    int ways = (mode & ERL_DRV_READ ? FOR_INPUT : 0) | (mode & ERL_DRV_WRITE ? FOR_OUTPUT : 0);
    struct File before = {0}, other = {0}, gone = {0};
    bool stolen = false, stop = false, called_off = false;
    if (!f) f = new_file(fd); else if (on) look_what_it_is(f);
    if (f->stopping) {
        /* As in `enif_select_x`. */
        called_off = on || (give_up && f->driver != d->driver);
        if (!called_off) {
            pthread_mutex_unlock(&files_lock);
            log_before_stop(port_selects(d, fd, mode, on), &before);
            return 0;
        }
        before = take(f, FOR_ANYTHING);
    }
    if (f->resource) stolen = true, other = take(f, FOR_ANYTHING);
    for (int w = READ; w <= WRITE; w++) {
        if (ways >> w & 1 && f->wait[w].door && f->wait[w].door != d) stolen = true, other = take(f, ways);
    }
    bool changed = false;
    if (on) {
        for (int w = READ; w <= WRITE; w++) {
            if (!(ways >> w & 1) || f->wait[w].wants) continue;
            f->wait[w] = (struct Wait){.wants = true, .on = true, .door = d};
            d->count++;
            changed = true;
        }
        for (int w = READ; f->lost && w <= WRITE; w++) if (f->wait[w].wants) changed = f->wait[w].on = true;
        f->lost = false;
        if (changed && mode & ERL_DRV_USE) f->used = true;
        if (!wanted(f) && !f->used) drop_file(f);
    } else {
        for (int w = READ; w <= WRITE; w++) if (ways >> w & 1) gone.wait[w] = f->wait[w], f->wait[w] = (struct Wait){0};
        changed = f->polled;
        if (give_up && f->polled) {
            /* While the thread waits for it the file must not be closed. */
            f->stopping = true, f->used = false, f->driver = d->driver;
            d->driver->users++;
        } else if (!wanted(f) && (mode & ERL_DRV_USE || !f->used)) drop_file(f), stop = give_up;
    }
    f = file_at(fd);
    if (f && f->known) tell_kernel(f, on ? ways : 0), changed = false;
    pthread_mutex_unlock(&files_lock);
    if (called_off) log_before_stop(port_selects(d, fd, mode, on), &before);
    if (stolen) log_taken(port_selects(d, fd, mode, on), &other);
    give_back(&before), give_back(&other), give_back(&gone);
    if (changed) look_again();
    if (stop) stop_waiting(d->driver, fd);
    return 0;
}

/* What there is to know about them, in the order of the service `Gate`. */
void vm_nif_files(Word to[7])
{
    memset(to, 0, 7 * sizeof *to);
    pthread_mutex_lock(&files_lock);
    for (size_t i = 0; i < files_room; i++) {
        struct File *f = files[i];
        if (!f) continue;
        for (int w = 0; w < WAYS; w++) to[4] += f->wait[w].wants && !f->wait[w].on;
        /* It is kept for nobody. */
        if (!wanted(f) && !f->used && !f->resource && !f->stopping) to[0]++;
        to[1] += wanted(f);
        to[f->resource ? 3 : 2]++;
        to[5] += sizeof *f;
    }
    pthread_mutex_unlock(&files_lock);
    /* On macOS `getdtablesize` says 10,240 to everything above it. */
    to[6] = (Word)sysconf(_SC_OPEN_MAX);
}

bool still_selected(struct Door *d, int fd, int way)
{
    int w = way == ERL_DRV_READ ? READ : WRITE;
    pthread_mutex_lock(&files_lock);
    struct File *f = file_at(fd);
    bool still = f && f->wait[w].door == d;
    pthread_mutex_unlock(&files_lock);
    return still;
}

void select_again(struct Door *d, int fd, int way)
{
    int w = way == ERL_DRV_READ ? READ : WRITE;
    pthread_mutex_lock(&files_lock);
    struct File *f = file_at(fd);
    bool still = f && f->wait[w].door == d;
    if (still) f->wait[w].on = true;
    if (still && f->known) tell_kernel(f, 1 << w), still = false;
    pthread_mutex_unlock(&files_lock);
    if (still) look_again();
}

void forget_files(struct Door *d)
{
    bool some = false;
    pthread_mutex_lock(&files_lock);
    for (size_t i = 0; i < files_room; i++) {
        struct File *f = files[i];
        int ways = 0;
        for (int w = READ; f && w <= WRITE; w++) if (f->wait[w].door == d) f->wait[w].on = true, ways |= 1 << w;
        if (ways && f->known) tell_kernel(f, ways); else if (ways) some = true;
    }
    pthread_mutex_unlock(&files_lock);
    if (some) look_again();
}
#else
/* Waiting for files, for the objects of libraries and for the ports of drivers. A thread of its own waits. It sends the messages, or tells
 * the port.
 *
 * On Linux sockets have another thread, with `epoll`: there may be many of them, and `poll` looks at all each time. Whoever changes what is wanted of a
 * socket tells the system so itself, once for each time that something is to be heard of it. */
#ifdef __APPLE__
#define _DARWIN_UNLIMITED_SELECT
#endif
#include "driver.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/stat.h>
#ifdef __linux__
#include <sys/epoll.h>
#endif
#include <unistd.h>

enum { READ, WRITE, ERROR, WAYS };
enum { FOR_INPUT = 1 << READ, FOR_OUTPUT = 1 << WRITE, FOR_ANYTHING = (1 << WAYS) - 1 };
/* Somebody waits for a file: a process once, or a port as long as it wants. */
struct Wait {
    /* `on` is false while a port that wants it is being told. The thread `asked` the operating system for it. */
    bool wants, on, asked;
    struct Door *door;
    ErlNifPid to;
    struct enif_environment_t *env;
    ERL_NIF_TERM message;
};
struct File {
    struct File *next;
    int fd;
    struct Wait wait[WAYS];
    /* The object of a library that it belongs to. NULL if ports wait for it. */
    struct Resource *resource;
    /* Its port wants to keep it, also when it does not wait for anything. */
    bool used;
    /* The thread waits for it at this moment, in this place. If it is given up meanwhile, the one that has to hear of that, the object
     * or this driver, hears of it when the thread is back. */
    bool polled, stopping;
    size_t place;
    /* It was closed already when somebody asked for it, and that is reported. If it is closed later nothing is heard of it, until somebody
     * asks for its number again. */
    bool closed, lost;
    struct Driver *driver;
    /* With `epoll`. What the system was asked for and has not said yet, whether it knows of this file, and which one of all that had its number it is. */
    bool is_socket, known;
    /* Marks the sole worker waiting directly for this read. */
    const void *reader;
    uint32_t armed, version;
};
/* By the last bits of their numbers, each with a lock of its own. */
#define FILES 64
static struct Files { pthread_mutex_t lock; struct File *first; char apart[128 - sizeof(pthread_mutex_t) - sizeof(void *)]; } files[FILES] = {[0 ... FILES - 1] = {.lock = PTHREAD_MUTEX_INITIALIZER}};
static pthread_mutex_t alarm_lock = PTHREAD_MUTEX_INITIALIZER;
static void lock_files(int fd) { pthread_mutex_lock(&files[(unsigned)fd % FILES].lock); }
static void unlock_files(int fd) { pthread_mutex_unlock(&files[(unsigned)fd % FILES].lock); }
static int alarm_pipe[2] = {-1, -1};
static const short polls[WAYS] = {POLLIN, POLLOUT, POLLPRI};

static struct File **file_at(int fd)
{
    struct File **at = &files[(unsigned)fd % FILES].first;
    while (*at && (*at)->fd != fd) at = &(*at)->next;
    return at;
}
#ifdef __linux__
static _Atomic uint32_t next_version;
#endif
static struct File *new_file(int fd)
{
    struct File *f = calloc(1, sizeof *f), **first = &files[(unsigned)fd % FILES].first;
    if (!f) abort();
    f->fd = fd, f->next = *first, f->closed = fcntl(fd, F_GETFD) < 0;
#ifdef __linux__
    struct stat about;
    f->is_socket = fstat(fd, &about) == 0 && S_ISSOCK(about.st_mode);
    f->version = ++next_version;
#endif
    return *first = f;
}
/* ---- sockets */

#ifdef __linux__
static _Thread_local struct { int fd; uint32_t version; } pending = {-1, 0};
static int sockets = -1;
static pthread_once_t sockets_begin = PTHREAD_ONCE_INIT;
static void *watch_sockets(void *none);
static void begin_sockets(void)
{
    pthread_t thread;
    sockets = epoll_create1(EPOLL_CLOEXEC);
    if (sockets < 0 || pthread_create(&thread, NULL, watch_sockets, NULL)) abort();
    pthread_detach(thread);
}
/* Asks the system for what is wanted now. The files are locked. */
static void arm(struct File *f)
{
    f->reader = NULL;
    static const uint32_t bits[WAYS] = {EPOLLIN, EPOLLOUT, EPOLLPRI};
    uint32_t events = 0;
    for (int w = 0; w < WAYS; w++) if ((f->wait[w].asked = f->wait[w].on)) events |= bits[w];
    if (events == f->armed || (!events && !f->known)) return;
    pthread_once(&sockets_begin, begin_sockets);
    struct epoll_event e = {.events = events | EPOLLONESHOT, .data.u64 = (uint64_t)f->version << 32 | (uint32_t)f->fd};
    int code = epoll_ctl(sockets, f->known ? EPOLL_CTL_MOD : EPOLL_CTL_ADD, f->fd, &e);
    /* It was closed and opened again, and nobody has said so. */
    if (code && errno == ENOENT) code = epoll_ctl(sockets, EPOLL_CTL_ADD, f->fd, &e);
    if (code && errno == EEXIST) code = epoll_ctl(sockets, EPOLL_CTL_MOD, f->fd, &e);
    f->known = !code, f->armed = code ? 0 : events;
}
static void disarm(struct File *f) { if (f->known) epoll_ctl(sockets, EPOLL_CTL_DEL, f->fd, &(struct epoll_event){0}); }
#else
static void arm(struct File *f) { (void)f; }
static void disarm(struct File *f) { (void)f; }
#endif
static void drop_file(struct File *f)
{
    struct File **at = file_at(f->fd);
    *at = f->next;
    if (f->is_socket) disarm(f);
    free(f);
}
static bool wanted(const struct File *f) { return f->wait[READ].wants || f->wait[WRITE].wants || f->wait[ERROR].wants; }

/* Takes these ways to wait away from those who have them, and with the last one everything else. What comes back has to be given back
 * without the lock, because that may have to wait for the engine. */
static struct File take(struct File *f, int ways)
{
    struct File was = {.fd = f->fd};
    for (int w = 0; w < WAYS; w++) if (ways >> w & 1) was.wait[w] = f->wait[w], f->wait[w] = (struct Wait){0};
    if (wanted(f)) return was;
    was.resource = f->resource, was.stopping = f->stopping, was.driver = f->driver;
    f->resource = NULL, f->driver = NULL, f->stopping = f->used = false;
    return was;
}
static void give_back(struct File *was)
{
    for (int w = 0; w < WAYS; w++) {
        if (was->wait[w].door) door_done(was->wait[w].door);
        if (was->wait[w].env) enif_free_env(was->wait[w].env);
    }
    if (was->driver) driver_done(was->driver);
    if (was->resource) release(was->resource);
}

/* ---- what the log says about files, in the words of OTP */

static ERL_NIF_TERM module_of(struct Resource *r) { return atom(r->type->module); }
static ERL_NIF_TERM type_of(struct Resource *r) { return enif_make_atom(NULL, r->type->name); }

struct Text { char *at; size_t used, room; };
static void add(struct Text *t, const char *format, ...)
{
    for (;;) {
        va_list args;
        va_start(args, format);
        size_t n = (size_t)enif_vsnprintf(t->at + t->used, t->room - t->used, format, args);
        va_end(args);
        if (t->used + n < t->room) { t->used += n; return; }
        t->at = realloc(t->at, t->room = t->used + n + 200);
        if (!t->at) abort();
    }
}
static void log_and_free(struct Text *t)
{
    log_text(t->at);
    free(t->at);
}
static const char *driver_name(struct Door *d) { return d && !d->ended ? d->driver_name : "<unknown>"; }
static const char *port_name(struct Door *d) { return d && !d->ended ? d->name : "<unknown>"; }
static void add_port(struct Text *t, struct Door *d, const char *kind)
{
    char port[40];
    write_port(port, d->address);
    if (strcmp(d->driver_name, d->name)) add(t, "%s (%s) %s%s ", d->driver_name, d->name, kind, port);
    else add(t, "%s %s%s ", d->name, kind, port);
}
static struct Text port_selects(struct Door *d, int fd, int mode, int on)
{
    struct Text t = {0};
    add(&t, "driver_select(%p, %d,%s%s%s%s, %d) by ", (void *)d->address, fd, mode & ERL_DRV_READ ? " ERL_DRV_READ" : "", mode & ERL_DRV_WRITE ? " ERL_DRV_WRITE" : "",
        mode & ERL_DRV_USE ? " ERL_DRV_USE" : "", mode & (ERL_DRV_USE_NO_CALLBACK & ~ERL_DRV_USE) ? "_NO_CALLBACK" : "", on);
    add_port(&t, d, "driver ");
    return t;
}
static struct Text object_selects(struct Resource *r, int fd, int flags, ERL_NIF_TERM message)
{
    struct Text t = {0};
    add(&t, "enif_select(_, %d,%s%s%s, %T:%T, %T) ", fd, flags & ERL_NIF_SELECT_READ ? " READ" : "", flags & ERL_NIF_SELECT_WRITE ? " WRITE" : "",
        flags & ERL_NIF_SELECT_STOP ? " STOP" : flags & ERL_NIF_SELECT_CANCEL ? " CANCEL" : "", module_of(r), type_of(r), message);
    return t;
}
/* These ports have ended and have left the file behind. Whether nobody else had it. */
static bool log_left(struct File *was)
{
    static const char *const kinds[2] = {"Input", "Output"};
    bool all = !was->resource;
    for (int w = READ; w <= WRITE; w++) {
        struct Door *d = was->wait[w].door;
        if (!d) continue;
        if (!d->ended) { all = false; continue; }
        struct Text t = {0};
        char port[40];
        write_port(port, d->address);
        add(&t, "%s: %s: %s driver gone away without deselecting!\n", port, port_name(d), kinds[w]);
        log_and_free(&t);
    }
    return all;
}
/* Somebody else has taken this file over. */
static void log_taken(struct Text t, struct File *was)
{
    if (log_left(was)) return free(t.at);
    add(&t, "stealing control of fd=%d from ", was->fd);
    if (was->resource) {
        static const char *const kinds[WAYS] = {"in", "out", "err"};
        const char *with = "with";
        add(&t, "resource %T:%T", module_of(was->resource), type_of(was->resource));
        for (int w = 0; w < WAYS; w++) if (was->wait[w].wants) add(&t, " %s %s-pid %T", with, kinds[w], was->wait[w].to.pid), with = "and";
    } else {
        struct Door *in = was->wait[READ].door, *out = was->wait[WRITE].door;
        if (in && !in->ended) add(&t, "input driver "), add_port(&t, in, ""); else in = NULL;
        if (out && !out->ended) add(&t, in ? "and output driver " : "output driver "), add_port(&t, out, "");
    }
    add(&t, "\n");
    log_and_free(&t);
}
/* It should have been stopped, and that is called off, or repeated. */
static void log_before_stop(struct Text t, struct File *was)
{
    if (was->driver) add(&t, "called before stop_select was called for driver '%s'\n", was->driver->does.driver_name);
    else if (was->resource) add(&t, "called before stop was called for NIF resource %T:%T\n", module_of(was->resource), type_of(was->resource));
    else add(&t, "ignored repeated call\n");
    log_and_free(&t);
}
/* It has been closed while somebody waited for it. */
static void log_closed(struct File *was)
{
    struct Text t = {0};
    struct Door *in = was->wait[READ].door, *out = was->wait[WRITE].door;
    bool reads = was->wait[READ].wants, writes = was->wait[WRITE].wants;
    if (!reads && !writes) add(&t, "Bad fd in erts_poll()! fd=%d\n", was->fd);
    else {
        add(&t, "Bad %s fd in erts_poll()! fd=%d, ", reads && writes ? "input/output" : reads ? "input" : "output", was->fd);
        char a[40], b[40];
        if (in) write_port(a, in->address);
        if (out) write_port(b, out->address);
        if (was->resource) add(&t, "resource={%T,%T}\n", module_of(was->resource), type_of(was->resource));
        else if (reads && writes && in != out) add(&t, "ports=%s/%s, drivers=%s/%s, names=%s/%s\n", a, b, driver_name(in), driver_name(out), port_name(in), port_name(out));
        else add(&t, "port=%s, driver=%s, name=%s\n", reads ? a : b, driver_name(reads ? in : out), port_name(reads ? in : out));
    }
    log_and_free(&t);
}
/* Files with such numbers cannot exist. */
static bool too_large(int fd) { return fd >= getdtablesize(); }
static void log_too_large(struct Text t, int fd)
{
    add(&t, "failed: fd=%d is larger than the largest allowed fd=%d\n", fd, getdtablesize() - 1);
    log_and_free(&t);
}

/* ---- the thread */

/* `poll`, which on macOS does not know devices such as /dev/tty. There it is made of `select`. */
static void wait_for(struct pollfd *all, size_t n)
{
#ifdef __APPLE__
    static fd_mask *sets[3];
    static size_t room;
    static const short kinds[3] = {POLLIN, POLLOUT, POLLPRI};
    int most = 0;
    for (size_t i = 0; i < n; i++) if (all[i].fd > most) most = all[i].fd;
    size_t words = (size_t)most / NFDBITS + 1;
    if (words > room) {
        room = 2 * words;
        for (int k = 0; k < 3; k++) if (!(sets[k] = realloc(sets[k], room * sizeof(fd_mask)))) abort();
    }
    for (int k = 0; k < 3; k++) memset(sets[k], 0, words * sizeof(fd_mask));
    for (size_t i = 0; i < n; i++) {
        for (int k = 0; k < 3; k++) if (all[i].events & kinds[k]) sets[k][all[i].fd / NFDBITS] |= (fd_mask)1 << all[i].fd % NFDBITS;
    }
    int found = select(most + 1, (fd_set *)sets[0], (fd_set *)sets[1], (fd_set *)sets[2], NULL);
    bool closed = found < 0 && errno == EBADF;
    for (size_t i = 0; i < n; i++) {
        if (closed && fcntl(all[i].fd, F_GETFD) < 0) all[i].revents = POLLNVAL;
        for (int k = 0; k < 3 && found > 0; k++) if (sets[k][all[i].fd / NFDBITS] >> all[i].fd % NFDBITS & 1) all[i].revents |= kinds[k];
    }
#else
    poll(all, (nfds_t)n, -1);
#endif
}

static void stop_waiting(struct Driver *driver, int fd)
{
    if (driver->does.stop_select) return driver->does.stop_select((ErlDrvEvent)(intptr_t)fd, NULL);
    struct Text t = {0};
    add(&t, "Driver does not implement stop_select callback (event=%d, private=%p)!\n", fd, NULL);
    log_and_free(&t);
}

struct Ready { struct File file; enum { STOPPED, CLOSED, LEFT, READY } what; };
/* What `seen` means for those who wait for this file, which is locked. False if nothing. The file may be gone afterwards. */
static bool sort_out(struct File *f, short seen, struct Ready *r)
{
    int ready = 0, left = 0;
    for (int w = 0; w < WAYS; w++) {
        struct Wait *one = &f->wait[w];
        if (!one->on || !one->asked || !(seen & (polls[w] | POLLERR | POLLHUP))) continue;
        if (one->door && one->door->ended) left |= 1 << w; else ready |= 1 << w;
    }
    if (left) {
        r->what = LEFT;
        r->file = take(f, left);
        if (!wanted(f)) drop_file(f); else if (f->is_socket) arm(f);
        return true;
    }
    if (!ready) return false;
    *r = (struct Ready){.what = READY, .file = {.fd = f->fd}};
    for (int w = 0; w < WAYS; w++) {
        if (!(ready >> w & 1)) continue;
        r->file.wait[w] = f->wait[w];
        /* A port is told until it no longer wants to be. A process is told once. */
        if (f->wait[w].door) f->wait[w].on = false, f->wait[w].door->count++; else f->wait[w] = (struct Wait){0};
    }
    return true;
}
/* Nothing is locked. */
static void tell(struct Ready *r)
{
    struct File *f = &r->file;
    switch (r->what) {
    case STOPPED: if (f->driver) stop_waiting(f->driver, f->fd); else stop_object(f->resource, f->fd, false); break;
    case CLOSED: log_closed(f); break;
    case LEFT: log_left(f); break;
    case READY:
        for (int w = WAYS - 1; w >= 0; w--) {
            struct Wait *one = &f->wait[w];
            if (one->door) file_is_ready(one->door, f->fd, w == READ ? ERL_DRV_READ : ERL_DRV_WRITE);
            else if (one->env) enif_send(NULL, &one->to, one->env, one->message);
        }
    }
    give_back(f);
}

#ifdef __linux__
static void *watch_sockets(void *none)
{
    (void)none;
    struct epoll_event all[128];
    for (;;) {
        int n = epoll_wait(sockets, all, sizeof all / sizeof *all, -1);
        for (int i = 0; i < n; i++) {
            int fd = (int)(uint32_t)all[i].data.u64;
            struct Ready r;
            lock_files(fd);
            struct File *f = *file_at(fd);
            bool some = false;
            /* It may be another one by now. */
            if (f && !f->reader && f->version == all[i].data.u64 >> 32) {
                uint32_t e = all[i].events;
                f->armed = 0;
                some = sort_out(f, (short)((e & EPOLLIN ? POLLIN : 0) | (e & EPOLLOUT ? POLLOUT : 0) | (e & EPOLLPRI ? POLLPRI : 0) | (e & EPOLLERR ? POLLERR : 0) | (e & EPOLLHUP ? POLLHUP : 0)), &r);
                if (some && r.what == READY) arm(f);
            }
            unlock_files(fd);
            if (some) tell(&r);
        }
    }
    return NULL;
}
#endif

static void *watch_files(void *none)
{
    (void)none;
    struct pollfd *all = NULL;
    struct Ready *found = NULL;
    size_t most = 0;
    for (;;) {
        size_t n = 1;
        for (int i = 0; i < FILES; i++) {
            pthread_mutex_lock(&files[i].lock);
            for (struct File *f = files[i].first; f; f = f->next) {
                if (f->is_socket) continue;
                if (n + 1 > most) {
                    most = 2 * n + 16;
                    all = realloc(all, most * sizeof *all);
                    found = realloc(found, most * sizeof *found);
                    if (!all || !found) abort();
                }
                short events = 0;
                for (int w = 0; w < WAYS; w++) if ((f->wait[w].asked = f->wait[w].on)) events |= polls[w];
                if (!events) continue;
                f->polled = true, f->place = n;
                all[n++] = (struct pollfd){f->fd, events, 0};
            }
            pthread_mutex_unlock(&files[i].lock);
        }
        if (!most) all = malloc((most = 16) * sizeof *all), found = malloc(most * sizeof *found);
        if (!all || !found) abort();
        all[0] = (struct pollfd){alarm_pipe[0], POLLIN, 0};
        wait_for(all, n);
        char some[64];
        while (read(alarm_pipe[0], some, sizeof some) > 0) { }
        for (int i = 0; i < FILES; i++) {
            size_t many = 0;
            pthread_mutex_lock(&files[i].lock);
            for (struct File *f = files[i].first, *next; f; f = next) {
                next = f->next;
                if (f->is_socket) continue;
                short seen = f->polled ? all[f->place].revents : 0;
                f->polled = false;
                /* There were no more files than this when the thread began to wait. */
                if (many == most) continue;
                if (seen & POLLNVAL && !f->stopping && !f->closed) {
                    f->lost = true;
                    for (int w = 0; w < WAYS; w++) f->wait[w].on = false;
                    continue;
                }
                if (f->stopping || seen & POLLNVAL) {
                    found[many].what = f->stopping ? STOPPED : CLOSED;
                    found[many++].file = take(f, FOR_ANYTHING);
                    drop_file(f);
                    continue;
                }
                if (sort_out(f, seen, &found[many])) many++;
            }
            pthread_mutex_unlock(&files[i].lock);
            for (size_t k = 0; k < many; k++) tell(&found[k]);
        }
    }
    return NULL;
}

/* Something has changed for the thread that waits. The first time there is none yet. */
static void look_again(void)
{
    pthread_mutex_lock(&alarm_lock);
    bool first = alarm_pipe[0] < 0;
    if (first && pipe(alarm_pipe) == 0) {
        for (int i = 0; i < 2; i++) fcntl(alarm_pipe[i], F_SETFL, O_NONBLOCK), fcntl(alarm_pipe[i], F_SETFD, FD_CLOEXEC);
        pthread_t thread;
        if (pthread_create(&thread, NULL, watch_files, NULL)) abort();
        pthread_detach(thread);
    }
    pthread_mutex_unlock(&alarm_lock);
    if (!first) (void)!write(alarm_pipe[1], "", 1);
}

/* ---- objects of libraries */

/* The message `{select, Object, Reference, Which}` in an environment of its own. */
static ERL_NIF_TERM ready_message(struct enif_environment_t *env, struct Resource *r, ERL_NIF_TERM reference, int way)
{
    static const char *const which[WAYS] = {"ready_input", "ready_output", "ready_error"};
    ERL_NIF_TERM all[4] = {enif_make_atom(env, "select"), enif_make_resource(env, r->bytes), enif_make_copy(env, reference), enif_make_atom(env, which[way])};
    return enif_make_tuple_from_array(env, all, 4);
}

EXPORT int enif_select_x(ErlNifEnv *env, ErlNifEvent fd, int flags, void *at, const ErlNifPid *pid, ERL_NIF_TERM message, ErlNifEnv *of)
{
    enum { IMPOSSIBLE = (int)0x80000000 };
    struct Resource *r = resource_of(at);
    static const int bits[WAYS] = {ERL_NIF_SELECT_READ, ERL_NIF_SELECT_WRITE, ERL_NIF_SELECT_ERROR};
    static const int cancelled[WAYS] = {ERL_NIF_SELECT_READ_CANCELLED, ERL_NIF_SELECT_WRITE_CANCELLED, ERL_NIF_SELECT_ERROR_CANCELLED};
    bool stop = flags & ERL_NIF_SELECT_STOP, on = !(flags & (ERL_NIF_SELECT_STOP | ERL_NIF_SELECT_CANCEL));
    if (fd < 0) return IMPOSSIBLE | ERL_NIF_SELECT_INVALID_EVENT;
    if (too_large(fd)) return log_too_large(object_selects(r, fd, flags, message), fd), IMPOSSIBLE | ERL_NIF_SELECT_INVALID_EVENT;
    if (!can_stop(r)) return IMPOSSIBLE | ERL_NIF_SELECT_FAILED;
    /* Made without the lock, because that may have to wait for the engine. */
    struct File new = {0};
    if (on) {
        ErlNifPid to;
        if (pid) to = *pid; else if (env && env->self) enif_self(env, &to); else return IMPOSSIBLE | ERL_NIF_SELECT_FAILED;
        for (int w = 0; w < WAYS; w++) {
            if (!(flags & bits[w])) continue;
            struct enif_environment_t *own = enif_alloc_env();
            new.wait[w] = (struct Wait){.wants = true, .on = true, .to = to, .env = own};
            new.wait[w].message = flags & ERL_NIF_SELECT_CUSTOM_MSG ? enif_make_copy(own, message) : ready_message(own, r, message, w);
        }
    }
    int answer = 0;
    lock_files(fd);
    struct File *f = *file_at(fd);
    if (!f && !on) {
        unlock_files(fd);
        if (!stop) return 0;
        return stop_object(r, fd, true) ? ERL_NIF_SELECT_STOP_CALLED : IMPOSSIBLE | ERL_NIF_SELECT_FAILED;
    }
    if (!f) f = new_file(fd);
    if (f->stopping) {
        /* Whoever wants it now has changed their mind, or it has been closed and this is another file with its number. */
        struct File was = {0};
        if (on || (stop && f->resource != r)) was = take(f, FOR_ANYTHING);
        unlock_files(fd);
        log_before_stop(object_selects(r, fd, flags, message), &was);
        give_back(&was), give_back(&new);
        return ERL_NIF_SELECT_STOP_SCHEDULED;
    }
    struct File other = {0}, gone = {0};
    if (f->resource != r) other = take(f, FOR_ANYTHING);
    bool stolen = other.resource || wanted(&other);
    if (on) {
        if (!f->resource) f->resource = r, r->count++;
        for (int w = 0; w < WAYS; w++) if (new.wait[w].on) gone.wait[w] = f->wait[w], f->wait[w] = new.wait[w];
    } else {
        for (int w = 0; w < WAYS; w++) {
            if (!stop && !(flags & bits[w])) continue;
            if (f->wait[w].wants) answer |= cancelled[w];
            gone.wait[w] = f->wait[w], f->wait[w] = (struct Wait){0};
        }
        if (stop) {
            answer |= f->polled ? ERL_NIF_SELECT_STOP_SCHEDULED : ERL_NIF_SELECT_STOP_CALLED;
            if (!f->polled) gone.resource = f->resource, drop_file(f), f = NULL;
            else if (f->stopping = true, !f->resource) f->resource = r, r->count++;
        } else if (!f->resource) drop_file(f), f = NULL;
    }
    bool here = f && f->is_socket;
    if (here) arm(f);
    unlock_files(fd);
    if (stolen) log_taken(object_selects(r, fd, flags, message), &other);
    bool missed = (answer & ERL_NIF_SELECT_STOP_CALLED) && !stop_object(r, fd, true);
    give_back(&other), give_back(&gone);
    /* A message of its own environment is used up. */
    if (on && of && flags & ERL_NIF_SELECT_CUSTOM_MSG) enif_clear_env(of);
    if (!here && !(answer & ERL_NIF_SELECT_STOP_CALLED)) look_again();
    return missed ? IMPOSSIBLE | ERL_NIF_SELECT_FAILED : answer;
}
/* The reference should be one, or an atom, but OTP does not look. */
EXPORT int enif_select(ErlNifEnv *env, ErlNifEvent fd, int flags, void *at, const ErlNifPid *pid, ERL_NIF_TERM reference)
{
    return enif_select_x(env, fd, flags & ~ERL_NIF_SELECT_CUSTOM_MSG, at, pid, reference, NULL);
}

/* ---- ports of drivers */

int select_file(struct Door *d, int fd, int mode, int on)
{
    if (fd < 0) return -1;
    if (too_large(fd)) return log_too_large(port_selects(d, fd, mode, on), fd), -1;
    bool give_up = !on && (mode & ERL_DRV_USE_NO_CALLBACK) == ERL_DRV_USE;
    lock_files(fd);
    struct File *f = *file_at(fd);
    if (!f && !on) {
        unlock_files(fd);
        if (give_up) stop_waiting(d->driver, fd);
        return 0;
    }
    if (give_up) mode |= ERL_DRV_READ | ERL_DRV_WRITE;
    int ways = (mode & ERL_DRV_READ ? FOR_INPUT : 0) | (mode & ERL_DRV_WRITE ? FOR_OUTPUT : 0);
    struct File before = {0}, other = {0}, gone = {0};
    bool stolen = false, stop = false, called_off = false;
    if (!f) f = new_file(fd);
    if (f->stopping) {
        /* As in `enif_select_x`. */
        called_off = on || (give_up && f->driver != d->driver);
        if (!called_off) {
            unlock_files(fd);
            log_before_stop(port_selects(d, fd, mode, on), &before);
            return 0;
        }
        before = take(f, FOR_ANYTHING);
    }
    if (f->resource) stolen = true, other = take(f, FOR_ANYTHING);
    for (int w = READ; w <= WRITE; w++) {
        if (ways >> w & 1 && f->wait[w].door && f->wait[w].door != d) stolen = true, other = take(f, ways);
    }
    bool changed = false;
    if (on) {
        for (int w = READ; w <= WRITE; w++) {
            if (!(ways >> w & 1) || f->wait[w].wants) continue;
            f->wait[w] = (struct Wait){.wants = true, .on = true, .door = d};
            d->count++;
            changed = true;
        }
        for (int w = READ; f->lost && w <= WRITE; w++) if (f->wait[w].wants) changed = f->wait[w].on = true;
        f->lost = false;
        if (changed && mode & ERL_DRV_USE) f->used = true;
        if (!wanted(f) && !f->used) drop_file(f), f = NULL;
    } else {
        for (int w = READ; w <= WRITE; w++) if (ways >> w & 1) gone.wait[w] = f->wait[w], f->wait[w] = (struct Wait){0};
        changed = f->polled;
        if (give_up && f->polled) {
            /* While the thread waits for it the file must not be closed. */
            f->stopping = true, f->used = false, f->driver = d->driver;
            d->driver->users++;
        } else if (!wanted(f) && (mode & ERL_DRV_USE || !f->used)) drop_file(f), f = NULL, stop = give_up;
    }
    if (f && f->is_socket) {
        arm(f);
        changed = false;
#ifdef __linux__
        /* The caller still needs its acknowledgement. Keep watching
         * until this worker actually runs out of runnable processes. */
        if (on && f->armed == EPOLLIN && f->wait[READ].door == d) {
            pending.fd = fd;
            pending.version = f->version;
        }
#endif
    }
    unlock_files(fd);
    if (called_off) log_before_stop(port_selects(d, fd, mode, on), &before);
    if (stolen) log_taken(port_selects(d, fd, mode, on), &other);
    give_back(&before), give_back(&other), give_back(&gone);
    if (changed) look_again();
    if (stop) stop_waiting(d->driver, fd);
    return 0;
}

/* What there is to know about them, in the order of the service `Gate`. */
void vm_nif_files(Word to[7])
{
    memset(to, 0, 7 * sizeof *to);
    for (int i = 0; i < FILES; i++) {
    pthread_mutex_lock(&files[i].lock);
    for (struct File *f = files[i].first; f; f = f->next) {
        for (int w = 0; w < WAYS; w++) to[4] += f->wait[w].wants && !f->wait[w].on;
        /* It is kept for nobody. */
        if (!wanted(f) && !f->used && !f->resource && !f->stopping) to[0]++;
        to[1] += wanted(f);
        to[f->resource ? 3 : 2]++;
        to[5] += sizeof *f;
    }
    pthread_mutex_unlock(&files[i].lock);
    }
    to[6] = (Word)sysconf(_SC_OPEN_MAX);
}

bool still_selected(struct Door *d, int fd, int way)
{
    int w = way == ERL_DRV_READ ? READ : WRITE;
    lock_files(fd);
    struct File *f = *file_at(fd);
    bool still = f && f->wait[w].door == d;
    unlock_files(fd);
    return still;
}

void select_again(struct Door *d, int fd, int way)
{
    int w = way == ERL_DRV_READ ? READ : WRITE;
    lock_files(fd);
    struct File *f = *file_at(fd);
    bool still = f && f->wait[w].door == d;
    if (still) f->wait[w].on = true;
    if (still && f->is_socket) arm(f), still = false;
    unlock_files(fd);
    if (still) look_again();
}

void forget_files(struct Door *d)
{
    bool some = false;
    for (int i = 0; i < FILES; i++) {
        pthread_mutex_lock(&files[i].lock);
        for (struct File *f = files[i].first; f; f = f->next) {
            bool mine = false;
            for (int w = READ; w <= WRITE; w++) if (f->wait[w].door == d) mine = f->wait[w].on = true;
            if (mine && f->is_socket) arm(f); else some |= mine;
        }
        pthread_mutex_unlock(&files[i].lock);
    }
    if (some) look_again();
}
#endif

#ifdef __linux__
/* A hint holds no references. Only the worker that successfully takes
 * an armed single read under its file lock can wait for it. Invalidate
 * events already returned to the watcher before releasing the lock. */
static bool take_read(void)
{
    int fd = pending.fd;
    lock_files(fd);
    struct File *f = *file_at(fd);
    bool mine = f && f->version == pending.version && f->armed == EPOLLIN &&
                f->wait[READ].door && !f->resource;
    if (mine) {
        disarm(f);
        f->known = false;
        f->armed = 0;
        pending.version = f->version = ++next_version;
        f->reader = &pending;
    }
    unlock_files(fd);
    return mine;
}

/* Closing, reusing or reselecting the descriptor invalidates our ticket.
 * Never keep a file or door pointer across the system call. */
static void finish_read(bool ready)
{
    int fd = pending.fd;
    pending.fd = -1;
    struct Door *d = NULL;
    lock_files(fd);
    struct File *f = *file_at(fd);
    if (f && f->version == pending.version && f->reader == &pending) {
        f->reader = NULL;
        struct Wait *w = &f->wait[READ];
        if (ready && w->on && w->door && !w->door->ended) {
            w->on = false;
            d = w->door;
            d->count++;
        } else arm(f);
    }
    unlock_files(fd);
    if (d) {
        taking_read = true;
        file_is_ready(d, fd, ERL_DRV_READ);
        taking_read = false;
        door_done(d);
    }
}
#endif

/* Only a recent worker can own the short search. It has not published
 * a bed yet. No thread can owe it a wake credit while it searches. */
#include <stdatomic.h>
#include <time.h>
static atomic_flag searching = ATOMIC_FLAG_INIT;
static uint32_t budgets[3] = {150, 50, 50};
static _Thread_local uint64_t until;
#ifdef __linux__
static _Thread_local bool reading_now;
#endif

/* Set before starting any workers. Units are microseconds. */
void vm_nif_wait_policy(uint32_t normal, uint32_t busy, uint32_t slow)
{
    budgets[0] = normal;
    budgets[1] = busy;
    budgets[2] = slow;
}

static uint64_t wait_clock(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

uint32_t vm_nif_start_wait(uint32_t kind, uint64_t ns)
{
    if (kind >= 3 || !budgets[kind] || !ns || atomic_flag_test_and_set(&searching)) return 0;
    uint64_t limit = 1000ULL * budgets[kind];
    if (ns < limit) limit = ns;
    until = wait_clock() + limit;
#ifdef __linux__
    reading_now = kind == 0 && pending.fd >= 0 && take_read();
    if (!reading_now)
#endif
    {
        /* With no outstanding read, check only for an immediate handoff. */
        uint64_t handoff = 1000 + 10 * budgets[kind];
        if (limit > handoff) until -= limit - handoff;
    }
    return 1;
}

uint32_t vm_nif_keep_waiting(void)
{
    if (vm_nif_incoming() || wait_clock() >= until) return 0;
#ifdef __linux__
    if (reading_now) {
        struct pollfd p = {.fd = pending.fd, .events = POLLIN};
        if (poll(&p, 1, 0) > 0) {
            reading_now = false;
            finish_read((p.revents & (POLLIN | POLLHUP | POLLERR)) != 0);
            return 0;
        }
    }
#endif
#if defined(__x86_64__)
    for (int i = 0; i < 12; i++) __builtin_ia32_pause();
#elif defined(__aarch64__)
    __asm__ volatile("yield");
#endif
    return 1;
}

void vm_nif_end_wait(void)
{
#ifdef __linux__
    /* Release the descriptor ticket even on timeout, offline or stop. */
    if (reading_now) finish_read(false);
    reading_now = false;
#endif
    atomic_flag_clear(&searching);
}

uint32_t vm_nif_idle_sleep(uint32_t bed, uint64_t ns, uint32_t eligible)
{
#ifdef __linux__
    if (pending.fd >= 0) {
        if (eligible && take_read()) {
            int result = wait_read(bed, ns, pending.fd);
            finish_read(result < 0);
            return result > 0;
        }
        pending.fd = -1;
    }
#endif
    return eligible ? vm_nif_poll_sleep(bed, ns) : vm_nif_sleep(bed, ns);
}
