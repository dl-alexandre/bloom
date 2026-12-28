/* Ports for programs of the operating system, and for files that are open already. Both are drivers like any other, except that a port
 * is told more at its start than a name, and that `open_port/2` finds them by the form of its first argument.
 *
 * Starting a program takes about a millisecond, and only its parent hears of its end. So each has a thread of its own that does no more
 * than both: the engine never waits for a program, and no other child of this process is taken from whoever has started it. */
#define _GNU_SOURCE
#include "driver.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

/* How the port was opened. The same numbers are in vm/ports.blood. */
enum { READS = 1, WRITES = 2, ERRORS_TOO = 4, OTHER_FILES = 8, ASKS_STATUS = 16, BY_SHELL = 32 };
enum { REFUSED = -1, REFUSED_BY_SYSTEM = -2 };

struct Program {
    ErlDrvPort port;
    /* What we read from and write to, or -1. */
    int in, out;
    int packet;
    size_t low, high;
    bool busy;
    /* The option `exit_status`; that the program has ended, and how; and that there is nothing more to read. */
    bool asks, over, silent;
    int status;
    /* The length of a packet, as far as it has come, and what there is of the packet. */
    unsigned char head[4];
    int headed;
    char *body;
    size_t size, got;
    /* Only for files where writing may block: another thread does it then. */
    ErlDrvPDL lock;
    bool writing;
    /* Reading has ended before everything was written: 0, or an error, or -1 if there was none. */
    int last;
    /* The port, and that other thread. */
    _Atomic int users;
};

/* What another thread has to say. */
struct News { enum { STARTED, OVER, WROTE } what; int64_t number; int code; struct Program *of; };

/* ---- a program, on its own thread */

struct Start {
    struct Door *door;
    char *program, **arguments, **variables, *directory;
    /* Its standard input and output, or -1. */
    int in, out;
    int flags;
};

static void tell(struct Door *d, struct News news)
{
    struct News *n = malloc(sizeof *n);
    if (!n) abort();
    *n = news;
    hand_over(d, n, free);
}

static void keep_open(posix_spawn_file_actions_t *files, int fd)
{
    if (fcntl(fd, F_GETFD) < 0) return;
#ifdef __APPLE__
    posix_spawn_file_actions_addinherit_np(files, fd);
#else
    (void)files;
#endif
}

/* Answers an error, or 0. */
static int start_it(struct Start *s, pid_t *pid)
{
    if (s->directory) {
        struct stat about;
        int code = stat(s->directory, &about) ? errno : !S_ISDIR(about.st_mode) ? ENOTDIR : access(s->directory, X_OK) ? errno : 0;
        if (code) {
            fprintf(stderr, "spawn: Could not cd to %s\r\n", s->directory);
            return code;
        }
    }
    posix_spawn_file_actions_t files;
    posix_spawnattr_t how;
    sigset_t none, usual;
    posix_spawn_file_actions_init(&files);
    posix_spawnattr_init(&how);
    sigemptyset(&none);
    sigemptyset(&usual);
    /* Erlang itself does something with these, so programs get the default, whatever there was before. */
    sigaddset(&usual, SIGTERM), sigaddset(&usual, SIGINT), sigaddset(&usual, SIGQUIT);
    posix_spawnattr_setsigmask(&how, &none);
    posix_spawnattr_setsigdefault(&how, &usual);
    short flags = POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSID;
#ifdef __APPLE__
    flags |= POSIX_SPAWN_CLOEXEC_DEFAULT;
#endif
    posix_spawnattr_setflags(&how, flags);
    if (s->directory) posix_spawn_file_actions_addchdir_np(&files, s->directory);
    bool usual_files = !(s->flags & OTHER_FILES);
    if (usual_files && s->in >= 0) posix_spawn_file_actions_adddup2(&files, s->in, 0); else keep_open(&files, 0);
    if (usual_files && s->out >= 0) posix_spawn_file_actions_adddup2(&files, s->out, 1); else keep_open(&files, 1);
    if (s->flags & ERRORS_TOO && s->out >= 0) posix_spawn_file_actions_adddup2(&files, s->out, 2); else keep_open(&files, 2);
    if (!usual_files && s->in >= 0) posix_spawn_file_actions_adddup2(&files, s->in, 3);
    if (!usual_files && s->out >= 0) posix_spawn_file_actions_adddup2(&files, s->out, 4);
#ifndef __APPLE__
    posix_spawn_file_actions_addclosefrom_np(&files, usual_files ? 3 : 5);
#endif
    int code = posix_spawn(pid, s->program, &files, &how, s->arguments, s->variables);
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&how);
    return code;
}

static void drop_start(struct Start *s)
{
    if (s->in >= 0) close(s->in);
    if (s->out >= 0) close(s->out);
    free(s->program), free(s->directory);
    if (s->arguments) free(s->arguments[0]);
    if (s->variables) free(s->variables[0]);
    free(s->arguments), free(s->variables);
    free(s);
}

/* A program started for a port reports through that port. Only other
 * child statuses (for example a fork in a library) go to the signal server.
 * The listener can lag behind waitpid, so remember recent completions. */
struct Child { pid_t pid; struct Child *next; };
static pthread_mutex_t children_lock = PTHREAD_MUTEX_INITIALIZER;
static struct Child *children;
static pid_t recent[256];
static unsigned cursor;

bool program_child(pid_t pid)
{
    bool found = false;
    pthread_mutex_lock(&children_lock);
    for (struct Child *c = children; c; c = c->next)
        if (c->pid == pid) { found = true; break; }
    for (unsigned i = 0; !found && i < sizeof recent / sizeof *recent; ++i)
        if (recent[i] == pid) { recent[i] = 0; found = true; }
    pthread_mutex_unlock(&children_lock);
    return found;
}

static void *live(void *at)
{
    struct Start *s = at;
    struct Door *d = s->door;
    pid_t pid = 0;
    struct Child child;
    pthread_mutex_lock(&children_lock);
    int code = start_it(s, &pid), status = 0;
    if (!code) {
        child = (struct Child){pid, children};
        children = &child;
    }
    pthread_mutex_unlock(&children_lock);
    drop_start(s);
    /* A program that could not begin looks like one that ended at once and said why. */
    tell(d, (struct News){.what = STARTED, .number = code ? 0 : pid});
    if (code) status = (code & 255) << 8;
    else {
        pid_t ended;
        do ended = waitpid(pid, &status, 0); while (ended < 0 && errno == EINTR);
        if (ended < 0) status = 255 << 8;
        pthread_mutex_lock(&children_lock);
        struct Child **link = &children;
        while (*link != &child) link = &(*link)->next;
        *link = child.next;
        recent[cursor++ % (sizeof recent / sizeof *recent)] = pid;
        pthread_mutex_unlock(&children_lock);
    }
    tell(d, (struct News){.what = OVER, .code = WIFSIGNALED(status) ? 128 + WTERMSIG(status) : WEXITSTATUS(status)});
    door_done(d);
    return NULL;
}

/* ---- opening */

/* The options of a port, in the order of vm/ports.blood. */
enum { FLAGS = 1, IN, OUT, PACKET, LOW, HIGH, NAME, ARGUMENTS, VARIABLES, DIRECTORY };

static int64_t option(const Word *all, int i) { return (int64_t)all[i] >> 4; }
static char *text_option(struct enif_environment_t *env, ERL_NIF_TERM options, int i, size_t *size)
{
    unsigned char *at;
    if (!bytes_of(env, beside(options, object(options)[i]), &at, size, true)) abort();
    char *text = malloc(*size + 1);
    if (!text) abort();
    memcpy(text, at, *size);
    text[*size] = 0;
    return text;
}
/* Texts that each end in a zero. The memory of all belongs to the first. */
static char **texts_option(struct enif_environment_t *env, ERL_NIF_TERM options, int i)
{
    size_t size, n = 0;
    char *text = text_option(env, options, i, &size);
    for (size_t k = 0; k < size; k++) n += !text[k];
    char **to = malloc((n + 1) * sizeof *to);
    if (!to) abort();
    /* With none the memory is still kept: its owner looks for it in the first place. */
    if (!n) return free(text), to[0] = NULL, to;
    char *next = text;
    for (size_t k = 0; k < n; k++) to[k] = next, next += strlen(next) + 1;
    to[n] = NULL;
    return to;
}

static void drop_program(struct Program *p)
{
    if (--p->users) return;
    free(p->body);
    free(p);
}
static struct Program *new_program(ErlDrvPort port, const Word *all)
{
    struct Program *p = calloc(1, sizeof *p);
    if (!p) abort();
    p->port = port, p->in = p->out = -1, p->users = 1;
    p->packet = (int)option(all, PACKET), p->low = (size_t)option(all, LOW), p->high = (size_t)option(all, HIGH);
    if (!p->high) p->low = p->high = SIZE_MAX;
    p->asks = option(all, FLAGS) & ASKS_STATUS;
    return p;
}

/* One end for us, which never blocks, and one for the program, with a number that no file of a program has. */
static bool open_pipe(int *ours, int *its, bool we_read)
{
    int both[2];
    if (pipe(both)) return false;
    *ours = both[we_read ? 0 : 1];
    int other = both[we_read ? 1 : 0];
    *its = fcntl(other, F_DUPFD_CLOEXEC, 10);
    int code = errno;
    close(other);
    if (*its < 0) {
        close(*ours);
        *ours = -1;
        errno = code;
        return false;
    }
    fcntl(*ours, F_SETFD, FD_CLOEXEC);
    fcntl(*ours, F_SETFL, fcntl(*ours, F_GETFL) | O_NONBLOCK);
    return true;
}

static ErlDrvData start_program(ErlDrvPort port, struct enif_environment_t *env, ERL_NIF_TERM options)
{
    const Word *all = object(options);
    size_t size;
    struct Start *s = calloc(1, sizeof *s);
    if (!s) abort();
    s->in = s->out = -1;
    s->flags = (int)option(all, FLAGS);
    s->program = text_option(env, options, NAME, &size);
    s->directory = text_option(env, options, DIRECTORY, &size);
    if (!size) free(s->directory), s->directory = NULL;
    s->arguments = texts_option(env, options, ARGUMENTS);
    s->variables = texts_option(env, options, VARIABLES);
    struct Program *p = new_program(port, all);
    int code = 0;
    if (!(s->flags & BY_SHELL) && access(s->program, X_OK)) code = errno;
    if (!code && s->flags & READS && !open_pipe(&p->in, &s->out, true)) code = errno;
    if (!code && s->flags & WRITES && !open_pipe(&p->out, &s->in, false)) code = errno;
    if (!code) {
        /* Writing to a program that has ended is an error like others. As in OTP, programs ignore that signal, too. */
        signal(SIGPIPE, SIG_IGN);
        pthread_attr_t small_stack;
        pthread_t thread;
        pthread_attr_init(&small_stack);
        pthread_attr_setstacksize(&small_stack, 128 * 1024);
        pthread_attr_setdetachstate(&small_stack, PTHREAD_CREATE_DETACHED);
        s->door = door_at((Word)port);
        code = pthread_create(&thread, &small_stack, live, s);
        pthread_attr_destroy(&small_stack);
        if (!code) return (ErlDrvData)p;
        door_done(s->door);
    }
    if (p->in >= 0) close(p->in);
    if (p->out >= 0) close(p->out);
    drop_start(s);
    free(p);
    errno = code;
    return (ErlDrvData)REFUSED_BY_SYSTEM;
}

/* Writing only leaves out waiting if nobody else can notice: whoever has the other end of the same open file does not expect that. So
 * this is for terminals only, and if we do not also read from one, for a terminal that is opened anew. */
static bool never_blocks(int in, int out, bool reads)
{
    if (!reads || !isatty(out)) return false;
    if (!isatty(in)) {
        char name[256];
        int new = ttyname_r(out, name, sizeof name) ? -1 : open(name, O_WRONLY | O_CLOEXEC);
        if (new < 0) return false;
        dup2(new, out);
        close(new);
    }
    return fcntl(out, F_SETFL, fcntl(out, F_GETFL) | O_NONBLOCK) == 0;
}

static ErlDrvData start_files(ErlDrvPort port, struct enif_environment_t *env, ERL_NIF_TERM options)
{
    (void)env;
    const Word *all = object(options);
    int64_t in = option(all, IN), out = option(all, OUT), most = getdtablesize();
    int flags = (int)option(all, FLAGS);
    if (in < 0 || out < 0 || (flags & READS && in >= most) || (flags & WRITES && out >= most)) return (ErlDrvData)REFUSED;
    struct Program *p = new_program(port, all);
    signal(SIGPIPE, SIG_IGN);
    if (flags & READS) p->in = (int)in;
    if (flags & WRITES) {
        p->out = (int)out;
        if (!never_blocks(p->in, p->out, flags & READS)) p->lock = driver_pdl_create(port);
    }
    if (p->in >= 0) driver_select(port, (ErlDrvEvent)(intptr_t)p->in, ERL_DRV_READ | ERL_DRV_USE, 1);
    return (ErlDrvData)p;
}

/* ---- what comes from there */

static void now_busy(struct Program *p, bool busy)
{
    if (p->busy != busy) set_busy_port(p->port, p->busy = busy);
}

static void silent(struct Program *p, int code)
{
    driver_select(p->port, (ErlDrvEvent)(intptr_t)p->in, ERL_DRV_READ | ERL_DRV_WRITE, 0);
    free(p->body);
    p->body = NULL, p->headed = 0;
    if (p->lock && driver_sizeq(p->port) > 0) p->last = code ? code : -1;
    else if (code) driver_failure_posix(p->port, code);
    else if (p->asks && !p->over) p->silent = true;
    else {
        if (p->asks) driver_report_exit(p->port, p->status);
        driver_failure_eof(p->port);
    }
}

/* Packets have their length in front. Each is a message of its own. */
static bool give(struct Program *p, char *from, size_t n)
{
    if (!p->packet) return driver_output(p->port, from, n), true;
    while (n) {
        if (p->headed < p->packet) {
            p->head[p->headed++] = (unsigned char)*from++, n--;
            if (p->headed < p->packet) continue;
            p->size = p->got = 0;
            for (int i = 0; i < p->packet; i++) p->size = p->size << 8 | p->head[i];
            if (p->size > n) {
                p->body = malloc(p->size);
                if (!p->body) return false;
            }
        }
        if (!p->body) {
            driver_output(p->port, from, p->size);
            from += p->size, n -= p->size;
        } else {
            size_t more = p->size - p->got < n ? p->size - p->got : n;
            memcpy(p->body + p->got, from, more);
            p->got += more, from += more, n -= more;
            if (p->got < p->size) continue;
            driver_output(p->port, p->body, p->size);
            free(p->body);
            p->body = NULL;
        }
        p->headed = 0;
    }
    return true;
}

/* For what goes through this thread. Two programs may have something to say at the same time. */
enum { ROOM = 65536 };
static char *room_here(void)
{
    static _Thread_local char *room;
    if (!room && !(room = malloc(ROOM))) abort();
    return room;
}
static void can_read(ErlDrvData data, ErlDrvEvent event)
{
    char *room = room_here();
    struct Program *p = (struct Program *)data;
    ssize_t n = read((int)(intptr_t)event, room, ROOM);
    if (n > 0) {
        if (!give(p, room, (size_t)n)) silent(p, ENOMEM);
    } else if (n == 0) silent(p, 0);
    else if (errno != EINTR && errno != EAGAIN) silent(p, errno);
}

/* ---- what goes there */

enum { PIECES = 16 };

/* On another thread. The bytes are copied, because the port may end before they are written. */
static void write_some(void *at)
{
    struct News *n = at;
    struct Program *p = n->of;
    char *room = room_here();
    size_t used = 0;
    int pieces;
    driver_pdl_lock(p->lock);
    SysIOVec *v = driver_peekq(p->port, &pieces);
    for (int i = 0; i < pieces && used < ROOM; i++) {
        size_t more = v[i].iov_len < ROOM - used ? v[i].iov_len : ROOM - used;
        memcpy(room + used, v[i].iov_base, more);
        used += more;
    }
    int out = p->out;
    driver_pdl_unlock(p->lock);
    do n->number = used ? write(out, room, used) : 0; while (n->number < 0 && errno == EINTR);
    n->code = n->number < 0 ? errno : 0;
}
static void drop_write(void *at)
{
    drop_program(((struct News *)at)->of);
    free(at);
}
static void write_later(struct Program *p)
{
    struct News *n = calloc(1, sizeof *n);
    if (!n) abort();
    n->what = WROTE, n->of = p;
    p->writing = true, p->users++;
    driver_async(p->port, NULL, write_some, n, drop_write);
}

static void to_write(ErlDrvData data, ErlIOVec *v)
{
    struct Program *p = (struct Program *)data;
    size_t size = v->size;
    if (p->packet && p->packet < 4 && size >> 8 * p->packet) return (void)driver_failure_posix(p->port, EINVAL);
    if (p->out < 0) return (void)driver_failure_posix(p->port, EBADF);
    unsigned char head[4] = {(unsigned char)(size >> 24), (unsigned char)(size >> 16), (unsigned char)(size >> 8), (unsigned char)size};
    v->iov[0] = (SysIOVec){head + 4 - p->packet, (size_t)p->packet};
    v->size += (size_t)p->packet;
    if (!v->size) return;
    if (p->lock) {
        driver_pdl_lock(p->lock);
        driver_enqv(p->port, v, 0);
        driver_pdl_unlock(p->lock);
        if (!p->writing) write_later(p);
    } else if (driver_sizeq(p->port) > 0) driver_enqv(p->port, v, 0);
    else {
        ssize_t n = writev(p->out, v->iov, v->vsize < PIECES ? v->vsize : PIECES);
        if (n == (ssize_t)v->size) return;
        if (n < 0 && errno != EINTR && errno != EAGAIN) return (void)driver_failure_posix(p->port, errno);
        driver_enqv(p->port, v, n < 0 ? 0 : (size_t)n);
        driver_select(p->port, (ErlDrvEvent)(intptr_t)p->out, ERL_DRV_WRITE | ERL_DRV_USE, 1);
    }
    if (driver_sizeq(p->port) >= p->high) now_busy(p, true);
}

static void can_write(ErlDrvData data, ErlDrvEvent event)
{
    struct Program *p = (struct Program *)data;
    int pieces;
    SysIOVec *v = driver_peekq(p->port, &pieces);
    if (v) {
        ssize_t n = writev((int)(intptr_t)event, v, pieces < PIECES ? pieces : PIECES);
        if (n < 0 && (errno == EINTR || errno == EAGAIN)) return;
        if (n < 0) {
            int code = errno;
            driver_select(p->port, event, ERL_DRV_WRITE, 0);
            driver_failure_posix(p->port, code);
            return;
        }
        if (driver_deq(p->port, (size_t)n) < p->low) now_busy(p, false);
    }
    if (driver_sizeq(p->port) == 0) {
        now_busy(p, false);
        driver_select(p->port, event, ERL_DRV_WRITE, 0);
    }
}

/* ---- what other threads have done */

static void heard(ErlDrvData data, ErlDrvThreadData said)
{
    struct Program *p = (struct Program *)data;
    struct News n = *(struct News *)said;
    free((void *)said);
    switch (n.what) {
    case STARTED:
        if (n.number) erl_drv_set_os_pid(p->port, (long)n.number);
        erl_drv_init_ack(p->port, data);
        if (p->in >= 0) driver_select(p->port, (ErlDrvEvent)(intptr_t)p->in, ERL_DRV_READ | ERL_DRV_USE, 1);
        break;
    case OVER:
        p->over = true, p->status = n.code;
        if (!p->silent) break;
        p->silent = false;
        driver_report_exit(p->port, p->status);
        driver_failure_eof(p->port);
        break;
    case WROTE: {
        p->writing = false, p->users--;
        if (n.code) return (void)driver_failure_posix(p->port, n.code);
        driver_pdl_lock(p->lock);
        size_t left = driver_deq(p->port, (size_t)n.number);
        driver_pdl_unlock(p->lock);
        if (left < p->low || !left) now_busy(p, false);
        if (left) write_later(p);
        else if (p->last > 0) driver_failure_posix(p->port, p->last);
        else if (p->last < 0) driver_failure_eof(p->port);
    }
    }
}

/* ---- the end */

static void stop_program(ErlDrvData data)
{
    struct Program *p = (struct Program *)data;
    if (p->in >= 0) driver_select(p->port, (ErlDrvEvent)(intptr_t)p->in, ERL_DRV_USE, 0);
    if (p->out >= 0) driver_select(p->port, (ErlDrvEvent)(intptr_t)p->out, ERL_DRV_USE, 0);
    drop_program(p);
}
static void close_file(ErlDrvEvent event, void *none)
{
    (void)none;
    close((int)(intptr_t)event);
}
/* The files stay open, and whoever else has them finds them as they were. */
static void stop_files(ErlDrvData data)
{
    struct Program *p = (struct Program *)data;
    if (p->in >= 0) driver_select(p->port, (ErlDrvEvent)(intptr_t)p->in, ERL_DRV_USE_NO_CALLBACK | ERL_DRV_READ | ERL_DRV_WRITE, 0);
    if (p->out >= 0) {
        driver_select(p->port, (ErlDrvEvent)(intptr_t)p->out, ERL_DRV_USE_NO_CALLBACK | ERL_DRV_WRITE, 0);
        if (!p->lock) fcntl(p->out, F_SETFL, fcntl(p->out, F_GETFL) & ~O_NONBLOCK);
    }
    drop_program(p);
}

/* The size of the terminal, for whoever serves the console: columns and rows. */
enum { WINDOW_SIZE = 0x018b0900 + 100 };
static ssize_t control_files(ErlDrvData data, unsigned command, char *from, size_t size, char **to, size_t room)
{
    (void)from, (void)size, (void)room;
    struct Program *p = (struct Program *)data;
    struct winsize w;
    if (command != WINDOW_SIZE || ((p->out < 0 || ioctl(p->out, TIOCGWINSZ, &w)) && (p->in < 0 || ioctl(p->in, TIOCGWINSZ, &w)))) return -1;
    uint32_t both[2] = {w.ws_col, w.ws_row};
    memcpy(*to, both, sizeof both);
    return sizeof both;
}

#define SINCE .extended_marker = EXTENDED_MARKER, .major_version = DRIVER_MAJOR, .minor_version = DRIVER_MINOR
static ErlDrvEntry programs = {.driver_name = "spawn", .stop = stop_program, .outputv = to_write, .ready_input = can_read, .ready_output = can_write,
                               .ready_async = heard, .stop_select = close_file, SINCE, .driver_flags = ERL_DRV_FLAG_USE_PORT_LOCKING | ERL_DRV_FLAG_USE_INIT_ACK};
static ErlDrvEntry open_files = {.driver_name = "fd", .stop = stop_files, .outputv = to_write, .ready_input = can_read, .ready_output = can_write,
                                 .ready_async = heard, .stop_select = close_file, .control = control_files, SINCE};
const struct OwnDriver own_programs = {&programs, start_program}, own_files = {&open_files, start_files};

/* The driver of the port that is there from the beginning. The BEAM starts programs with it; here it does nothing, but can be seen. */
static ErlDrvData start_nothing(ErlDrvPort port, char *name) { return (void)name, (ErlDrvData)port; }
static ErlDrvEntry nothing = {.driver_name = "forker", .start = start_nothing, SINCE};
const struct OwnDriver own_forker = {&nothing, NULL};
