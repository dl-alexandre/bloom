/* The native half of OTP's module `prim_socket`, on which its module `socket` stands. It is a library like any other: it needs
 * nothing of the runtime system but `erl_nif`, and [[file_behind]] for what a handle of `prim_file` stands for. What each function
 * answers was found out by asking OTP, also where that is odd: who comes first when several processes want to read, what is
 * counted, and what is wrong with an argument.
 *
 * A socket never waits. If there is nothing to do yet the caller hears `select`, and gets a message once it is worth trying again:
 * `{'$socket', Socket, select, Reference}`. For each direction there is one process that has been told that. All others wait
 * behind it, and each has its turn when the one before it is done. */
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE /* SCM_CREDENTIALS */
#endif
#include "addresses.h"
#ifdef __linux__
#include <pthread.h>
#include <sched.h>
#include <sys/syscall.h>
#if defined(SYS_setns) && defined(CLONE_NEWNET)
#define HAVE_LINUX_NETNS
#endif
#include <net/if_arp.h>
#include <netinet/udp.h>
#include <netinet/ip_icmp.h>
#include <netinet/icmp6.h>
#include <linux/in6.h>
#include <linux/errqueue.h>
#include <time.h>
#if defined(IPPROTO_SCTP) && defined(__has_include)
#if __has_include(<netinet/sctp.h>)
#include <netinet/sctp.h>
#if defined(SCTP_SEND_FAILED_EVENT) && defined(HAVE_SCTP_PDAPI_EVENT_PDAPI_SEQ) && defined(SCTP_GET_ASSOC_STATS)
#define HAVE_LINUX_SCTP
#endif
#endif
#endif
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <netdb.h>
#include <netinet/ip.h>
#include <netinet/tcp.h>
#include <net/if.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/un.h>
#include <unistd.h>
#ifdef __APPLE__
#include <net/if_dl.h>
#else
#include <sys/sendfile.h>
#endif

#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0
#endif

#define COUNT(all) (sizeof(all) / sizeof *(all))

enum Way { READS, WRITES, ACCEPTS, WAYS };
/* What a socket has been through, for each direction. The names are in `write_state`. */
enum { BOUND = 1, LISTENING = 2, ACCEPTING = 4, CONNECTING = 8, CONNECTED = 0x10, SELECTED = 0x20, CLOSING = 0x40, CLOSED = 0x80 };
enum { ROOM = 8192, CONTROL_ROOM = 1024, MOST_PIECES = 1024 };

struct Waiter {
    struct Waiter *next;
    ErlNifPid pid;
    ErlNifMonitor watch;
    ErlNifEnv *env;
    ERL_NIF_TERM reference;
};
/* `run` is what has come or gone in parts since the last whole one. */
struct Count { uint64_t tries, waits, fails, packets, bytes, most, run; };

struct Socket {
    ErlNifMutex *lock;
    int fd, domain, type, protocol;
    /* Where it was opened from a file: its number, and whether we have made our own. */
    int from;
    bool copied;
    unsigned reading, writing;
    ErlNifPid owner, closer;
    ErlNifMonitor owner_watch, closer_watch;
    /* What the one who closes waits for, if the system still used the file. */
    ErlNifEnv *close_env;
    ERL_NIF_TERM close_reference;
    /* The first of each is the one that was told to try again. */
    struct Waiter *lines[WAYS];
    struct Waiter *connector;

    bool debugs, tells_overflow, registered, reads_ahead;
    size_t room, control_room, send_control_room;
    /* So often may the room be filled in a row before that counts as all, and so often it has been. Said is whether as a pair. */
    int most_reads, reads;
    bool reads_said;
    ErlNifEnv *meta_env;
    ERL_NIF_TERM meta;

    /* The file that is being sent. */
    int file;
    struct Count in, out, accepted, sent_file;
    uint64_t file_calls, file_most;
};

static ErlNifResourceType *sockets;
static ErlNifPid registry;
static bool registers = true, debugs, tells_overflow;

/* How many sockets there are, of each kind. */
enum { ALL, V4, V6, LOCALS, STREAMS, DATAGRAMS, SEQUENCES, IPS, TCPS, UDPS, SCTPS, KINDS };
static _Atomic int64_t there[KINDS];

static void count_socket(const struct Socket *s, int by)
{
    there[ALL] += by;
    if (s->domain == AF_INET) there[V4] += by;
    /* The BEAM never counts any as local. */
    if (s->domain == AF_INET6 || s->domain == AF_LOCAL) there[V6] += by;
    if (s->type == SOCK_STREAM) there[STREAMS] += by;
    if (s->type == SOCK_DGRAM) there[DATAGRAMS] += by;
    if (s->type == SOCK_SEQPACKET) there[SEQUENCES] += by;
    if (s->protocol == IPPROTO_IP) there[IPS] += by;
    if (s->protocol == IPPROTO_TCP) there[TCPS] += by;
    if (s->protocol == IPPROTO_UDP) there[UDPS] += by;
    if (s->protocol == 132) there[SCTPS] += by;
}

/* ---- answers */

static ERL_NIF_TERM ok(ErlNifEnv *env, ERL_NIF_TERM t) { return pair(env, name(env, "ok"), t); }
static ERL_NIF_TERM error(ErlNifEnv *env, ERL_NIF_TERM why) { return pair(env, name(env, "error"), why); }
static ERL_NIF_TERM invalid(ErlNifEnv *env, const char *what) { return pair(env, name(env, "invalid"), name(env, what)); }
static ERL_NIF_TERM wrong_state(ErlNifEnv *env) { return enif_raise_exception(env, invalid(env, "state")); }
static ERL_NIF_TERM closed(ErlNifEnv *env) { return error(env, name(env, "closed")); }
static ERL_NIF_TERM posix(ErlNifEnv *env, int code) { return problem(env, code); }
static ERL_NIF_TERM done(ErlNifEnv *env, int code) { return code ? posix(env, code) : name(env, "ok"); }
static ERL_NIF_TERM truth(ErlNifEnv *env, bool b) { return name(env, b ? "true" : "false"); }
static bool read_truth(ErlNifEnv *env, ERL_NIF_TERM t, bool *to) { return t == name(env, "true") ? *to = true, true : t == name(env, "false") ? *to = false, true : false; }
static ERL_NIF_TERM out_of_range(ErlNifEnv *env, ERL_NIF_TERM t) { return pair(env, name(env, "invalid"), pair(env, name(env, "integer_range"), t)); }
/* A number that is too large is an answer, and what is no number a failure. */
static bool read_int(ErlNifEnv *env, ERL_NIF_TERM t, int *to, ERL_NIF_TERM *why)
{
    if (enif_get_int(env, t, to)) return true;
    int64_t large;
    double fraction;
    int enif_get_double(ErlNifEnv *, ERL_NIF_TERM, double *);
    return *why = !enif_get_int64(env, t, &large) && (!enif_is_number(env, t) || enif_get_double(env, t, &fraction)) ? badarg(env) : out_of_range(env, t), false;
}
static bool read_size(ErlNifEnv *env, ERL_NIF_TERM t, size_t *to, ERL_NIF_TERM *why)
{
    uint64_t n;
    int small;
    if (enif_get_uint64(env, t, &n) && n <= SSIZE_MAX) return *to = n, true;
    if (read_int(env, t, &small, why)) *why = out_of_range(env, t);
    return false;
}

static ERL_NIF_TERM socket_term(ErlNifEnv *env, struct Socket *s) { return pair(env, name(env, "$socket"), enif_make_resource(env, s)); }
static ERL_NIF_TERM message(ErlNifEnv *env, struct Socket *s, const char *what, ERL_NIF_TERM about)
{
    ERL_NIF_TERM all[] = {name(env, "$socket"), socket_term(env, s), name(env, what), about};
    return enif_make_tuple_from_array(env, all, 4);
}
static void send_to(ErlNifEnv *env, const ErlNifPid *pid, struct Socket *s, const char *what, ERL_NIF_TERM about)
{
    ErlNifEnv *own = enif_alloc_env();
    enif_send(env, pid, own, message(own, s, what, enif_make_copy(own, about)));
    enif_free_env(own);
}
static void tell_registry(ErlNifEnv *env, struct Socket *s, const char *what)
{
    ErlNifEnv *own = enif_alloc_env();
    ERL_NIF_TERM all[] = {name(own, "$socket"), name(own, what), socket_term(own, s)};
    enif_send(env, &registry, own, enif_make_tuple_from_array(own, all, 3));
    enif_free_env(own);
}

/* ---- those who wait */

static bool is_me(ErlNifEnv *env, const ErlNifPid *pid)
{
    ErlNifPid me;
    return enif_self(env, &me)->pid == pid->pid;
}
static struct Waiter *new_waiter(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM reference)
{
    struct Waiter *w = calloc(1, sizeof *w);
    if (!w) abort();
    enif_self(env, &w->pid);
    w->env = enif_alloc_env();
    w->reference = enif_make_copy(w->env, reference);
    enif_monitor_process(env, s, &w->pid, &w->watch);
    return w;
}
static void drop_waiter(ErlNifEnv *env, struct Socket *s, struct Waiter *w)
{
    if (!w) return;
    enif_demonitor_process(env, s, &w->watch);
    enif_free_env(w->env);
    free(w);
}
static void abort_waiter(ErlNifEnv *env, struct Socket *s, struct Waiter *w, const char *why)
{
    send_to(env, &w->pid, s, "abort", pair(w->env, w->reference, name(w->env, why)));
}

/* Has the system tell this one once it can go on. */
static bool select_for(ErlNifEnv *env, struct Socket *s, enum Way way, struct Waiter *w)
{
    ErlNifEnv *own = enif_alloc_env();
    ERL_NIF_TERM text = message(own, s, "select", enif_make_copy(own, w->reference));
    int said = enif_select_x(env, s->fd, (way == WRITES ? ERL_NIF_SELECT_WRITE : ERL_NIF_SELECT_READ) | ERL_NIF_SELECT_CUSTOM_MSG, s, &w->pid, text, own);
    enif_free_env(own);
    *(way == WRITES ? &s->writing : &s->reading) |= SELECTED;
    return said >= 0;
}
static void mark_accepting(struct Socket *s) { s->reading = s->lines[ACCEPTS] ? s->reading | ACCEPTING : s->reading & ~(unsigned)ACCEPTING; }
/* The first one is gone. The next one that can be told has its turn. */
static void next_turn(ErlNifEnv *env, struct Socket *s, enum Way way)
{
    struct Waiter *w;
    while ((w = s->lines[way]) && !select_for(env, s, way, w)) {
        s->lines[way] = w->next;
        abort_waiter(env, s, w, "closed");
        drop_waiter(env, s, w);
    }
    mark_accepting(s);
}
/* The caller is done, which only matters if it was its turn. */
static void leave_line(ErlNifEnv *env, struct Socket *s, enum Way way)
{
    struct Waiter *w = s->lines[way];
    if (!w || !is_me(env, &w->pid)) return;
    s->lines[way] = w->next;
    drop_waiter(env, s, w);
    next_turn(env, s, way);
}
/* Nobody needs to try any more. The caller knows already. */
static void fail_line(ErlNifEnv *env, struct Socket *s, enum Way way, const char *why)
{
    struct Waiter *w = s->lines[way];
    s->lines[way] = NULL;
    for (bool first = true; w; first = false) {
        struct Waiter *next = w->next;
        if (!first || !is_me(env, &w->pid)) abort_waiter(env, s, w, why);
        drop_waiter(env, s, w);
        w = next;
    }
    mark_accepting(s);
}
/* The caller has not got everything yet and will go on at once. */
static void stay_first(ErlNifEnv *env, struct Socket *s, enum Way way, ERL_NIF_TERM reference)
{
    struct Waiter *w = s->lines[way];
    if (!w) {
        s->lines[way] = new_waiter(env, s, reference);
        return;
    }
    enif_clear_env(w->env);
    w->reference = enif_make_copy(w->env, reference);
}
/* Whether the caller may try now, or what it hears. `polls` is somebody who does not want to wait. */
static bool may_try(ErlNifEnv *env, struct Socket *s, enum Way way, ERL_NIF_TERM reference, bool polls, ERL_NIF_TERM *otherwise)
{
    struct Waiter **at = &s->lines[way];
    if (!*at || is_me(env, &(*at)->pid)) return true;
    while (*at) {
        if (is_me(env, &(*at)->pid)) return *otherwise = wrong_state(env), false;
        at = &(*at)->next;
    }
    if (polls) return *otherwise = name(env, "timeout"), false;
    *at = new_waiter(env, s, reference);
    return *otherwise = name(env, "select"), false;
}
/* There is nothing to do yet. The caller stays the first, or becomes it. */
static ERL_NIF_TERM wait_for(ErlNifEnv *env, struct Socket *s, enum Way way, ERL_NIF_TERM reference)
{
    struct Waiter *w = s->lines[way];
    if (!w) w = s->lines[way] = new_waiter(env, s, reference);
    else {
        if (way == ACCEPTS) abort_waiter(env, s, w, "cancelled");
        enif_clear_env(w->env);
        w->reference = enif_make_copy(w->env, reference);
    }
    if (!select_for(env, s, way, w)) {
        s->lines[way] = w->next;
        drop_waiter(env, s, w);
        next_turn(env, s, way);
        return posix(env, EINVAL);
    }
    mark_accepting(s);
    return name(env, "select");
}

/* ---- opening and closing */

static int without_waiting(int fd, bool on)
{
    int flags = fcntl(fd, F_GETFL);
    return flags < 0 ? -1 : fcntl(fd, F_SETFL, on ? flags | O_NONBLOCK : flags & ~O_NONBLOCK);
}

static void stop_sending(struct Socket *s)
{
    if (s->file >= 0) close(s->file);
    s->file = -1;
}
/* The end of the file itself. Nothing uses it any more. */
static int close_file(ErlNifEnv *env, struct Socket *s)
{
    int code = 0;
    if (s->fd >= 0 && close(s->fd)) code = errno;
    if (s->fd >= 0) count_socket(s, -1);
    s->fd = -1;
    stop_sending(s);
    s->reading |= CLOSED, s->writing |= CLOSED;
    if (!enif_is_pid_undefined(&s->owner)) enif_demonitor_process(env, s, &s->owner_watch);
    enif_set_pid_undefined(&s->owner), enif_set_pid_undefined(&s->closer);
    if (s->close_env) enif_free_env(s->close_env);
    s->close_env = NULL;
    if (s->registered) tell_registry(env, s, "del");
    return code;
}
/* From now on nobody may do anything with it. Everybody who waits hears that, but not if they have been told to try again. Answers
 * whether the system has let go of the file. */
static bool begin_close(ErlNifEnv *env, struct Socket *s)
{
    s->reading |= CLOSING, s->writing |= CLOSING;
    int said = enif_select(env, s->fd, ERL_NIF_SELECT_STOP, s, NULL, name(env, "undefined"));
    for (int way = READS; way < WAYS; way++) {
        bool told = !(said & (way == WRITES ? ERL_NIF_SELECT_WRITE_CANCELLED : ERL_NIF_SELECT_READ_CANCELLED));
        struct Waiter *w = s->lines[way];
        s->lines[way] = NULL;
        for (bool first = true; w; first = false) {
            struct Waiter *next = w->next;
            if (!first || !told) abort_waiter(env, s, w, "closed");
            drop_waiter(env, s, w);
            w = next;
        }
    }
    if (s->connector && said & ERL_NIF_SELECT_WRITE_CANCELLED) abort_waiter(env, s, s->connector, "closed");
    drop_waiter(env, s, s->connector);
    s->connector = NULL;
    s->reading &= ~(unsigned)ACCEPTING, s->writing &= ~(unsigned)CONNECTING;
    return !(said & ERL_NIF_SELECT_STOP_SCHEDULED);
}

/* The system has let go of the file later. */
static void stopped(ErlNifEnv *env, void *at, ErlNifEvent fd, int direct)
{
    struct Socket *s = at;
    (void)fd;
    if (direct) return;
    enif_mutex_lock(s->lock);
    if (!enif_is_pid_undefined(&s->closer) && s->close_env) {
        ErlNifEnv *own = enif_alloc_env();
        ERL_NIF_TERM text = message(own, s, "close", enif_make_copy(own, s->close_reference));
        ErlNifPid to = s->closer;
        enif_free_env(s->close_env);
        s->close_env = NULL;
        enif_mutex_unlock(s->lock);
        enif_send(env, &to, own, text);
        enif_free_env(own);
        return;
    }
    if (s->fd >= 0) close_file(env, s);
    enif_mutex_unlock(s->lock);
}

static void owner_gone(ErlNifEnv *env, struct Socket *s)
{
    enif_set_pid_undefined(&s->owner);
    /* If somebody is closing it, they do the rest. */
    if (!(s->reading & CLOSING) && begin_close(env, s)) close_file(env, s);
}
static void went_down(ErlNifEnv *env, void *at, ErlNifPid *pid, ErlNifMonitor *watch)
{
    struct Socket *s = at;
    (void)pid;
    enif_mutex_lock(s->lock);
    if (!enif_is_pid_undefined(&s->owner) && !enif_compare_monitors(watch, &s->owner_watch)) owner_gone(env, s);
    else if (!enif_is_pid_undefined(&s->closer) && !enif_compare_monitors(watch, &s->closer_watch)) {
        enif_set_pid_undefined(&s->closer);
        /* Without a reference the system has let go already. */
        if (!s->close_env && s->fd >= 0) close_file(env, s);
    } else if (s->connector && !enif_compare_monitors(watch, &s->connector->watch)) {
        enif_select(env, s->fd, ERL_NIF_SELECT_CANCEL | ERL_NIF_SELECT_WRITE, s, NULL, name(env, "undefined"));
        drop_waiter(env, s, s->connector);
        s->connector = NULL;
        s->writing &= ~(unsigned)CONNECTING;
    } else {
        for (int way = READS; way < WAYS; way++) {
            for (struct Waiter **w = &s->lines[way]; *w; w = &(*w)->next) {
                if (enif_compare_monitors(watch, &(*w)->watch)) continue;
                struct Waiter *gone = *w;
                bool first = gone == s->lines[way];
                *w = gone->next;
                drop_waiter(env, s, gone);
                if (first) {
                    enif_select(env, s->fd, ERL_NIF_SELECT_CANCEL | (way == WRITES ? ERL_NIF_SELECT_WRITE : ERL_NIF_SELECT_READ), s, NULL, name(env, "undefined"));
                    next_turn(env, s, way);
                }
                way = WAYS;
                break;
            }
        }
    }
    enif_mutex_unlock(s->lock);
}
/* Nobody refers to it any more. */
static void drop_socket(ErlNifEnv *env, void *at)
{
    struct Socket *s = at;
    (void)env;
    if (s->fd >= 0) close(s->fd), count_socket(s, -1);
    stop_sending(s);
    if (s->close_env) enif_free_env(s->close_env);
    enif_free_env(s->meta_env);
    enif_mutex_destroy(s->lock);
}

/* A socket of the caller. The answer is `{ok, Reference}`. */
static ERL_NIF_TERM new_socket(ErlNifEnv *env, struct Socket init)
{
    struct Socket *s = enif_alloc_resource(sockets, sizeof *s);
    *s = init;
    s->lock = enif_mutex_create("prim_socket");
    s->file = -1;
    s->meta_env = enif_alloc_env();
    s->meta = name(s->meta_env, "undefined");
    enif_set_pid_undefined(&s->closer);
    enif_self(env, &s->owner);
    fcntl(s->fd, F_SETFD, FD_CLOEXEC);
    without_waiting(s->fd, true);
#ifdef SO_NOSIGPIPE
    setsockopt(s->fd, SOL_SOCKET, SO_NOSIGPIPE, &(int){1}, sizeof(int));
#endif
    count_socket(s, 1);
    enif_monitor_process(env, s, &s->owner, &s->owner_watch);
    ERL_NIF_TERM t = enif_make_resource(env, s);
    if (s->registered) tell_registry(env, s, "add");
    enif_release_resource(s);
    return ok(env, t);
}
static struct Socket fresh(ErlNifEnv *env, int fd, int domain, int type, int protocol, ERL_NIF_TERM options)
{
    struct Socket s = {
        .fd = fd, .domain = domain, .type = type, .protocol = protocol, .from = -1, .debugs = debugs, .tells_overflow = tells_overflow, .registered = registers,
        .room = ROOM, .control_room = CONTROL_ROOM, .send_control_room = CONTROL_ROOM, .most_reads = 1,
    };
    ERL_NIF_TERM t;
    if (options && enif_get_map_value(env, options, name(env, "debug"), &t)) read_truth(env, t, &s.debugs);
    if (options && enif_get_map_value(env, options, name(env, "use_registry"), &t)) read_truth(env, t, &s.registered);
    return s;
}

#ifdef HAVE_LINUX_NETNS
static const bool have_netns = true;

struct NamespaceOpen {
    int target, domain, type, protocol;
    int fd, error;
};

/* Only this disposable thread changes namespace. It shares the descriptor
 * table, so the socket survives its exit. Joining it discards the changed
 * namespace even on failure, without a second, fallible setns on a VM thread. */
static void *open_in_namespace(void *arg)
{
    struct NamespaceOpen *job = arg;
    if (!setns(job->target, CLONE_NEWNET))
        job->fd = socket(job->domain, job->type | SOCK_CLOEXEC, job->protocol);
    if (job->fd < 0) job->error = errno;
    return NULL;
}

static int namespace_socket(int domain, int type, int protocol, const ErlNifBinary *path)
{
    /* OTP uses a C filename. Bound even a large binary by the Linux path limit. */
    char file[PATH_MAX];
    size_t n = path->size < sizeof file ? path->size : sizeof file;
    if (n) memcpy(file, path->data, n);
    if (n < sizeof file) file[n] = 0;
    else if (!memchr(file, 0, n)) return errno = ENAMETOOLONG, -1;

    int target = open(file, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOCTTY);
    if (target < 0) return -1;
    struct NamespaceOpen job = {.target = target, .domain = domain, .type = type, .protocol = protocol, .fd = -1};
    pthread_t worker;
    int code = pthread_create(&worker, NULL, open_in_namespace, &job);
    if (!code) {
        /* This is the sole joiner of a joinable thread, never the worker itself. */
        pthread_join(worker, NULL);
        code = job.error;
    }
    close(target);
    if (code) return errno = code, -1;
    return job.fd;
}
#else
static const bool have_netns = false;
#endif

ENTRY(open_new)
{
    (void)count;
    int domain, type, protocol;
    ERL_NIF_TERM why;
    if (!enif_is_map(env, a[3])) return badarg(env);
    if (!read_int(env, a[2], &protocol, &why)) return why;
    if (!read_family(env, a[0], &domain)) return invalid(env, "domain");
    if (!read_type(env, a[1], &type)) return invalid(env, "type");
    int fd;
#ifdef HAVE_LINUX_NETNS
    ERL_NIF_TERM value;
    ErlNifBinary path;
    /* prim_socket encodes list paths. Other non-binaries are ignored by OTP. */
    if (enif_get_map_value(env, a[3], name(env, "netns"), &value) && enif_inspect_binary(env, value, &path))
        fd = namespace_socket(domain, type, protocol, &path);
    else
#endif
        fd = socket(domain, type, protocol);
    if (fd < 0) return posix(env, errno);
#if defined(__linux__) && defined(SO_PROTOCOL)
    /* With the default protocol, count and describe what the kernel chose. */
    if (!protocol) {
        int actual;
        socklen_t size = sizeof actual;
        if (!getsockopt(fd, SOL_SOCKET, SO_PROTOCOL, &actual, &size)) protocol = actual;
    }
#endif
    return new_socket(env, fresh(env, fd, domain, type, protocol, a[3]));
}
/* From a file that is open already. Of its domain the caller has to know. */
ENTRY(open_file_number)
{
    (void)count;
    int fd, domain = 0, type = 0, protocol = 0;
    socklen_t size = sizeof type;
    ERL_NIF_TERM t, why;
    bool copy = true;
    if (!enif_is_map(env, a[1])) return badarg(env);
    if (!read_int(env, a[0], &fd, &why)) return why;
#ifdef SO_DOMAIN
    socklen_t domain_size = sizeof domain;
    if (getsockopt(fd, SOL_SOCKET, SO_DOMAIN, &domain, &domain_size))
#endif
        if (!enif_get_map_value(env, a[1], name(env, "domain"), &t) || !read_family(env, t, &domain)) return invalid(env, "domain");
    if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &size))
        if (!enif_get_map_value(env, a[1], name(env, "type"), &t) || !read_type(env, t, &type)) return invalid(env, "type");
#ifdef SO_PROTOCOL
    socklen_t protocol_size = sizeof protocol;
    if (getsockopt(fd, SOL_SOCKET, SO_PROTOCOL, &protocol, &protocol_size))
#endif
        if (enif_get_map_value(env, a[1], name(env, "protocol"), &t) && !enif_get_int(env, t, &protocol)) protocol = 0;
    if (enif_get_map_value(env, a[1], name(env, "dup"), &t)) read_truth(env, t, &copy);
    int own = copy ? dup(fd) : fd;
    if (own < 0) return posix(env, errno);
    struct Socket s = fresh(env, own, domain, type, protocol, a[1]);
    struct Address peer = {.size = sizeof peer.at};
    s.from = fd, s.copied = copy;
    if (!getpeername(own, &peer.at.any, &peer.size)) s.writing = CONNECTED;
    return new_socket(env, s);
}

/* The socket of a call, locked. */
static struct Socket *socket_of(ErlNifEnv *env, ERL_NIF_TERM t)
{
    struct Socket *s;
    if (!enif_get_resource(env, t, sockets, (void **)&s)) return NULL;
    enif_mutex_lock(s->lock);
    return s;
}
static ERL_NIF_TERM unlock(struct Socket *s, ERL_NIF_TERM t)
{
    enif_mutex_unlock(s->lock);
    return t;
}
#define SOCKET(s) \
    (void)count; \
    struct Socket *s = socket_of(env, a[0]); \
    if (!s) return badarg(env)
#define OPEN(s) \
    SOCKET(s); \
    if (s->reading & CLOSING) return unlock(s, closed(env))

ENTRY(close_socket)
{
    OPEN(s);
    enif_self(env, &s->closer);
    if (begin_close(env, s)) {
        enif_monitor_process(env, s, &s->closer, &s->closer_watch);
        return unlock(s, name(env, "ok"));
    }
    s->close_env = enif_alloc_env();
    s->close_reference = enif_make_ref(s->close_env);
    enif_monitor_process(env, s, &s->closer, &s->closer_watch);
    return unlock(s, ok(env, enif_make_copy(env, s->close_reference)));
}
ENTRY(finish_close)
{
    SOCKET(s);
    if (s->reading & CLOSED) return unlock(s, closed(env));
    if (!(s->reading & CLOSING) || enif_is_pid_undefined(&s->closer) || !is_me(env, &s->closer) || s->close_env) return unlock(s, wrong_state(env));
    enif_demonitor_process(env, s, &s->closer_watch);
    /* If it is to linger, this is where the caller waits. */
    without_waiting(s->fd, false);
    return unlock(s, done(env, close_file(env, s)));
}
ENTRY(shut_down)
{
    SOCKET(s);
    int how = a[1] == name(env, "read") ? SHUT_RD : a[1] == name(env, "write") ? SHUT_WR : a[1] == name(env, "read_write") ? SHUT_RDWR : -1;
    if (how < 0) return unlock(s, enif_raise_exception(env, pair(env, name(env, "invalid"), pair(env, name(env, "how"), a[1]))));
    if (s->reading & CLOSING) return unlock(s, closed(env));
    return unlock(s, done(env, shutdown(s->fd, how) ? errno : 0));
}

/* ---- names and connections */

/* Only an explicit package says which SCTP headers the donor had.
 * Direct runs and older or probed installations retain host discovery. */
#ifdef HAVE_LINUX_SCTP
static int sctp_build = -1;
void vm_nif_sctp_build(int enabled) { sctp_build = enabled; }
#else
void vm_nif_sctp_build(int enabled) { (void)enabled; }
#endif

static bool have_sctp;
#ifdef HAVE_LINUX_SCTP
static ERL_NIF_TERM list_back(ErlNifEnv *, ERL_NIF_TERM);
static ERL_NIF_TERM set(ErlNifEnv *, struct Socket *, int, int, const void *, size_t);
static bool map_part(ErlNifEnv *, ERL_NIF_TERM, const char *, ERL_NIF_TERM *);
#include "socket_sctp.h"
#else
#define bind_many not_here
#define local_names not_here
#define peer_names not_here
#define peel not_here
#endif

ENTRY(bind_socket)
{
    struct Address at;
    OPEN(s);
    if (!read_address(env, a[1], &at)) return unlock(s, invalid(env, "sockaddr"));
    if (bind(s->fd, &at.at.any, at.size)) return unlock(s, posix(env, errno));
    s->reading |= BOUND;
    return unlock(s, name(env, "ok"));
}
ENTRY(listen_socket)
{
    int backlog;
    ERL_NIF_TERM why;
    if (!read_int(env, a[1], &backlog, &why)) return why;
    OPEN(s);
    if (listen(s->fd, backlog)) return unlock(s, posix(env, errno));
    s->reading |= LISTENING;
    return unlock(s, name(env, "ok"));
}
static ERL_NIF_TERM own_name(ErlNifEnv *env, const ERL_NIF_TERM a[], int (*ask)(int, struct sockaddr *, socklen_t *))
{
    int count = 1;
    struct Address at = {.size = sizeof at.at};
    OPEN(s);
    if (ask(s->fd, &at.at.any, &at.size)) return unlock(s, posix(env, errno));
    return unlock(s, ok(env, write_address(env, &at.at.any, at.size)));
}
ENTRY(name_of_socket) { (void)count; return own_name(env, a, getsockname); }
ENTRY(name_of_peer) { (void)count; return own_name(env, a, getpeername); }

/* What has become of the connection that the caller has begun. */
static ERL_NIF_TERM end_connecting(ErlNifEnv *env, struct Socket *s)
{
    int code = 0;
    socklen_t size = sizeof code;
    if (getsockopt(s->fd, SOL_SOCKET, SO_ERROR, &code, &size)) code = errno;
    drop_waiter(env, s, s->connector);
    s->connector = NULL;
    s->writing &= ~(unsigned)CONNECTING;
    if (!code) s->writing |= CONNECTED;
    return done(env, code);
}
ENTRY(connect_socket)
{
    struct Address to;
    if (!enif_is_ref(env, a[1])) return badarg(env);
    bool many = enif_is_list(env, a[2]) && interface_minor() >= 18;
    if (many && !have_sctp) return enif_raise_exception(env, name(env, "notsup"));
    OPEN(s);
    if (s->connector) return unlock(s, is_me(env, &s->connector->pid) ? end_connecting(env, s) : error(env, name(env, "already")));
    int code;
#ifdef HAVE_LINUX_SCTP
    if (many) {
        struct sockaddr *addresses = NULL;
        int n;
        ERL_NIF_TERM why = sctp_addresses(env, a[2], &addresses, &n, false);
        if (!addresses) return unlock(s, why);
        if (!sctp.connectx) {
            free(addresses);
            return unlock(s, enif_raise_exception(env, name(env, "notsup")));
        }
        sctp_assoc_t id = 0;
        code = sctp.connectx(s->fd, addresses, n, &id) ? errno : 0;
        free(addresses);
    } else
#endif
    {
        if (!read_address(env, a[2], &to)) return unlock(s, invalid(env, "sockaddr"));
        code = connect(s->fd, &to.at.any, to.size) ? errno : 0;
    }
    if (!code) {
        s->writing |= CONNECTED;
        return unlock(s, name(env, "ok"));
    }
    if (code != EINPROGRESS) return unlock(s, posix(env, code));
    s->connector = new_waiter(env, s, a[1]);
    s->writing |= CONNECTING;
    select_for(env, s, WRITES, s->connector);
    return unlock(s, name(env, "select"));
}
ENTRY(connected)
{
    OPEN(s);
    return unlock(s, s->connector && is_me(env, &s->connector->pid) ? end_connecting(env, s) : wrong_state(env));
}

ENTRY(accept_connection)
{
    ERL_NIF_TERM t;
    OPEN(s);
    if (!may_try(env, s, ACCEPTS, a[1], false, &t)) return unlock(s, t);
    s->accepted.tries++;
    int fd;
    do fd = accept(s->fd, NULL, NULL); while (fd < 0 && errno == EINTR);
    int code = errno;
    if (fd < 0 && (code == EAGAIN || code == EWOULDBLOCK)) {
        if (s->lines[ACCEPTS]) s->accepted.waits++;
        return unlock(s, wait_for(env, s, ACCEPTS, a[1]));
    }
    if (fd < 0) {
        s->accepted.fails++;
        fail_line(env, s, ACCEPTS, erl_errno_id(code));
        return unlock(s, posix(env, code));
    }
    s->accepted.packets++;
    struct Socket new = {
        .fd = fd, .domain = s->domain, .type = s->type, .protocol = s->protocol, .from = -1, .writing = CONNECTED, .debugs = s->debugs,
        .tells_overflow = s->tells_overflow, .registered = s->registered, .room = s->room, .control_room = s->control_room,
        .send_control_room = s->send_control_room, .most_reads = s->most_reads, .reads_said = s->reads_said,
    };
    t = new_socket(env, new);
    leave_line(env, s, ACCEPTS);
    return unlock(s, t);
}

/* ---- sending */

/* What the caller hears about `n` of `total` bytes, or about a failure. `more` says that these were not all. */
static ERL_NIF_TERM sent(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM reference, ssize_t n, size_t total, bool more)
{
    int code = errno;
    struct Count *c = &s->out;
    if (n < 0 && code != EAGAIN && code != EWOULDBLOCK) {
        c->fails++;
        fail_line(env, s, WRITES, erl_errno_id(code));
        return posix(env, code);
    }
    ERL_NIF_TERM written = enif_make_uint64(env, n < 0 ? 0 : (uint64_t)n);
    if (n >= 0) c->run += (uint64_t)n;
    if (n >= 0 && (size_t)n == total) {
        if (more) return pair(env, name(env, "iov"), written);
        /* As on the BEAM, what goes in parts only counts for the largest packet. */
        c->packets++, c->bytes += (uint64_t)n;
        if (c->run > c->most) c->most = c->run;
        c->run = 0;
        leave_line(env, s, WRITES);
        return name(env, "ok");
    }
    if (n >= 0 && s->type != SOCK_STREAM) {
        leave_line(env, s, WRITES);
        return ok(env, written);
    }
    c->waits++;
    ERL_NIF_TERM t = wait_for(env, s, WRITES, reference);
    return n > 0 && t == name(env, "select") ? pair(env, t, written) : t;
}
#define AGAIN(n, call) do n = call; while (n < 0 && errno == EINTR)

ENTRY(send_bytes)
{
    ErlNifBinary bytes;
    int flags;
    ssize_t n;
    ERL_NIF_TERM t;
    if (!enif_inspect_binary(env, a[1], &bytes) || !enif_is_ref(env, a[3])) return badarg(env);
    if (!read_int(env, a[2], &flags, &t)) return t;
    OPEN(s);
    if (!may_try(env, s, WRITES, a[3], false, &t)) return unlock(s, t);
    s->out.tries++;
    AGAIN(n, send(s->fd, bytes.data, bytes.size, flags));
    return unlock(s, sent(env, s, a[3], n, bytes.size, false));
}
ENTRY(send_bytes_to)
{
    ErlNifBinary bytes;
    struct Address to;
    int flags;
    ssize_t n;
    ERL_NIF_TERM t;
    if (!enif_inspect_binary(env, a[1], &bytes) || !enif_is_ref(env, a[4])) return badarg(env);
    if (!read_int(env, a[3], &flags, &t)) return t;
    OPEN(s);
    if (!read_address(env, a[2], &to)) return unlock(s, invalid(env, "sockaddr"));
    if (!may_try(env, s, WRITES, a[4], false, &t)) return unlock(s, t);
    s->out.tries++;
    AGAIN(n, sendto(s->fd, bytes.data, bytes.size, flags, &to.at.any, to.size));
    return unlock(s, sent(env, s, a[4], n, bytes.size, false));
}

static bool read_tos(ErlNifEnv *env, ERL_NIF_TERM t, int *to);

#if defined(__linux__) && defined(SO_TIMESTAMPNS) && defined(SCM_TIMESTAMPNS)
#define HAVE_TIMESTAMPNS
#endif

static const struct { int level; const char *name; int number; } control_types[] = {
    {SOL_SOCKET, "timestamp", SCM_TIMESTAMP}, {SOL_SOCKET, "rights", SCM_RIGHTS},
#if defined(__linux__) && defined(SCM_CREDENTIALS)
    {SOL_SOCKET, "credentials", SCM_CREDENTIALS},
#elif defined(SCM_CREDS)
    {SOL_SOCKET, "credentials", SCM_CREDS},
#endif
    {IPPROTO_IP, "tos", IP_TOS}, {IPPROTO_IP, "recvtos", IP_RECVTOS}, {IPPROTO_IP, "ttl", IP_TTL},
    {IPPROTO_IP, "recvttl", IP_RECVTTL}, {IPPROTO_IP, "pktinfo", IP_PKTINFO},
#ifdef __linux__
    {IPPROTO_IP, "origdstaddr", IP_ORIGDSTADDR},
    {IPPROTO_IPV6, "pktinfo", IPV6_PKTINFO}, {IPPROTO_IPV6, "hoplimit", IPV6_HOPLIMIT},
#endif
#ifdef IPV6_TCLASS
    {IPPROTO_IPV6, "tclass", IPV6_TCLASS},
#endif
#ifdef HAVE_TIMESTAMPNS
    /* Keep last. OTP 28 reports this control by number. */
    {SOL_SOCKET, "timestampns", SCM_TIMESTAMPNS},
#endif
};

static size_t control_type_count(void)
{
#ifdef HAVE_TIMESTAMPNS
    if (interface_minor() < 18) return COUNT(control_types) - 1;
#endif
    return COUNT(control_types);
}

/* A message that goes with the bytes: a map with `level`, `type`, and either `data` or `value`. */
static bool add_control(ErlNifEnv *env, ERL_NIF_TERM map, struct msghdr *m, size_t room)
{
    ERL_NIF_TERM t;
    ErlNifBinary bytes;
    int level, type = 0, number;
#ifdef HAVE_TIMESTAMPNS
    struct timespec at;
#endif
#ifdef HAVE_LINUX_SCTP
    struct sctp_sndrcvinfo snd;
#endif
    bool known = false;
    if (!enif_get_map_value(env, map, name(env, "level"), &t)) return false;
    if (t == name(env, "socket")) level = SOL_SOCKET;
    else if (!enif_get_int(env, t, &level)) return false;
    if (!enif_get_map_value(env, map, name(env, "type"), &t)) return false;
    for (size_t i = 0, count = control_type_count(); i < count && !known; i++)
        if (level == control_types[i].level && t == name(env, control_types[i].name)) known = true, type = (int)control_types[i].number;
#ifdef HAVE_LINUX_SCTP
    if (have_sctp && interface_minor() >= 18 && level == IPPROTO_SCTP && t == name(env, "sndrcv")) known = true, type = SCTP_SNDRCV;
#endif
    if (!known && !enif_get_int(env, t, &type)) return false;
    if (!enif_get_map_value(env, map, name(env, "data"), &t) || !enif_inspect_iolist_as_binary(env, t, &bytes)) {
        if (!known || !enif_get_map_value(env, map, name(env, "value"), &t)) return false;
#ifdef HAVE_LINUX_SCTP
        if (level == IPPROTO_SCTP && type == SCTP_SNDRCV) {
            memset(&snd, 0, sizeof snd);
            if (!read_sndrcv(env, t, &snd, true)) return false;
            bytes = (ErlNifBinary){.size = sizeof snd, .data = (unsigned char *)&snd};
        } else
#endif
#ifdef HAVE_TIMESTAMPNS
        if (level == SOL_SOCKET && type == SCM_TIMESTAMPNS) {
            ERL_NIF_TERM sec, nsec;
            int64_t seconds, nanos;
            if (!enif_is_map(env, t) || !enif_get_map_value(env, t, name(env, "sec"), &sec) || !enif_get_map_value(env, t, name(env, "nsec"), &nsec)
                || !enif_get_int64(env, sec, &seconds) || !enif_get_int64(env, nsec, &nanos)) return false;
            at = (struct timespec){.tv_sec = seconds, .tv_nsec = nanos};
            bytes = (ErlNifBinary){.size = sizeof at, .data = (unsigned char *)&at};
        } else
#endif
        {
            bool can = level == IPPROTO_IP ? type == IP_TOS ? read_tos(env, t, &number) : type == IP_TTL && enif_get_int(env, t, &number)
                                           : level == IPPROTO_IPV6
#ifdef __linux__
                                             && type != IPV6_PKTINFO /* Only raw data, not an integer value. */
#endif
                                             && enif_get_int(env, t, &number);
            if (!can) return false;
            bytes = (ErlNifBinary){.size = sizeof number, .data = (unsigned char *)&number};
        }
    }
    size_t space = CMSG_SPACE(bytes.size), used = m->msg_controllen;
    if (space > room - used) return false;
    struct cmsghdr *c = (struct cmsghdr *)((char *)m->msg_control + used);
    memset(c, 0, space);
    c->cmsg_level = level, c->cmsg_type = type;
    c->cmsg_len = CMSG_LEN(bytes.size);
    if (bytes.size) memcpy(CMSG_DATA(c), bytes.data, bytes.size);
    m->msg_controllen += space;
    return true;
}

/* A list of binaries, or the first of them. */
static bool read_pieces(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM t, struct msghdr *m, size_t *total, bool *more)
{
    ERL_NIF_TERM rest;
    ErlNifIOVec *pieces = NULL;
    if (!enif_inspect_iovec(env, MOST_PIECES, t, &rest, &pieces)) return false;
    *more = !enif_is_empty_list(env, rest);
    /* A datagram is one or none. */
    if (*more && s->type != SOCK_STREAM) return false;
    m->msg_iov = pieces->iov, m->msg_iovlen = pieces->iovcnt;
    *total = pieces->size;
    return true;
}

static ERL_NIF_TERM message_header(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM map, struct msghdr *m, struct Address *to)
{
    ERL_NIF_TERM t;
    if (enif_get_map_value(env, map, name(env, "addr"), &t)) {
        if (!read_address(env, t, to)) return invalid(env, "addr");
        m->msg_name = &to->at.any, m->msg_namelen = to->size;
    }
    if (enif_get_map_value(env, map, name(env, "ctrl"), &t)) {
        if (!(m->msg_control = malloc(s->send_control_room))) return posix(env, ENOMEM);
        for (ERL_NIF_TERM first; enif_get_list_cell(env, t, &first, &t);) {
            if (add_control(env, first, m, s->send_control_room)) continue;
            return invalid(env, "ctrl");
        }
    }
    return NOTHING;
}

ENTRY(send_message)
{
    int flags;
    ssize_t n;
    size_t total;
    ERL_NIF_TERM t;
    struct Address to;
    struct msghdr m = {0};
    bool more;
    if (!enif_is_map(env, a[1]) || !enif_is_ref(env, a[3])) return badarg(env);
    if (!read_int(env, a[2], &flags, &t)) return t;
    OPEN(s);
    if (!read_pieces(env, s, a[4], &m, &total, &more)) return unlock(s, invalid(env, "iov"));
    t = message_header(env, s, a[1], &m, &to);
    if (!t && may_try(env, s, WRITES, a[3], false, &t)) {
        s->out.tries++;
        AGAIN(n, sendmsg(s->fd, &m, flags));
        t = sent(env, s, a[3], n, total, more);
    }
    free(m.msg_control);
    return unlock(s, t);
}
#ifdef __linux__
/* Decode the entire batch before sending any datagram. Each header needs
 * its own address and control buffer until sendmmsg has returned. */
ENTRY(send_messages)
{
    int flags;
    unsigned n;
    ERL_NIF_TERM t, list = a[1];
    if (!enif_is_ref(env, a[3]) || !enif_get_list_length(env, list, &n)) return badarg(env);
    if (!read_int(env, a[2], &flags, &t)) return t;
    OPEN(s);
    if (!n) return unlock(s, name(env, "ok"));
    if (n > UIO_MAXIOV) return unlock(s, badarg(env));
    struct mmsghdr *msgs = calloc(n, sizeof *msgs);
    struct Address *to = calloc(n, sizeof *to);
    size_t *sizes = calloc(n, sizeof *sizes);
    if (!msgs || !to || !sizes) {
        t = posix(env, ENOMEM);
        goto out;
    }
    for (unsigned i = 0; i < n; i++) {
        ERL_NIF_TERM map, pieces;
        bool more;
        struct msghdr *m = &msgs[i].msg_hdr;
        if (!enif_get_list_cell(env, list, &map, &list) || !enif_get_map_value(env, map, name(env, "iov"), &pieces)
            || !read_pieces(env, s, pieces, m, &sizes[i], &more) || more) {
            t = badarg(env);
            goto out;
        }
        t = message_header(env, s, map, m, &to[i]);
        if (t) goto out;
    }
    if (!may_try(env, s, WRITES, a[3], false, &t)) goto out;
    int sent_count;
    s->out.tries++;
    AGAIN(sent_count, sendmmsg(s->fd, msgs, n, flags));
    if (sent_count < 0) t = sent(env, s, a[3], -1, 0, false);
    else {
        /* OTP counts one write attempt for the batch. Report only the
         * indices and byte counts of messages still needing work. */
        ERL_NIF_TERM rest = enif_make_list_from_array(env, NULL, 0);
        for (unsigned i = n; i-- > 0;) {
            unsigned written = msgs[i].msg_len;
            if (i >= (unsigned)sent_count || written < sizes[i])
                rest = enif_make_list_cell(env, pair(env, enif_make_uint(env, i), enif_make_uint(env, written)), rest);
        }
        leave_line(env, s, WRITES);
        t = enif_is_empty_list(env, rest) ? name(env, "ok") : ok(env, rest);
    }
out:
    if (msgs) for (unsigned i = 0; i < n; i++) free(msgs[i].msg_hdr.msg_control);
    free(sizes), free(to), free(msgs);
    return unlock(s, t);
}
#else
#define send_messages not_here
#endif

ENTRY(send_pieces)
{
    ssize_t n;
    size_t total;
    bool more;
    ERL_NIF_TERM t;
    struct msghdr m = {0};
    if (!enif_is_ref(env, a[2])) return badarg(env);
    OPEN(s);
    if (!read_pieces(env, s, a[1], &m, &total, &more)) return unlock(s, invalid(env, "iov"));
    if (!may_try(env, s, WRITES, a[2], false, &t)) return unlock(s, t);
    s->out.tries++;
    AGAIN(n, writev(s->fd, m.msg_iov, (int)m.msg_iovlen));
    return unlock(s, sent(env, s, a[2], n, total, more));
}

/* Sends of the file from `at` on, all of it if `size` is 0. */
static ERL_NIF_TERM send_file(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM reference, int64_t at, size_t size)
{
    struct Count *c = &s->sent_file;
    int64_t n = 0;
    int code;
    c->tries++;
    bool waits;
    off_t part;
    /* Until there is nothing more. */
    do {
        s->file_calls++;
#ifdef __APPLE__
        part = size ? (off_t)size - n : 0;
        code = sendfile(s->file, s->fd, at + n, &part, NULL, 0) ? errno : 0;
#else
        off_t from = at + n;
        part = sendfile(s->fd, s->file, &from, size ? size - (size_t)n : 0x7ffff000);
        code = part < 0 ? errno : 0;
        if (code) part = 0;
#endif
        waits = code == EAGAIN || code == EWOULDBLOCK || code == EINTR;
        /* If it fails, this may still be what was asked for. */
        if (!code || waits) n += part;
    } while (!code && part && (!size || (size_t)n < size));
    if (code && !waits) {
        c->fails++;
        stop_sending(s);
        fail_line(env, s, WRITES, erl_errno_id(code));
        return posix(env, code);
    }
    if (n) {
        c->packets++, c->bytes += (uint64_t)n;
        if ((uint64_t)n > c->most) c->most = (uint64_t)n;
        if ((uint64_t)n > s->file_most) s->file_most = (uint64_t)n;
    }
    ERL_NIF_TERM written = enif_make_int64(env, n);
    if (!waits) {
        stop_sending(s);
        leave_line(env, s, WRITES);
        return ok(env, written);
    }
    c->waits++;
    ERL_NIF_TERM t = wait_for(env, s, WRITES, reference);
    return n && t == name(env, "select") ? pair(env, t, written) : t;
}
static bool read_part(ErlNifEnv *env, const ERL_NIF_TERM a[], int64_t *at, size_t *size, ERL_NIF_TERM *why)
{
    int small;
    if (!enif_is_ref(env, a[1])) return *why = badarg(env), false;
    if (!enif_get_int64(env, a[2], at)) return *why = read_int(env, a[2], &small, why) ? NOTHING : *why, false;
    return read_size(env, a[3], size, why);
}
ENTRY(begin_file)
{
    int64_t at;
    size_t size;
    ERL_NIF_TERM t;
    if (!read_part(env, a, &at, &size, &t)) return t;
    if (!enif_is_ref(env, a[4])) return badarg(env);
    OPEN(s);
    if (!may_try(env, s, WRITES, a[1], false, &t)) return unlock(s, t);
    if (s->file >= 0) return unlock(s, wrong_state(env));
    int fd = file_behind(env, a[4]);
    /* Our own, for the caller may close it before all is sent. */
    if (fd < 0 || (s->file = dup(fd)) < 0) {
        s->sent_file.fails++;
        return unlock(s, error(env, fd == -2 ? invalid(env, "efile") : name(env, erl_errno_id(fd < 0 ? EINVAL : errno))));
    }
    return unlock(s, send_file(env, s, a[1], at, size));
}
ENTRY(continue_file)
{
    int64_t at;
    size_t size;
    ERL_NIF_TERM t;
    if (!read_part(env, a, &at, &size, &t)) return t;
    OPEN(s);
    if (s->file < 0) return unlock(s, wrong_state(env));
    if (!may_try(env, s, WRITES, a[1], false, &t)) return unlock(s, t);
    return unlock(s, send_file(env, s, a[1], at, size));
}
/* OTP lets another process close the file later. Here it is closed at once. */
ENTRY(forget_file)
{
    SOCKET(s);
    return unlock(s, error(env, invalid(env, "state")));
}

/* ---- receiving */

/* Who does not want to wait at all says `zero` instead of giving a reference. */
static bool read_reference(ErlNifEnv *env, ERL_NIF_TERM t, bool *polls) { return (*polls = t == name(env, "zero")) || enif_is_ref(env, t); }

static void count_read(struct Socket *s, size_t n, bool whole)
{
    struct Count *c = &s->in;
    c->bytes += n, c->run += n;
    if (!whole) return;
    c->packets++;
    if (c->run > c->most) c->most = c->run;
    c->run = 0;
}
/* A message, which has nothing to do with what came in pieces. */
static void count_message(struct Socket *s, size_t n)
{
    s->in.bytes += n, s->in.packets++;
    if (n > s->in.most) s->in.most = n;
}
/* What there is no answer for yet: nothing has come, or it has failed. */
static ERL_NIF_TERM not_received(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM reference, bool polls, ssize_t n)
{
    int code = errno;
    s->reads = 0;
    if (n < 0 && (code == EAGAIN || code == EWOULDBLOCK)) {
        if (!polls) return wait_for(env, s, READS, reference);
        leave_line(env, s, READS);
        return name(env, "timeout");
    }
    const char *why = n < 0 ? erl_errno_id(code) : "closed";
    s->in.fails++;
    fail_line(env, s, READS, why);
    return error(env, name(env, why));
}
/* All that was asked for is there. If the socket says so, the caller also hears at once when more comes. */
static ERL_NIF_TERM received(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM reference, bool polls, ERL_NIF_TERM t)
{
    s->reads = 0;
    if (s->reads_ahead && !polls) {
        ERL_NIF_TERM said = wait_for(env, s, READS, reference);
        return said == name(env, "select") ? pair(env, name(env, "select_read"), t) : said;
    }
    leave_line(env, s, READS);
    return ok(env, t);
}
static bool new_room(ErlNifEnv *env, struct Socket *s, size_t size, ErlNifBinary *to, ERL_NIF_TERM *why)
{
    if (enif_alloc_binary(size, to)) return true;
    return *why = unlock(s, posix(env, ENOMEM)), false;
}
static ERL_NIF_TERM filled(ErlNifEnv *env, ErlNifBinary *bytes, size_t n)
{
    if (n < bytes->size) enif_realloc_binary(bytes, n);
    return enif_make_binary(env, bytes);
}

ENTRY(receive)
{
    size_t size;
    int flags;
    bool polls;
    ERL_NIF_TERM t;
    ErlNifBinary bytes;
    if (!read_reference(env, a[3], &polls)) return badarg(env);
    if (!read_size(env, a[1], &size, &t) || !read_int(env, a[2], &flags, &t)) return t;
    OPEN(s);
    if (!may_try(env, s, READS, a[3], polls, &t)) return unlock(s, t);
    if (!new_room(env, s, size ? size : s->room, &bytes, &t)) return t;
    ssize_t n;
    s->in.tries++;
    AGAIN(n, recv(s->fd, bytes.data, bytes.size, flags));
    if (n < 0 || (n == 0 && s->type == SOCK_STREAM)) {
        t = not_received(env, s, a[3], polls, n);
        enif_release_binary(&bytes);
        return unlock(s, t);
    }
    bool full = (size_t)n == bytes.size;
    if (full && !size && s->type == SOCK_STREAM) {
        count_read(s, (size_t)n, false);
        if (++s->reads < s->most_reads) return stay_first(env, s, READS, a[3]), unlock(s, pair(env, name(env, "more"), enif_make_binary(env, &bytes)));
        /* It counts twice, as on the BEAM. */
    }
    s->reads = 0;
    t = filled(env, &bytes, (size_t)n);
    if (full || !size || s->type != SOCK_STREAM) {
        count_read(s, (size_t)n, true);
        return unlock(s, received(env, s, a[3], polls, t));
    }
    /* Only a part of what was asked for. */
    if (polls) {
        count_read(s, (size_t)n, true);
        leave_line(env, s, READS);
        return unlock(s, pair(env, name(env, "timeout"), t));
    }
    s->in.bytes += (size_t)n;
    if (s->in.run + (uint64_t)n > s->in.most) s->in.most = s->in.run + (uint64_t)n;
    ERL_NIF_TERM said = wait_for(env, s, READS, a[3]);
    return unlock(s, said == name(env, "select") ? pair(env, said, t) : said);
}
ENTRY(receive_from)
{
    size_t size;
    int flags;
    bool polls;
    ERL_NIF_TERM t;
    ErlNifBinary bytes;
    struct Address from = {.size = sizeof from.at};
    if (!read_reference(env, a[3], &polls)) return badarg(env);
    if (!read_size(env, a[1], &size, &t) || !read_int(env, a[2], &flags, &t)) return t;
    OPEN(s);
    if (!may_try(env, s, READS, a[3], polls, &t)) return unlock(s, t);
    if (!new_room(env, s, size ? size : s->room, &bytes, &t)) return t;
    ssize_t n;
    s->in.tries++;
    AGAIN(n, recvfrom(s->fd, bytes.data, bytes.size, flags, &from.at.any, &from.size));
    if (n < 0 || (n == 0 && s->type == SOCK_STREAM)) {
        t = not_received(env, s, a[3], polls, n);
        enif_release_binary(&bytes);
        return unlock(s, t);
    }
    count_message(s, (size_t)n);
    t = pair(env, write_address(env, &from.at.any, from.size), filled(env, &bytes, (size_t)n));
    return unlock(s, received(env, s, a[3], polls, t));
}

static ERL_NIF_TERM write_tos(ErlNifEnv *env, int n);

#ifdef __linux__
/* Only used for received messages. Adding to control_types would also
 * accept new sendmsg inputs. */
static const char *ip_control_name(int level, int type)
{
    if (level == IPPROTO_IP) {
        if (type == IP_RECVERR) return "recverr";
    } else if (level == IPPROTO_IPV6) {
        if (type == IPV6_RECVERR) return "recverr";
        if (type == IPV6_FLOWINFO) return "flowinfo";
    }
    return NULL;
}

/* OTP needs the port and address, but not the trailing IPv4 padding.
 * Never read a family from a truncated payload that lacks one. */
static ERL_NIF_TERM control_address(ErlNifEnv *env, const void *data, size_t size)
{
    if (size < sizeof(sa_family_t)) return make_bytes(env, data, size);
    const struct sockaddr *a = data;
    if (a->sa_family == AF_INET && size >= offsetof(struct sockaddr_in, sin_addr) + sizeof(struct in_addr)
        && size < sizeof(struct sockaddr_in)) {
        struct sockaddr_in v4 = {0};
        memcpy(&v4, data, size);
        return write_address(env, (const struct sockaddr *)&v4, sizeof v4);
    }
    return write_address(env, a, size);
}

static ERL_NIF_TERM extended_error(ErlNifEnv *env, const unsigned char *data, size_t size)
{
    struct sock_extended_err e;
    memcpy(&e, data, sizeof e);
    const char *origin = NULL, *type = NULL, *code = NULL;
    switch (e.ee_origin) {
    case SO_EE_ORIGIN_NONE: origin = "none"; break;
    case SO_EE_ORIGIN_LOCAL: origin = "local"; break;
    case SO_EE_ORIGIN_ICMP:
        origin = "icmp";
        if (e.ee_type == ICMP_TIME_EXCEEDED) type = "time_exceeded";
        if (e.ee_type == ICMP_DEST_UNREACH) {
            type = "dest_unreach";
            switch (e.ee_code) {
            case ICMP_NET_UNREACH: code = "net_unreach"; break;
            case ICMP_HOST_UNREACH: code = "host_unreach"; break;
            case ICMP_PORT_UNREACH: code = "port_unreach"; break;
            case ICMP_FRAG_NEEDED: code = "frag_needed"; break;
            case ICMP_NET_UNKNOWN: code = "net_unknown"; break;
            case ICMP_HOST_UNKNOWN: code = "host_unknown"; break;
            }
        }
        break;
    case SO_EE_ORIGIN_ICMP6:
        origin = "icmp6";
        if (e.ee_type == ICMP6_TIME_EXCEEDED) type = "time_exceeded";
        if (e.ee_type == ICMP6_PACKET_TOO_BIG) type = "pkt_toobig";
        if (e.ee_type == ICMP6_DST_UNREACH) {
            static const char *const reasons[] = {
                "noroute", "adm_prohibited", "not_neighbour", "addr_unreach", "port_unreach", "policy_fail", "reject_route",
            };
            type = "dest_unreach";
            if (e.ee_code < COUNT(reasons)) code = reasons[e.ee_code];
        }
        break;
    }
    ERL_NIF_TERM values[] = {
        name(env, erl_errno_id(e.ee_errno)), origin ? name(env, origin) : enif_make_uint(env, e.ee_origin),
        type ? name(env, type) : enif_make_uint(env, e.ee_type), code ? name(env, code) : enif_make_uint(env, e.ee_code),
        enif_make_uint(env, e.ee_info), enif_make_uint(env, e.ee_data), NOTHING,
    };
    data += sizeof e;
    size -= sizeof e;
    if (size) values[6] = control_address(env, data, size);
    return make_map(env, ((const char *const[]){"error", "origin", "type", "code", "info", "data", "offender"}), values, size ? 7 : 6);
}
#endif

/* What a message says besides its bytes, if we know how to read it. */
static bool control_value(ErlNifEnv *env, const struct cmsghdr *c, const void *data, size_t size, ERL_NIF_TERM *to)
{
    int number = 0;
    if (size == 1) number = *(const unsigned char *)data;
    else if (size >= sizeof number) memcpy(&number, data, sizeof number);
    if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_TIMESTAMP && size >= sizeof(struct timeval)) {
        struct timeval at;
        memcpy(&at, data, sizeof at);
        return *to = MAP(env, ((const char *const[]){"sec", "usec"}), ((ERL_NIF_TERM[]){enif_make_int64(env, at.tv_sec), enif_make_int64(env, at.tv_usec)})), true;
    }
#ifdef HAVE_TIMESTAMPNS
    if (interface_minor() >= 18 && c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_TIMESTAMPNS && size >= sizeof(struct timespec)) {
        struct timespec at;
        memcpy(&at, data, sizeof at);
        return *to = MAP(env, ((const char *const[]){"sec", "nsec"}), ((ERL_NIF_TERM[]){enif_make_int64(env, at.tv_sec), enif_make_int64(env, at.tv_nsec)})), true;
    }
#endif
#ifdef __linux__
    /* IP_PKTOPTIONS may end part way through a TTL or TOS. */
    if (c->cmsg_level == IPPROTO_IP && c->cmsg_type == IP_TTL && size < sizeof number) return false;
    if (c->cmsg_level == IPPROTO_IP && c->cmsg_type == IP_TOS && size < sizeof number) {
        if (!size) return false;
        number = *(const unsigned char *)data;
    }
    if (c->cmsg_level == IPPROTO_IP && c->cmsg_type == IP_ORIGDSTADDR && size >= sizeof(sa_family_t))
        return *to = control_address(env, data, size), true;
    if (((c->cmsg_level == IPPROTO_IP && c->cmsg_type == IP_RECVERR)
         || (c->cmsg_level == IPPROTO_IPV6 && c->cmsg_type == IPV6_RECVERR)) && size >= sizeof(struct sock_extended_err))
        return *to = extended_error(env, data, size), true;
    if (c->cmsg_level == IPPROTO_IPV6) {
        if ((c->cmsg_type == IPV6_HOPLIMIT || c->cmsg_type == IPV6_FLOWINFO) && size >= sizeof number)
            return *to = enif_make_int(env, number), true;
        if (c->cmsg_type == IPV6_PKTINFO && size >= sizeof(struct in6_pktinfo)) {
            struct in6_pktinfo i;
            memcpy(&i, data, sizeof i);
            ERL_NIF_TERM values[] = {write_v6(env, &i.ipi6_addr), enif_make_uint(env, i.ipi6_ifindex)};
            return *to = MAP(env, ((const char *const[]){"addr", "ifindex"}), values), true;
        }
    }
#endif
    if (c->cmsg_level == IPPROTO_IP && (c->cmsg_type == IP_TOS || c->cmsg_type == IP_RECVTOS)) return *to = write_tos(env, number), true;
    if (c->cmsg_level == IPPROTO_IP && (c->cmsg_type == IP_TTL || c->cmsg_type == IP_RECVTTL)) return *to = enif_make_int(env, number), true;
    if (c->cmsg_level == IPPROTO_IP && c->cmsg_type == IP_PKTINFO && size >= sizeof(struct in_pktinfo)) {
        struct in_pktinfo i;
        memcpy(&i, data, sizeof i);
        ERL_NIF_TERM values[] = {enif_make_uint(env, (unsigned)i.ipi_ifindex), write_v4(env, &i.ipi_spec_dst), write_v4(env, &i.ipi_addr)};
        return *to = MAP(env, ((const char *const[]){"ifindex", "spec_dst", "addr"}), values), true;
    }
#ifdef IPV6_TCLASS
    if (c->cmsg_level == IPPROTO_IPV6 && c->cmsg_type == IPV6_TCLASS) return *to = enif_make_int(env, number), true;
#endif
    return false;
}
static ERL_NIF_TERM read_controls(ErlNifEnv *env, struct msghdr *m)
{
    ERL_NIF_TERM all[64];
    unsigned n = 0;
    const char *end = (const char *)m->msg_control + m->msg_controllen;
    for (struct cmsghdr *c = CMSG_FIRSTHDR(m); c && n < 64; c = CMSG_NXTHDR(m, c)) {
        const unsigned char *data = CMSG_DATA(c);
        /* It may have been cut off. */
        if (c->cmsg_len < CMSG_LEN(0) || (const char *)c + c->cmsg_len > end) break;
        size_t size = c->cmsg_len - CMSG_LEN(0);
        ERL_NIF_TERM values[4] = {c->cmsg_level == SOL_SOCKET ? name(env, "socket") : enif_make_int(env, c->cmsg_level), enif_make_int(env, c->cmsg_type), make_bytes(env, data, size)};
        for (size_t i = 0, count = control_type_count(); i < count; i++) if (control_types[i].level == c->cmsg_level && control_types[i].number == c->cmsg_type) values[1] = name(env, control_types[i].name);
#ifdef __linux__
        const char *ip_type = ip_control_name(c->cmsg_level, c->cmsg_type);
        if (ip_type) values[1] = name(env, ip_type);
#endif
#ifdef HAVE_LINUX_SCTP
        if (have_sctp && interface_minor() >= 18 && c->cmsg_level == IPPROTO_SCTP && c->cmsg_type == SCTP_SNDRCV) {
            values[1] = name(env, "sndrcv");
            if (size >= sizeof(struct sctp_sndrcvinfo)) {
                struct sctp_sndrcvinfo info;
                memcpy(&info, data, sizeof info);
                values[3] = write_sndrcv(env, &info, true);
                all[n++] = MAP(env, ((const char *const[]){"level", "type", "data", "value"}), values);
                continue;
            }
        }
#endif
        all[n++] = make_map(env, ((const char *const[]){"level", "type", "data", "value"}), values, control_value(env, c, data, size, &values[3]) ? 4 : 3);
    }
    return enif_make_list_from_array(env, all, n);
}

/* In the order in which OTP lists them. */
static struct Flag message_flags[] = {
#ifdef MSG_CMSG_CLOEXEC
    {"cmsg_cloexec", MSG_CMSG_CLOEXEC},
#else
    {"cmsg_cloexec", 0},
#endif
#ifdef MSG_CONFIRM
    {"confirm", MSG_CONFIRM},
#else
    {"confirm", 0},
#endif
    {"ctrunc", MSG_CTRUNC}, {"dontroute", MSG_DONTROUTE}, {"eor", MSG_EOR},
#ifdef MSG_ERRQUEUE
    {"errqueue", MSG_ERRQUEUE},
#else
    {"errqueue", 0},
#endif
#ifdef MSG_MORE
    {"more", MSG_MORE},
#else
    {"more", 0},
#endif
    {"nosignal", MSG_NOSIGNAL}, {"notification", 0}, {"oob", MSG_OOB}, {"peek", MSG_PEEK}, {"trunc", MSG_TRUNC},
};
static size_t message_flag_count = COUNT(message_flags);
/* OTP 28 does not know this one. */
static void forget_notification(void)
{
    size_t i = 0;
    while (i < message_flag_count && strcmp(message_flags[i].name, "notification")) i++;
    if (i == message_flag_count) return;
    memmove(&message_flags[i], &message_flags[i + 1], (message_flag_count - i - 1) * sizeof *message_flags);
    message_flag_count--;
}

/* On Linux MSG_MORE and MSG_NOTIFICATION share a bit. Only the latter
 * describes a received SCTP event on OTP 29. */
static ERL_NIF_TERM received_flags(ErlNifEnv *env, int flags, bool notification)
{
#ifdef HAVE_LINUX_SCTP
    if (have_sctp && interface_minor() >= 18 && (flags & MSG_NOTIFICATION)) {
        struct Flag table[COUNT(message_flags)];
        memcpy(table, message_flags, sizeof table);
        for (size_t i = 0; i < message_flag_count; i++)
            if (!strcmp(table[i].name, notification ? "more" : "notification")) table[i].number = 0;
        return write_flags(env, table, message_flag_count, flags, true);
    }
#else
    (void)notification;
#endif
    return write_flags(env, message_flags, message_flag_count, flags, true);
}

static ERL_NIF_TERM message_term(ErlNifEnv *env, struct Socket *s, struct msghdr *m, ErlNifBinary *bytes, size_t n)
{
    count_message(s, n);
    ERL_NIF_TERM content = NOTHING;
    bool notification = false;
#ifdef HAVE_LINUX_SCTP
    notification = have_sctp && interface_minor() >= 18 && s->protocol == IPPROTO_SCTP && (m->msg_flags & MSG_NOTIFICATION);
    if (notification) content = sctp_notification_map(env, bytes->data, n < bytes->size ? n : bytes->size);
#endif
    const char *key = content ? "notification" : "iov";
    if (content) enif_release_binary(bytes);
    else {
        ERL_NIF_TERM piece_term = filled(env, bytes, n);
        content = enif_make_list_from_array(env, &piece_term, 1);
    }
    ERL_NIF_TERM values[4] = {
        received_flags(env, m->msg_flags, notification), content, read_controls(env, m),
        m->msg_namelen ? write_address(env, m->msg_name, m->msg_namelen) : NOTHING,
    };
    return make_map(env, ((const char *const[]){"flags", key, "ctrl", "addr"}), values, m->msg_namelen ? 4 : 3);
}

ENTRY(receive_message)
{
    size_t size, control_size;
    int flags;
    bool polls;
    ERL_NIF_TERM t;
    ErlNifBinary bytes;
    struct Address from;
    if (!read_reference(env, a[4], &polls)) return badarg(env);
    if (!read_size(env, a[1], &size, &t) || !read_size(env, a[2], &control_size, &t) || !read_int(env, a[3], &flags, &t)) return t;
    OPEN(s);
    if (!may_try(env, s, READS, a[4], polls, &t)) return unlock(s, t);
    if (!control_size) control_size = s->control_room;
    if (!new_room(env, s, size ? size : s->room, &bytes, &t)) return t;
    void *control = malloc(control_size);
    if (!control) return enif_release_binary(&bytes), unlock(s, posix(env, ENOMEM));
    struct iovec piece = {.iov_base = bytes.data, .iov_len = bytes.size};
    struct msghdr m = {.msg_name = &from.at, .msg_namelen = sizeof from.at, .msg_iov = &piece, .msg_iovlen = 1, .msg_control = control, .msg_controllen = control_size};
    ssize_t n;
    s->in.tries++;
    AGAIN(n, recvmsg(s->fd, &m, flags));
    if (n < 0 || (n == 0 && s->type == SOCK_STREAM)) {
        t = not_received(env, s, a[4], polls, n);
        enif_release_binary(&bytes);
    } else {
        t = received(env, s, a[4], polls, message_term(env, s, &m, &bytes, (size_t)n));
    }
    free(control);
    return unlock(s, t);
}

/* Several messages at once, which only Linux can. OTP looks at the first argument all the same. */
ENTRY(receive_messages)
{
    int n;
    ERL_NIF_TERM why;
    (void)count;
    if (!read_int(env, a[1], &n, &why)) return why;
    if (n < 1) return out_of_range(env, a[1]);
#ifdef __linux__
    bool polls;
    size_t size, control_size;
    int flags;
    if (!read_reference(env, a[5], &polls)) return badarg(env);
    if (!read_size(env, a[2], &size, &why) || !read_size(env, a[3], &control_size, &why) || !read_int(env, a[4], &flags, &why)) return why;
    OPEN(s);
    if (!may_try(env, s, READS, a[5], polls, &why)) return unlock(s, why);
    if (!size) size = s->room;
    if (!control_size) control_size = s->control_room;
    if (n > UIO_MAXIOV) n = UIO_MAXIOV;
    struct mmsghdr *msgs = calloc(n, sizeof *msgs);
    struct Buffer {
        struct Address from;
        struct iovec piece;
        ErlNifBinary bytes;
    } *buffers = calloc(n, sizeof *buffers);
    int allocated = 0, got = 0;
    if (!msgs || !buffers) goto no_memory;
    for (int i = 0; i < n; i++) {
        struct Buffer *b = &buffers[i];
        if (!enif_alloc_binary(size, &b->bytes)) goto no_memory;
        allocated++;
        b->piece = (struct iovec){.iov_base = b->bytes.data, .iov_len = size};
        msgs[i].msg_hdr = (struct msghdr){
            .msg_name = &b->from.at, .msg_namelen = sizeof b->from.at, .msg_iov = &b->piece, .msg_iovlen = 1,
            .msg_control = malloc(control_size), .msg_controllen = control_size,
        };
        if (!msgs[i].msg_hdr.msg_control) goto no_memory;
    }
    s->in.tries++;
    AGAIN(got, recvmmsg(s->fd, msgs, (unsigned)n, flags, NULL));
    if (got <= 0) {
        why = not_received(env, s, a[5], polls, got);
        got = 0;
    } else {
        ERL_NIF_TERM list = enif_make_list_from_array(env, NULL, 0);
        for (int i = got; i-- > 0;) {
            ERL_NIF_TERM msg = message_term(env, s, &msgs[i].msg_hdr, &buffers[i].bytes, msgs[i].msg_len);
            list = enif_make_list_cell(env, msg, list);
        }
        why = received(env, s, a[5], polls, list);
    }
    goto out;
no_memory:
    why = posix(env, ENOMEM);
out:
    for (int i = 0; i < allocated; i++) {
        if (i >= got) enif_release_binary(&buffers[i].bytes);
        free(msgs[i].msg_hdr.msg_control);
    }
    free(buffers), free(msgs);
    return unlock(s, why);
#else
    return enif_raise_exception(env, name(env, "notsup"));
#endif
}

/* What needs a protocol or a system that we do not have. */
#if !defined(__linux__) || !defined(HAVE_LINUX_SCTP)
ENTRY(not_here) { return (void)a, (void)count, enif_raise_exception(env, name(env, "notsup")); }
#endif

/* ---- giving up */

static bool is_mine(ErlNifEnv *env, const struct Waiter *w, ERL_NIF_TERM reference) { return is_me(env, &w->pid) && enif_is_identical(reference, w->reference); }
/* `ok`, or that the message has already been sent. */
static ERL_NIF_TERM call_off(ErlNifEnv *env, struct Socket *s, enum Way way)
{
    int said = enif_select(env, s->fd, ERL_NIF_SELECT_CANCEL | (way == WRITES ? ERL_NIF_SELECT_WRITE : ERL_NIF_SELECT_READ), s, NULL, name(env, "undefined"));
    return name(env, said & (way == WRITES ? ERL_NIF_SELECT_WRITE_CANCELLED : ERL_NIF_SELECT_READ_CANCELLED) ? "ok" : "select_sent");
}
ENTRY(cancel)
{
    static const struct { const char *name; enum Way way; } names[] = {
        {"connect", WRITES}, {"accept", ACCEPTS}, {"recv", READS}, {"recvfrom", READS}, {"recvmsg", READS}, {"send", WRITES}, {"sendto", WRITES},
        {"sendmsg", WRITES}, {"sendv", WRITES}, {"sendfile", WRITES}, {"sendmmsg", WRITES}, {"recvmmsg", READS},
    };
    size_t i = 0;
    while (i < COUNT(names) && a[1] != name(env, names[i].name)) i++;
    if (i == COUNT(names) || (i >= COUNT(names) - 2 && interface_minor() < 18)) return badarg(env);
    enum Way way = names[i].way;
    OPEN(s);
    if (i == 0) {
        if (!s->connector || !is_mine(env, s->connector, a[2])) return unlock(s, error(env, name(env, "not_found")));
        drop_waiter(env, s, s->connector);
        s->connector = NULL;
        s->writing &= ~(unsigned)CONNECTING;
        return unlock(s, call_off(env, s, WRITES));
    }
    struct Waiter **at = &s->lines[way];
    while (*at && !is_mine(env, *at, a[2])) at = &(*at)->next;
    struct Waiter *w = *at;
    if (!w) return unlock(s, name(env, "not_found"));
    bool first = w == s->lines[way];
    *at = w->next;
    drop_waiter(env, s, w);
    if (!first) return unlock(s, name(env, "ok"));
    ERL_NIF_TERM said = call_off(env, s, way);
    if (way == WRITES) stop_sending(s);
    next_turn(env, s, way);
    return unlock(s, said);
}

/* ---- the kind of service, which OTP 29 sees as three things at once and OTP 28 only as one */

static const struct Flag services[] = {{"lowdelay", 16}, {"throughput", 8}, {"reliability", 4}, {"mincost", 2}};
static const struct Flag code_points[] = {
    {"cs0", 0}, {"le", 1}, {"cs1", 8}, {"af11", 10}, {"af12", 12}, {"af13", 14}, {"cs2", 16}, {"af21", 18}, {"af22", 20}, {"af23", 22}, {"cs3", 24},
    {"af31", 26}, {"af32", 28}, {"af33", 30}, {"cs4", 32}, {"af41", 34}, {"af42", 36}, {"af43", 38}, {"cs5", 40}, {"voice_admit", 44}, {"nqb", 45},
    {"ef", 46}, {"cs6", 48}, {"cs7", 56},
};
static const char *const precedences[] = {"routine", "priority", "immediate", "flash", "flashoverride", "critic", "internetcontrol", "netcontrol"};

static bool named(ErlNifEnv *env, ERL_NIF_TERM t, const struct Flag *all, size_t n, int by, int *to)
{
    for (size_t i = 0; i < n; i++) if (t == name(env, all[i].name)) return *to = (int)all[i].number * by, true;
    return false;
}
static bool read_tos(ErlNifEnv *env, ERL_NIF_TERM t, int *to)
{
    if (enif_get_int(env, t, to) || named(env, t, services, COUNT(services), 1, to)) return true;
    if (interface_minor() < 18) return false;
    if (named(env, t, code_points, COUNT(code_points), 4, to)) return true;
    ERL_NIF_TERM service, precedence;
    int low, high = -1;
    if (!enif_is_map(env, t) || !enif_get_map_value(env, t, name(env, "tos"), &service) || !enif_get_map_value(env, t, name(env, "precedence"), &precedence)) return false;
    if (service == name(env, "default")) low = 0;
    else if (enif_get_int(env, service, &low)) low = (low & 15) << 1;
    else if (!named(env, service, services, COUNT(services), 1, &low)) return false;
    /* All names of the precedence come out as 0 in OTP 29. */
    for (size_t i = 0; i < COUNT(precedences); i++) if (precedence == name(env, precedences[i])) high = 0;
    if (high < 0 && !enif_get_int(env, precedence, &high)) return false;
    return *to = low | (high & 7) << 5, true;
}
static ERL_NIF_TERM write_tos(ErlNifEnv *env, int n)
{
    int service = n & 0x1e, point = n >> 2;
    ERL_NIF_TERM known = NOTHING;
    for (size_t i = 0; i < COUNT(services); i++) if (services[i].number == service) known = name(env, services[i].name);
    if (interface_minor() < 18) return known ? known : enif_make_int(env, n);
    ERL_NIF_TERM both[] = {known ? known : service ? enif_make_int(env, service >> 1) : name(env, "default"), n >> 5 ? enif_make_int(env, n >> 5) : name(env, "routine")};
    ERL_NIF_TERM values[] = {enif_make_int(env, n), MAP(env, ((const char *const[]){"tos", "precedence"}), both), enif_make_int(env, point)};
    for (size_t i = 0; i < COUNT(code_points); i++) if (code_points[i].number == point) values[2] = name(env, code_points[i].name);
    return MAP(env, ((const char *const[]){"native", "tos", "dscp"}), values);
}

/* ---- options */

enum Kind { NONE, YES_NO, NUMBER, UNSIGNED_NUMBER, TYPE, FAMILY, PROTOCOL, CONGESTION, LINGER, DEVICE, INTERFACE, GROUP, SOURCE, HOPS, SERVICE, GROUP6, FILTER, READ_NUMBER, PACKET_OPTIONS, DISCOVERY, INT_FLAG, INT_VALUE, SET_FAMILY };
struct Option { int level; const char *name; int number; enum Kind kind; };

#ifdef __APPLE__
#ifndef SO_BINDTODEVICE
#define SO_BINDTODEVICE 0x1134
#endif
#define ONLY_THERE(number) number
#else
/* What only the BSDs have. */
#define ONLY_THERE(number) -1
#endif
#define UNKNOWN -1, NONE
#ifdef __linux__
#define LINUX_OPTION(number, kind) number, kind
#else
#define LINUX_OPTION(number, kind) UNKNOWN
#endif

/* Those that OTP knows, in its order. Some of them it does not offer on this system, even where the system has them. */
static const struct Option options[] = {
    {IPPROTO_IP, "add_membership", IP_ADD_MEMBERSHIP, GROUP}, {IPPROTO_IP, "add_source_membership", IP_ADD_SOURCE_MEMBERSHIP, SOURCE},
    {IPPROTO_IP, "block_source", IP_BLOCK_SOURCE, SOURCE}, {IPPROTO_IP, "dontfrag", UNKNOWN}, {IPPROTO_IP, "drop_membership", IP_DROP_MEMBERSHIP, GROUP},
    {IPPROTO_IP, "drop_source_membership", IP_DROP_SOURCE_MEMBERSHIP, SOURCE},
    {IPPROTO_IP, "freebind", LINUX_OPTION(IP_FREEBIND, YES_NO)}, {IPPROTO_IP, "hdrincl", IP_HDRINCL, YES_NO},
    {IPPROTO_IP, "minttl", LINUX_OPTION(IP_MINTTL, NUMBER)}, {IPPROTO_IP, "msfilter", LINUX_OPTION(IP_MSFILTER, FILTER)},
    {IPPROTO_IP, "mtu", LINUX_OPTION(IP_MTU, READ_NUMBER)}, {IPPROTO_IP, "mtu_discover", LINUX_OPTION(IP_MTU_DISCOVER, DISCOVERY)},
    {IPPROTO_IP, "multicast_all", LINUX_OPTION(IP_MULTICAST_ALL, YES_NO)},
    {IPPROTO_IP, "multicast_if", IP_MULTICAST_IF, INTERFACE}, {IPPROTO_IP, "multicast_loop", IP_MULTICAST_LOOP, YES_NO},
    {IPPROTO_IP, "multicast_ttl", IP_MULTICAST_TTL, NUMBER}, {IPPROTO_IP, "nodefrag", LINUX_OPTION(IP_NODEFRAG, INT_FLAG)},
    {IPPROTO_IP, "options", UNKNOWN}, {IPPROTO_IP, "pktinfo", IP_PKTINFO, YES_NO},
    {IPPROTO_IP, "pktoptions", LINUX_OPTION(IP_PKTOPTIONS, PACKET_OPTIONS)},
    {IPPROTO_IP, "recvdstaddr", ONLY_THERE(IP_RECVDSTADDR), YES_NO}, {IPPROTO_IP, "recverr", LINUX_OPTION(IP_RECVERR, YES_NO)},
    {IPPROTO_IP, "recvif", ONLY_THERE(IP_RECVIF), YES_NO}, {IPPROTO_IP, "recvopts", IP_RECVOPTS, YES_NO},
    {IPPROTO_IP, "recvorigdstaddr", LINUX_OPTION(IP_RECVORIGDSTADDR, YES_NO)},
    {IPPROTO_IP, "recvtos", IP_RECVTOS, YES_NO}, {IPPROTO_IP, "recvttl", IP_RECVTTL, YES_NO}, {IPPROTO_IP, "retopts", IP_RETOPTS, YES_NO},
    {IPPROTO_IP, "router_alert", LINUX_OPTION(IP_ROUTER_ALERT, INT_VALUE)}, {IPPROTO_IP, "sendsrcaddr", UNKNOWN},
    {IPPROTO_IP, "tos", IP_TOS, SERVICE}, {IPPROTO_IP, "transparent", LINUX_OPTION(IP_TRANSPARENT, INT_FLAG)},
    {IPPROTO_IP, "ttl", IP_TTL, NUMBER}, {IPPROTO_IP, "unblock_source", IP_UNBLOCK_SOURCE, SOURCE},

    {IPPROTO_IPV6, "add_membership", LINUX_OPTION(IPV6_ADD_MEMBERSHIP, GROUP6)},
    {IPPROTO_IPV6, "addrform", LINUX_OPTION(IPV6_ADDRFORM, SET_FAMILY)}, {IPPROTO_IPV6, "auth_level", UNKNOWN}, {IPPROTO_IPV6, "authhdr", LINUX_OPTION(IPV6_AUTHHDR, INT_FLAG)},
    {IPPROTO_IPV6, "checksum", UNKNOWN}, {IPPROTO_IPV6, "drop_membership", LINUX_OPTION(IPV6_DROP_MEMBERSHIP, GROUP6)},
    {IPPROTO_IPV6, "dstopts", LINUX_OPTION(IPV6_DSTOPTS, INT_FLAG)}, {IPPROTO_IPV6, "esp_network_level", UNKNOWN},
    {IPPROTO_IPV6, "esp_trans_level", UNKNOWN}, {IPPROTO_IPV6, "faith", UNKNOWN},
    {IPPROTO_IPV6, "flowinfo", LINUX_OPTION(IPV6_FLOWINFO, YES_NO)}, {IPPROTO_IPV6, "hoplimit", LINUX_OPTION(IPV6_HOPLIMIT, INT_FLAG)},
    {IPPROTO_IPV6, "hopopts", LINUX_OPTION(IPV6_HOPOPTS, INT_FLAG)}, {IPPROTO_IPV6, "ipcomp_level", UNKNOWN},
    {IPPROTO_IPV6, "join_group", UNKNOWN}, {IPPROTO_IPV6, "leave_group", UNKNOWN},
    {IPPROTO_IPV6, "mtu", LINUX_OPTION(IPV6_MTU, NUMBER)}, {IPPROTO_IPV6, "mtu_discover", LINUX_OPTION(IPV6_MTU_DISCOVER, DISCOVERY)},
    {IPPROTO_IPV6, "multicast_hops", IPV6_MULTICAST_HOPS, HOPS},
    {IPPROTO_IPV6, "multicast_if", IPV6_MULTICAST_IF, NUMBER}, {IPPROTO_IPV6, "multicast_loop", IPV6_MULTICAST_LOOP, YES_NO}, {IPPROTO_IPV6, "pktoptions", UNKNOWN},
    {IPPROTO_IPV6, "portrange", UNKNOWN}, {IPPROTO_IPV6, "recverr", LINUX_OPTION(IPV6_RECVERR, YES_NO)},
    {IPPROTO_IPV6, "recvhoplimit", LINUX_OPTION(IPV6_RECVHOPLIMIT, YES_NO)}, {IPPROTO_IPV6, "recvpktinfo", LINUX_OPTION(IPV6_RECVPKTINFO, YES_NO)},
#ifdef IPV6_RECVTCLASS
    {IPPROTO_IPV6, "recvtclass", IPV6_RECVTCLASS, YES_NO}, {IPPROTO_IPV6, "tclass", IPV6_TCLASS, NUMBER},
#else
    {IPPROTO_IPV6, "recvtclass", UNKNOWN}, {IPPROTO_IPV6, "tclass", UNKNOWN},
#endif
    {IPPROTO_IPV6, "router_alert", LINUX_OPTION(IPV6_ROUTER_ALERT, INT_VALUE)}, {IPPROTO_IPV6, "rthdr", LINUX_OPTION(IPV6_RTHDR, INT_FLAG)},
    {IPPROTO_IPV6, "unicast_hops", IPV6_UNICAST_HOPS, HOPS},
    {IPPROTO_IPV6, "use_min_mtu", UNKNOWN}, {IPPROTO_IPV6, "v6only", IPV6_V6ONLY, YES_NO},

    {SOL_SOCKET, "acceptconn", SO_ACCEPTCONN, YES_NO}, {SOL_SOCKET, "acceptfilter", UNKNOWN}, {SOL_SOCKET, "bindtodevice", SO_BINDTODEVICE, DEVICE},
    {SOL_SOCKET, "broadcast", SO_BROADCAST, YES_NO}, {SOL_SOCKET, "bsp_state", UNKNOWN}, {SOL_SOCKET, "busy_poll", UNKNOWN}, {SOL_SOCKET, "debug", SO_DEBUG, NUMBER},
#if defined(__linux__) && defined(SO_DOMAIN)
    {SOL_SOCKET, "domain", SO_DOMAIN, FAMILY},
#else
    {SOL_SOCKET, "domain", UNKNOWN},
#endif
    {SOL_SOCKET, "dontroute", SO_DONTROUTE, YES_NO}, {SOL_SOCKET, "error", UNKNOWN}, {SOL_SOCKET, "exclusiveaddruse", UNKNOWN},
    {SOL_SOCKET, "keepalive", SO_KEEPALIVE, YES_NO}, {SOL_SOCKET, "linger", SO_LINGER, LINGER}, {SOL_SOCKET, "mark", UNKNOWN}, {SOL_SOCKET, "maxdg", UNKNOWN},
    {SOL_SOCKET, "max_msg_size", UNKNOWN}, {SOL_SOCKET, "oobinline", SO_OOBINLINE, YES_NO},
#if defined(__linux__) && defined(SO_PASSCRED) && defined(SCM_CREDENTIALS)
    {SOL_SOCKET, "passcred", SO_PASSCRED, YES_NO},
#else
    {SOL_SOCKET, "passcred", UNKNOWN},
#endif
#if defined(__linux__) && defined(SO_PEEK_OFF)
    /* prim_socket reports this as unsupported even with a working named option. */
    {SOL_SOCKET, "peek_off", SO_PEEK_OFF, INT_VALUE},
#else
    {SOL_SOCKET, "peek_off", UNKNOWN},
#endif
    {SOL_SOCKET, "peercred", UNKNOWN}, {SOL_SOCKET, "priority", LINUX_OPTION(SO_PRIORITY, NUMBER)},
#if defined(__linux__) && defined(SO_PROTOCOL)
    {SOL_SOCKET, "protocol", SO_PROTOCOL, PROTOCOL},
#else
    {SOL_SOCKET, "protocol", UNKNOWN},
#endif
    {SOL_SOCKET, "rcvbuf", SO_RCVBUF, NUMBER},
    {SOL_SOCKET, "rcvbufforce", UNKNOWN}, {SOL_SOCKET, "rcvlowat", SO_RCVLOWAT, NUMBER}, {SOL_SOCKET, "rcvtimeo", UNKNOWN}, {SOL_SOCKET, "reuseaddr", SO_REUSEADDR, YES_NO},
    {SOL_SOCKET, "reuseport", SO_REUSEPORT, YES_NO}, {SOL_SOCKET, "rxq_ovfl", UNKNOWN}, {SOL_SOCKET, "setfib", UNKNOWN}, {SOL_SOCKET, "sndbuf", SO_SNDBUF, NUMBER},
    {SOL_SOCKET, "sndbufforce", UNKNOWN}, {SOL_SOCKET, "sndlowat", SO_SNDLOWAT, NUMBER}, {SOL_SOCKET, "sndtimeo", UNKNOWN}, {SOL_SOCKET, "timestamp", SO_TIMESTAMP, YES_NO},
    {SOL_SOCKET, "type", SO_TYPE, TYPE},
#ifdef HAVE_TIMESTAMPNS
    {SOL_SOCKET, "timestampns", SO_TIMESTAMPNS, YES_NO},
#else
    {SOL_SOCKET, "timestampns", UNKNOWN},
#endif

    {IPPROTO_TCP, "congestion", LINUX_OPTION(TCP_CONGESTION, CONGESTION)}, {IPPROTO_TCP, "cork", LINUX_OPTION(TCP_CORK, YES_NO)}, {IPPROTO_TCP, "info", UNKNOWN}, {IPPROTO_TCP, "keepcnt", TCP_KEEPCNT, NUMBER},
    {IPPROTO_TCP, "keepidle", LINUX_OPTION(TCP_KEEPIDLE, NUMBER)}, {IPPROTO_TCP, "keepintvl", TCP_KEEPINTVL, NUMBER}, {IPPROTO_TCP, "maxseg", TCP_MAXSEG, NUMBER}, {IPPROTO_TCP, "md5sig", UNKNOWN},
    {IPPROTO_TCP, "nodelay", TCP_NODELAY, YES_NO}, {IPPROTO_TCP, "noopt", UNKNOWN},
#ifdef TCP_NOPUSH
    {IPPROTO_TCP, "nopush", TCP_NOPUSH, YES_NO},
#else
    {IPPROTO_TCP, "nopush", UNKNOWN},
#endif
    {IPPROTO_TCP, "syncnt", UNKNOWN},
#if defined(__linux__) && defined(TCP_USER_TIMEOUT)
    {IPPROTO_TCP, "user_timeout", TCP_USER_TIMEOUT, UNSIGNED_NUMBER},
#else
    {IPPROTO_TCP, "user_timeout", UNKNOWN},
#endif

    {IPPROTO_UDP, "cork", LINUX_OPTION(UDP_CORK, YES_NO)},
};

static bool available_in_release(const struct Option *o)
{
    return interface_minor() >= 18 || strcmp(o->name, "timestampns");
}
static const struct Option *option_of(int level, int number)
{
    for (size_t i = 0; i < COUNT(options); i++) if (options[i].level == level && options[i].number == number && number >= 0 && available_in_release(&options[i])) return &options[i];
    return NULL;
}
/* The level is a number, or `socket`. */
static bool read_level(ErlNifEnv *env, ERL_NIF_TERM t, int *to) { return t == name(env, "socket") ? *to = SOL_SOCKET, true : enif_get_int(env, t, to); }

static ERL_NIF_TERM set(ErlNifEnv *env, struct Socket *s, int level, int number, const void *at, size_t size)
{
#if defined(__linux__) && defined(SO_PRIORITY)
    /* Linux also changes the socket priority on a TOS write. OTP keeps the two independent. */
    if (level == IPPROTO_IP && number == IP_TOS) {
        int priority;
        socklen_t len = sizeof priority;
        if (!getsockopt(s->fd, SOL_SOCKET, SO_PRIORITY, &priority, &len)) {
            if (setsockopt(s->fd, level, number, at, (socklen_t)size)) return posix(env, errno);
            /* A priority inherited from a privileged owner may no longer be settable. */
            if (setsockopt(s->fd, SOL_SOCKET, SO_PRIORITY, &priority, len) && errno != EPERM) return posix(env, errno);
            return name(env, "ok");
        }
    }
#endif
    return done(env, setsockopt(s->fd, level, number, at, (socklen_t)size) ? errno : 0);
}
/* An option whose value only the caller understands. */
static ERL_NIF_TERM set_raw(ErlNifEnv *env, struct Socket *s, int level, int number, ERL_NIF_TERM t)
{
    int n;
    bool b;
    ErlNifBinary bytes;
    if (enif_get_int(env, t, &n)) return set(env, s, level, number, &n, sizeof n);
    if (read_truth(env, t, &b)) return n = b, set(env, s, level, number, &n, sizeof n);
    if (enif_inspect_iolist_as_binary(env, t, &bytes)) return set(env, s, level, number, bytes.data, bytes.size);
    return error(env, invalid(env, "value"));
}
static bool map_part(ErlNifEnv *env, ERL_NIF_TERM map, const char *key, ERL_NIF_TERM *to) { return enif_is_map(env, map) && enif_get_map_value(env, map, name(env, key), to); }
#ifdef __linux__
/* The two Linux levels use the same numbers. Modes without an OTP atom
 * round-trip as integers. */
static const struct Flag discovery[] = {
    {"dont", IP_PMTUDISC_DONT}, {"want", IP_PMTUDISC_WANT}, {"do", IP_PMTUDISC_DO}, {"probe", IP_PMTUDISC_PROBE},
};

static ERL_NIF_TERM set_filter(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM t)
{
    if (t == name(env, "null")) return set(env, s, IPPROTO_IP, IP_MSFILTER, NULL, 0);
    ERL_NIF_TERM group, interface, mode, list;
    unsigned count;
    if (!map_part(env, t, "multiaddr", &group) || !map_part(env, t, "interface", &interface)
        || !map_part(env, t, "mode", &mode) || !map_part(env, t, "slist", &list)
        || !enif_get_list_length(env, list, &count) || count > (INT_MAX - IP_MSFILTER_SIZE(0)) / sizeof(struct in_addr))
        return invalid(env, "value");
    int choice;
    if (mode == name(env, "include")) choice = MCAST_INCLUDE;
    else if (mode == name(env, "exclude")) choice = MCAST_EXCLUDE;
    else return invalid(env, "value");

    size_t size = IP_MSFILTER_SIZE(count);
    struct ip_msfilter *f = calloc(1, count ? size : sizeof *f);
    if (!f) return posix(env, ENOMEM);
    f->imsf_fmode = choice;
    f->imsf_numsrc = count;
    bool valid = read_v4(env, group, &f->imsf_multiaddr) && read_v4(env, interface, &f->imsf_interface);
    for (unsigned i = 0; valid && i < count; i++) {
        ERL_NIF_TERM item;
        valid = enif_get_list_cell(env, list, &item, &list) && read_v4(env, item, &f->imsf_slist[i]);
    }
    ERL_NIF_TERM result = valid ? set(env, s, IPPROTO_IP, IP_MSFILTER, f, size) : invalid(env, "value");
    free(f);
    return result;
}
#endif

/* OTP allows 256 Latin-1 bytes for the congestion control name. */
enum { CONGESTION_ROOM = 257 };
static ERL_NIF_TERM set_known(ErlNifEnv *env, struct Socket *s, const struct Option *o, ERL_NIF_TERM t)
{
    int n;
    bool b;
    ERL_NIF_TERM x, y, z;
    ErlNifBinary bytes;
    switch (o->kind) {
    case NONE: case TYPE: case FAMILY: case PROTOCOL: case READ_NUMBER: case PACKET_OPTIONS:
        return invalid(env, "socket_option");
#ifdef __linux__
    case FILTER: return set_filter(env, s, t);
    case GROUP6: {
        struct ipv6_mreq g = {0};
        if (!map_part(env, t, "multiaddr", &x) || !map_part(env, t, "interface", &y)
            || !read_v6(env, x, &g.ipv6mr_multiaddr) || !enif_get_uint(env, y, &g.ipv6mr_interface)) break;
        return set(env, s, o->level, o->number, &g, sizeof g);
    }
    case DISCOVERY:
        if (!enif_get_int(env, t, &n) && !named(env, t, discovery, COUNT(discovery), 1, &n)) break;
        return set(env, s, o->level, o->number, &n, sizeof n);
#else
    case FILTER: case GROUP6: case DISCOVERY: return invalid(env, "socket_option");
#endif
    case UNSIGNED_NUMBER: {
        unsigned value;
        if (!enif_get_uint(env, t, &value)) break;
        return set(env, s, o->level, o->number, &value, sizeof value);
    }
    case CONGESTION: {
        char algorithm[CONGESTION_ROOM];
        n = enif_get_string(env, t, algorithm, sizeof algorithm, ERL_NIF_LATIN1);
        if (n > 0) return set(env, s, o->level, o->number, algorithm, (size_t)n - 1);
        if (!enif_inspect_binary(env, t, &bytes)) break;
        /* Stop at the binary boundary even without a terminating NUL. */
        size_t size = 0;
        while (size < bytes.size && size < sizeof algorithm - 1 && bytes.data[size]) size++;
        return set(env, s, o->level, o->number, bytes.data, size);
    }
    case SET_FAMILY:
        if (!read_family(env, t, &n)) break;
        return set(env, s, o->level, o->number, &n, sizeof n);
    case INT_FLAG: case YES_NO:
        if (!read_truth(env, t, &b)) break;
        return n = b, set(env, s, o->level, o->number, &n, sizeof n);
    case INT_VALUE: case NUMBER:
        if (!enif_get_int(env, t, &n)) break;
        return set(env, s, o->level, o->number, &n, sizeof n);
    case HOPS:
        if (t == name(env, "default")) n = -1;
        else if (!enif_get_int(env, t, &n) || n < 0 || n > 255) break;
        return set(env, s, o->level, o->number, &n, sizeof n);
    case SERVICE:
        if (!read_tos(env, t, &n)) break;
        return set(env, s, o->level, o->number, &n, sizeof n);
    case LINGER: {
        struct linger l = {.l_onoff = 1};
        if (t != name(env, "abort")) {
            if (!map_part(env, t, "onoff", &x) || !map_part(env, t, "linger", &y) || !read_truth(env, x, &b) || !enif_get_int(env, y, &n) || n < 0) break;
            l.l_onoff = b, l.l_linger = n;
        }
        return set(env, s, o->level, o->number, &l, sizeof l);
    }
    case DEVICE:
        if (!enif_inspect_iolist_as_binary(env, t, &bytes) || bytes.size >= IFNAMSIZ) break;
        return set(env, s, o->level, o->number, bytes.data, bytes.size);
    case INTERFACE: {
        struct in_addr at;
        if (!read_v4(env, t, &at)) break;
        return set(env, s, o->level, o->number, &at, sizeof at);
    }
    case GROUP: {
        struct ip_mreq g;
        if (!map_part(env, t, "multiaddr", &x) || !map_part(env, t, "interface", &y) || !read_v4(env, x, &g.imr_multiaddr) || !read_v4(env, y, &g.imr_interface)) break;
        return set(env, s, o->level, o->number, &g, sizeof g);
    }
    case SOURCE: {
        struct ip_mreq_source g;
        if (!map_part(env, t, "multiaddr", &x) || !map_part(env, t, "interface", &y) || !map_part(env, t, "sourceaddr", &z)) break;
        if (!read_v4(env, x, &g.imr_multiaddr) || !read_v4(env, y, &g.imr_interface) || !read_v4(env, z, &g.imr_sourceaddr)) break;
        return set(env, s, o->level, o->number, &g, sizeof g);
    }
    }
    return invalid(env, "value");
}
/* These Linux codecs require a complete int. In particular, an empty
 * extension header is not a boolean. Native byte reads keep their length. */
static bool needs_int(const struct Option *o)
{
    return o && (o->kind == INT_FLAG || o->kind == INT_VALUE || o->kind == SET_FAMILY);
}
static ERL_NIF_TERM get_known(ErlNifEnv *env, struct Socket *s, const struct Option *o)
{
    if (o->kind == PACKET_OPTIONS) {
        /* Linux returns a sequence of ancillary messages, with numeric levels. */
        union { struct cmsghdr align; unsigned char bytes[CONTROL_ROOM]; } controls = {.bytes = {0}};
        /* Even all three IPv4 controls together fit in CONTROL_ROOM.
         * A smaller otp,rcvctrlbuf deliberately requests truncation. */
        socklen_t size = s->control_room < sizeof controls ? (socklen_t)s->control_room : sizeof controls;
        if (getsockopt(s->fd, o->level, o->number, &controls, &size)) return posix(env, errno);
        struct msghdr m = {.msg_control = &controls, .msg_controllen = size};
        return ok(env, read_controls(env, &m));
    }
    if (o->kind == CONGESTION) {
        char algorithm[CONGESTION_ROOM] = {0};
        socklen_t size = sizeof algorithm;
        if (getsockopt(s->fd, o->level, o->number, algorithm, &size)) return posix(env, errno);
        /* OTP removes just the final terminator, retaining the rest of the kernel padding. */
        if (size && !algorithm[size - 1]) size--;
        return ok(env, enif_make_string_len(env, algorithm, size, ERL_NIF_LATIN1));
    }
    union { int number; struct linger linger; struct in_addr at; char name[IFNAMSIZ]; } v;
    memset(&v, 0, sizeof v);
    socklen_t size = o->kind == LINGER ? sizeof v.linger : o->kind == DEVICE ? sizeof v.name : o->kind == INTERFACE ? sizeof v.at : sizeof v.number;
    if (o->kind == NONE || o->kind == SET_FAMILY || o->kind == GROUP || o->kind == GROUP6 || o->kind == FILTER || o->kind == SOURCE) return invalid(env, "socket_option");
    if (getsockopt(s->fd, o->level, o->number, &v, &size)) return posix(env, errno);
    if (size != sizeof v.number && needs_int(o)) return posix(env, EMSGSIZE);
    switch (o->kind) {
#ifdef __linux__
    case DISCOVERY:
        for (size_t i = 0; i < COUNT(discovery); i++) if (v.number == discovery[i].number) return ok(env, name(env, discovery[i].name));
        return ok(env, enif_make_int(env, v.number));
#endif
    case INT_FLAG: case YES_NO: return ok(env, truth(env, v.number));
    case TYPE: return ok(env, write_type(env, v.number));
    case FAMILY: return ok(env, write_family(env, v.number));
    case PROTOCOL: return ok(env, !v.number && s->domain == AF_LOCAL ? name(env, "default") : enif_make_int(env, v.number));
    case UNSIGNED_NUMBER: return ok(env, enif_make_uint(env, (unsigned)v.number));
    case SERVICE: return ok(env, write_tos(env, v.number));
    case INTERFACE: return ok(env, write_v4(env, &v.at));
    case DEVICE: return ok(env, enif_make_string_len(env, v.name, size, ERL_NIF_LATIN1));
    case LINGER: return ok(env, MAP(env, ((const char *const[]){"onoff", "linger"}), ((ERL_NIF_TERM[]){truth(env, v.linger.l_onoff), enif_make_int(env, v.linger.l_linger)})));
    default: return ok(env, enif_make_int(env, v.number));
    }
}
static ERL_NIF_TERM get_raw(ErlNifEnv *env, struct Socket *s, int level, int number, ERL_NIF_TERM as)
{
    int n = 0;
    unsigned room;
    socklen_t size = sizeof n;
    bool b = as == name(env, "boolean");
    if (b || as == name(env, "integer")) {
        if (getsockopt(s->fd, level, number, &n, &size)) return posix(env, errno);
        if (size != sizeof n && needs_int(option_of(level, number))) return posix(env, EMSGSIZE);
        return ok(env, b ? truth(env, n) : enif_make_int(env, n));
    }
    ErlNifBinary given = {0};
    if (!enif_get_uint(env, as, &room) && !enif_inspect_binary(env, as, &given)) return invalid(env, "value");
    if (given.data) room = (unsigned)given.size;
#ifdef __linux__
    /* With no buffer OTP supplies neither pointer. Linux can reject the level
     * before reading the length, but reads it before checking a socket option. */
    if (!room) return done(env, getsockopt(s->fd, level, number, NULL, NULL) ? errno : 0);
#endif
    char *at = calloc(1, (size_t)room + 1);
    if (!at) return posix(env, ENOMEM);
    if (given.size) memcpy(at, given.data, given.size);
    size = room;
    int code = getsockopt(s->fd, level, number, at, &size) ? errno : 0;
    /* The system would be content with no room at all, but OTP is not. */
    ERL_NIF_TERM t = code || !room ? posix(env, code ? code : EFAULT) : ok(env, make_bytes(env, at, size));
    free(at);
    return t;
}

/* Those of the module itself. The numbers are those of `prim_socket`. */
enum { DEBUG = 1001, OVERFLOW, CONTROLLER, READ_ROOM, READ_CONTROL_ROOM = 1006, SEND_CONTROL_ROOM, FILE_NUMBER, META, REGISTERED, READS_AHEAD, DOMAIN = 1999 };

static bool read_room(ErlNifEnv *env, ERL_NIF_TERM t, size_t otherwise, size_t *to)
{
    uint64_t n;
    if (t == name(env, "default")) return *to = otherwise, true;
    return enif_get_uint64(env, t, &n) && n > 0 && (*to = n, true);
}
static ERL_NIF_TERM give_away(ErlNifEnv *env, struct Socket *s, ERL_NIF_TERM t)
{
    ErlNifPid to;
    if (!enif_get_local_pid(env, t, &to)) return invalid(env, "value");
    if (enif_is_pid_undefined(&s->owner) || !is_me(env, &s->owner)) return error(env, invalid(env, "not_owner"));
    enif_demonitor_process(env, s, &s->owner_watch);
    s->owner = to;
    if (enif_monitor_process(env, s, &to, &s->owner_watch)) owner_gone(env, s);
    return name(env, "ok");
}
static ERL_NIF_TERM set_own(ErlNifEnv *env, struct Socket *s, int number, ERL_NIF_TERM t)
{
    bool b, right;
    switch (number) {
    case DEBUG: right = read_truth(env, t, &s->debugs); break;
    case OVERFLOW: right = read_truth(env, t, &s->tells_overflow); break;
    case READS_AHEAD: right = read_truth(env, t, &s->reads_ahead); break;
    case READ_CONTROL_ROOM: right = read_room(env, t, CONTROL_ROOM, &s->control_room); break;
    case SEND_CONTROL_ROOM: right = read_room(env, t, CONTROL_ROOM, &s->send_control_room); break;
    case CONTROLLER: return give_away(env, s, t);
    case READ_ROOM: {
        int size;
        unsigned most;
        size_t room;
        const ERL_NIF_TERM *both;
        right = read_room(env, t, ROOM, &room);
        if (right) s->most_reads = 1, s->reads_said = false;
        else if (enif_get_tuple(env, t, &size, &both) && size == 2 && enif_get_uint(env, both[0], &most) && most && read_room(env, both[1], ROOM, &room)) {
            right = true;
            s->most_reads = (int)most, s->reads_said = true;
        }
        if (right) s->room = room;
        break;
    }
    case META:
        if (enif_is_pid_undefined(&s->owner) || !is_me(env, &s->owner)) return error(env, invalid(env, "not_owner"));
        enif_clear_env(s->meta_env);
        s->meta = enif_make_copy(s->meta_env, t);
        right = true;
        break;
    case REGISTERED:
        /* Nobody can get out of the registry again. */
        right = read_truth(env, t, &b) && b;
        if (right && !s->registered) s->registered = true, tell_registry(env, s, "add");
        break;
    default: return error(env, pair(env, name(env, "invalid"), pair(env, name(env, "otp_socket_option"), enif_make_int(env, number))));
    }
    return right ? name(env, "ok") : invalid(env, "value");
}
static ERL_NIF_TERM get_own(ErlNifEnv *env, struct Socket *s, int number)
{
    ERL_NIF_TERM room = enif_make_uint64(env, s->room);
    switch (number) {
    case DEBUG: return ok(env, truth(env, s->debugs));
    case OVERFLOW: return ok(env, truth(env, s->tells_overflow));
    case READS_AHEAD: return ok(env, truth(env, s->reads_ahead));
    case CONTROLLER: return ok(env, enif_is_pid_undefined(&s->owner) ? name(env, "undefined") : s->owner.pid);
    case READ_ROOM: return ok(env, s->reads_said ? pair(env, enif_make_int(env, s->most_reads), room) : room);
    case READ_CONTROL_ROOM: return ok(env, enif_make_uint64(env, s->control_room));
    case SEND_CONTROL_ROOM: return ok(env, enif_make_uint64(env, s->send_control_room));
    case FILE_NUMBER: return ok(env, enif_make_int(env, s->fd));
    case META: return ok(env, enif_make_copy(env, s->meta));
    case REGISTERED: return ok(env, truth(env, s->registered));
    case DOMAIN: return ok(env, write_family(env, s->domain));
    default: return error(env, pair(env, name(env, "invalid"), pair(env, name(env, "otp_socket_option"), enif_make_int(env, number))));
    }
}

ENTRY(set_option)
{
    int level, number, raw;
    if (!enif_get_int(env, a[2], &number) || !enif_get_int(env, a[4], &raw)) return badarg(env);
    OPEN(s);
    if (a[1] == name(env, "otp")) return unlock(s, set_own(env, s, number, a[3]));
    if (!read_level(env, a[1], &level)) return unlock(s, badarg(env));
    if (raw) return unlock(s, set_raw(env, s, level, number, a[3]));
#ifdef HAVE_LINUX_SCTP
    if (have_sctp && level == IPPROTO_SCTP) return unlock(s, set_sctp(env, s, number, a[3]));
#endif
    const struct Option *o = option_of(level, number);
    return unlock(s, o ? set_known(env, s, o, a[3]) : invalid(env, "socket_option"));
}
static ERL_NIF_TERM get(ErlNifEnv *env, const ERL_NIF_TERM a[], ERL_NIF_TERM as, ERL_NIF_TERM input)
{
    int count = 0, level, number;
    if (!enif_get_int(env, a[2], &number)) return badarg(env);
    OPEN(s);
    if (a[1] == name(env, "otp")) return unlock(s, get_own(env, s, number));
    if (!read_level(env, a[1], &level)) return unlock(s, badarg(env));
    if (as) return unlock(s, get_raw(env, s, level, number, as));
#ifdef HAVE_LINUX_SCTP
    if (have_sctp && level == IPPROTO_SCTP) return unlock(s, get_sctp(env, s, number, input));
#else
    (void)input;
#endif
    const struct Option *o = option_of(level, number);
    return unlock(s, o ? get_known(env, s, o) : invalid(env, "socket_option"));
}
/* OTP 28 gives the form of the value, and OTP 29 also says whether it is one, or something that goes with the question. */
ENTRY(get_option) { return get(env, a, count == 4 ? a[3] : count == 5 && a[3] == name(env, "native") ? a[4] : NOTHING, count == 5 && a[3] == name(env, "value") ? a[4] : NOTHING); }

/* ---- questions to the system about its interfaces */

static const struct Flag requests[] = {
    {"atmark", SIOCATMARK}, {"nread", FIONREAD}, {"gifaddr", SIOCGIFADDR}, {"gifbrdaddr", SIOCGIFBRDADDR}, {"gifconf", SIOCGIFCONF}, {"gifdstaddr", SIOCGIFDSTADDR},
    {"gifflags", SIOCGIFFLAGS}, {"gifmtu", SIOCGIFMTU}, {"gifnetmask", SIOCGIFNETMASK}, {"sifaddr", SIOCSIFADDR}, {"sifbrdaddr", SIOCSIFBRDADDR},
    {"sifdstaddr", SIOCSIFDSTADDR}, {"sifflags", SIOCSIFFLAGS}, {"sifmtu", SIOCSIFMTU},
#ifdef __linux__
    {"gifhwaddr", SIOCGIFHWADDR}, {"gifindex", SIOCGIFINDEX}, {"gifmap", SIOCGIFMAP}, {"gifname", SIOCGIFNAME}, {"giftxqlen", SIOCGIFTXQLEN},
    {"siftxqlen", SIOCSIFTXQLEN},
#endif
};

static bool read_request(ErlNifEnv *env, ERL_NIF_TERM t, unsigned long *to)
{
    uint64_t n;
    return enif_get_uint64(env, t, &n) && (*to = (unsigned long)n, true);
}
static ERL_NIF_TERM all_interfaces(ErlNifEnv *env, int fd)
{
    struct ifconf c = {0};
    char *at = NULL;
    /* It is not said how much there would be, only how much there was room for. */
    for (int size = 4096;; size *= 2) {
        char *more = realloc(at, (size_t)size);
        if (!more) return free(at), posix(env, ENOMEM);
        c.ifc_buf = at = more, c.ifc_len = size;
        if (ioctl(fd, SIOCGIFCONF, &c) < 0) {
            int code = errno;
            return free(at), posix(env, code);
        }
        if (c.ifc_len < size / 2) break;
    }
    ERL_NIF_TERM list = enif_make_list_from_array(env, NULL, 0), back = list, x;
    for (char *p = at; p < at + c.ifc_len;) {
        struct ifreq *r = (struct ifreq *)p;
#ifdef __APPLE__
        size_t size = r->ifr_addr.sa_len;
        p += IFNAMSIZ + (size > sizeof r->ifr_addr ? size : sizeof r->ifr_addr);
#else
        size_t size = sizeof r->ifr_addr;
        p += sizeof *r;
#endif
        ERL_NIF_TERM values[] = {enif_make_string_len(env, r->ifr_name, strnlen(r->ifr_name, IFNAMSIZ), ERL_NIF_LATIN1), write_address(env, &r->ifr_addr, size)};
        back = enif_make_list_cell(env, MAP(env, ((const char *const[]){"name", "addr"}), values), back);
    }
    free(at);
    while (enif_get_list_cell(env, back, &x, &back)) list = enif_make_list_cell(env, x, list);
    return ok(env, list);
}
ENTRY(ask_plain)
{
    unsigned long request;
    int n = 0;
    if (!read_request(env, a[1], &request)) return badarg(env);
    OPEN(s);
    if (request == SIOCGIFCONF) return unlock(s, all_interfaces(env, s->fd));
    if (request != FIONREAD && request != SIOCATMARK) return unlock(s, posix(env, ENOTSUP));
    if (ioctl(s->fd, request, &n) < 0) return unlock(s, posix(env, errno));
    return unlock(s, ok(env, request == FIONREAD ? enif_make_int(env, n) : truth(env, n)));
}
static bool read_interface(ErlNifEnv *env, ERL_NIF_TERM t, struct ifreq *to)
{
    char text[256];
    memset(to, 0, sizeof *to);
    /* What does not fit is cut off. */
    if (!enif_is_empty_list(env, t) && !enif_get_string(env, t, text, sizeof text, ERL_NIF_LATIN1)) return false;
    if (!enif_is_empty_list(env, t)) memcpy(to->ifr_name, text, strnlen(text, IFNAMSIZ - 1));
    return true;
}
#ifdef __linux__
/* The family of a hardware address is an ARP type, not an address family.
 * OTP keeps all of sa_data even when the driver fills only its first bytes. */
static ERL_NIF_TERM hardware_address(ErlNifEnv *env, const struct sockaddr *a)
{
    static const struct Flag types[] = {
        {"netrom", ARPHRD_NETROM}, {"ether", ARPHRD_ETHER}, {"ieee802", ARPHRD_IEEE802}, {"dlci", ARPHRD_DLCI},
        {"ieee1394", ARPHRD_IEEE1394}, {"rawip", ARPHRD_RAWIP}, {"loopback", ARPHRD_LOOPBACK}, {"none", ARPHRD_NONE},
    };
    ERL_NIF_TERM family = enif_make_uint(env, a->sa_family);
    for (size_t i = 0; i < COUNT(types); i++) if (types[i].number == a->sa_family) family = name(env, types[i].name);
    ERL_NIF_TERM values[] = {family, make_bytes(env, a->sa_data, sizeof a->sa_data)};
    return MAP(env, ((const char *const[]){"family", "addr"}), values);
}
static ERL_NIF_TERM device_map(ErlNifEnv *env, const struct ifmap *m)
{
    ERL_NIF_TERM values[] = {
        enif_make_uint64(env, m->mem_start), enif_make_uint64(env, m->mem_end), enif_make_uint(env, m->base_addr),
        enif_make_uint(env, m->irq), enif_make_uint(env, m->dma), enif_make_uint(env, m->port),
    };
    return MAP(env, ((const char *const[]){"mem_start", "mem_end", "base_addr", "irq", "dma", "port"}), values);
}
#endif
ENTRY(ask_about_interface)
{
    unsigned long request;
    struct ifreq r;
    if (!read_request(env, a[1], &request)) return badarg(env);
    OPEN(s);
    bool address = request == SIOCGIFADDR || request == SIOCGIFBRDADDR || request == SIOCGIFDSTADDR || request == SIOCGIFNETMASK;
#ifdef __linux__
    if (request == SIOCGIFNAME) {
        memset(&r, 0, sizeof r);
        if (!enif_get_int(env, a[2], &r.ifr_ifindex)) return unlock(s, badarg(env));
        if (ioctl(s->fd, request, &r) < 0) return unlock(s, posix(env, errno));
        return unlock(s, ok(env, enif_make_string_len(env, r.ifr_name, strnlen(r.ifr_name, IFNAMSIZ), ERL_NIF_LATIN1)));
    }
    bool device = request == SIOCGIFHWADDR || request == SIOCGIFINDEX || request == SIOCGIFMAP || request == SIOCGIFTXQLEN;
    /* Validate the entire character list, including any suffix cut off by ifr_name. */
    unsigned length;
    if (device && !enif_get_string_length(env, a[2], &length, ERL_NIF_LATIN1)) return unlock(s, badarg(env));
#else
    bool device = false;
#endif
    if (!address && !device && request != SIOCGIFFLAGS && request != SIOCGIFMTU) return unlock(s, posix(env, ENOTSUP));
    if (!read_interface(env, a[2], &r)) return unlock(s, badarg(env));
    if (ioctl(s->fd, request, &r) < 0) return unlock(s, posix(env, errno));
#ifdef __linux__
    if (request == SIOCGIFHWADDR) return unlock(s, ok(env, hardware_address(env, &r.ifr_hwaddr)));
    if (request == SIOCGIFINDEX) return unlock(s, ok(env, enif_make_int(env, r.ifr_ifindex)));
    if (request == SIOCGIFMAP) return unlock(s, ok(env, device_map(env, &r.ifr_map)));
    if (request == SIOCGIFTXQLEN) return unlock(s, ok(env, enif_make_int(env, r.ifr_qlen)));
#endif
    if (address) return unlock(s, ok(env, write_address(env, &r.ifr_addr, sizeof r.ifr_addr)));
    if (request == SIOCGIFMTU) return unlock(s, ok(env, enif_make_int(env, r.ifr_mtu)));
    return unlock(s, ok(env, write_flags(env, interface_flags, interface_flag_count, (unsigned short)r.ifr_flags, true)));
}
#ifdef __linux__
/* prim_socket encodes the keys as individual flag numbers. Validate the
 * whole map before applying any part of it, including on numeric requests. */
static bool flag_changes(ErlNifEnv *env, ERL_NIF_TERM map, unsigned short *set, unsigned short *clear)
{
    size_t size, found = 0;
    if (!enif_get_map_size(env, map, &size)) return false;
    *set = *clear = 0;
    for (size_t i = 0; i < interface_flag_count; i++) {
        int64_t flag = interface_flags[i].number;
        ERL_NIF_TERM t;
        bool on;
        if (!flag || !enif_get_map_value(env, map, enif_make_int64(env, flag), &t)) continue;
        if (!read_truth(env, t, &on)) return false;
        found++;
        /* lower_up, dormant and echo have no bit in ifr_flags. OTP
         * submits the unchanged low word for these, even on a clear. */
        if (flag > USHRT_MAX) continue;
        if (on) *set |= (unsigned short)flag;
        else *clear |= (unsigned short)flag;
    }
    return found == size;
}
#endif
ENTRY(change_interface)
{
    unsigned long request;
    struct ifreq r;
    struct Address to;
    if (!read_request(env, a[1], &request)) return badarg(env);
    OPEN(s);
#ifdef __linux__
    bool queue = request == SIOCSIFTXQLEN;
    unsigned length;
    if ((queue || request == SIOCSIFFLAGS) && !enif_get_string_length(env, a[2], &length, ERL_NIF_LATIN1)) return unlock(s, badarg(env));
#else
    bool queue = false;
#endif
    if (!queue && request != SIOCSIFADDR && request != SIOCSIFBRDADDR && request != SIOCSIFDSTADDR && request != SIOCSIFFLAGS && request != SIOCSIFMTU)
        return unlock(s, posix(env, ENOTSUP));
    if (!read_interface(env, a[2], &r)) return unlock(s, badarg(env));
    if (request == SIOCSIFMTU) {
        if (!enif_get_int(env, a[3], &r.ifr_mtu)) return unlock(s, invalid(env, "mtu"));
#ifdef __linux__
    } else if (queue) {
        if (!enif_get_int(env, a[3], &r.ifr_qlen)) return unlock(s, invalid(env, "txqlen"));
#endif
    } else if (request == SIOCSIFFLAGS) {
#ifdef __linux__
        unsigned short set, clear;
        if (!flag_changes(env, a[3], &set, &clear)) return unlock(s, badarg(env));
        if (ioctl(s->fd, SIOCGIFFLAGS, &r) < 0) return unlock(s, posix(env, errno));
        r.ifr_flags = (short)(((unsigned short)r.ifr_flags & ~clear) | set);
#else
        if (ioctl(s->fd, SIOCGIFFLAGS, &r) < 0) return unlock(s, posix(env, errno));
        for (size_t i = 0; i < interface_flag_count; i++) {
            ERL_NIF_TERM t;
            bool on;
            int64_t flag = interface_flags[i].number;
            if (!flag || !enif_is_map(env, a[3]) || !enif_get_map_value(env, a[3], enif_make_int64(env, flag), &t) || !read_truth(env, t, &on)) continue;
            r.ifr_flags = (short)(on ? r.ifr_flags | flag : r.ifr_flags & ~flag);
        }
#endif
    } else {
        if (!enif_is_map(env, a[3]) || !read_address(env, a[3], &to)) return unlock(s, invalid(env, "sockaddr"));
        memcpy(&r.ifr_addr, &to.at.any, sizeof r.ifr_addr);
    }
    return unlock(s, done(env, ioctl(s->fd, request, &r) < 0 ? errno : 0));
}

/* ---- what there is */

static ERL_NIF_TERM write_state(ErlNifEnv *env, unsigned state)
{
    static const struct Flag names[] = {
        {"bound", BOUND}, {"listening", LISTENING}, {"accepting", ACCEPTING}, {"connecting", CONNECTING}, {"connected", CONNECTED}, {"selected", SELECTED},
        {"closing", CLOSING}, {"closed", CLOSED},
    };
    return write_flags(env, names, COUNT(names), state, false);
}
static ERL_NIF_TERM line_length(ErlNifEnv *env, const struct Waiter *w)
{
    unsigned n = 0;
    for (; w; w = w->next) n++;
    return enif_make_uint(env, n);
}
ENTRY(about_socket)
{
    SOCKET(s);
    static const char *const names[] = {
        "read_tries", "read_waits", "read_fails", "read_pkg", "read_byte", "read_pkg_max", "write_tries", "write_waits", "write_fails", "write_pkg", "write_byte",
        "write_pkg_max", "acc_tries", "acc_waits", "acc_fails", "acc_success", "sendfile_tries", "sendfile_waits", "sendfile_fails", "sendfile_pkg",
        "sendfile_byte", "sendfile_pkg_max", "sendfile", "sendfile_max",
    };
    const uint64_t numbers[] = {
        s->in.tries, s->in.waits, s->in.fails, s->in.packets, s->in.bytes, s->in.most, s->out.tries, s->out.waits, s->out.fails, s->out.packets, s->out.bytes,
        s->out.most, s->accepted.tries, s->accepted.waits, s->accepted.fails, s->accepted.packets, s->sent_file.tries, s->sent_file.waits, s->sent_file.fails,
        s->sent_file.packets, s->sent_file.bytes, s->sent_file.most, s->file_calls, s->file_most,
    };
    ERL_NIF_TERM counts[COUNT(numbers)];
    for (size_t i = 0; i < COUNT(numbers); i++) counts[i] = enif_make_uint64(env, numbers[i]);
    ERL_NIF_TERM kind = s->from < 0 ? name(env, "normal") : s->copied ? pair(env, name(env, "fromfd"), enif_make_int(env, s->from)) : name(env, "fromfd");
    ERL_NIF_TERM values[] = {
        make_map(env, names, counts, s->file_calls ? COUNT(numbers) : COUNT(numbers) - 8), enif_is_pid_undefined(&s->owner) ? name(env, "undefined") : s->owner.pid,
        write_type(env, s->type), enif_make_int(env, s->protocol), write_family(env, s->domain), kind, line_length(env, s->lines[ACCEPTS]),
        line_length(env, s->lines[READS]), line_length(env, s->lines[WRITES]), write_state(env, s->reading), write_state(env, s->writing),
    };
    return unlock(s, MAP(env, ((const char *const[]){"counters", "owner", "type", "protocol", "domain", "ctype", "num_acceptors", "num_readers", "num_writers", "rstates", "wstates"}), values));
}
ENTRY(about_all)
{
    (void)count, (void)a;
    static const char *const names[] = {
        "num_sockets", "num_dinet", "num_dinet6", "num_dlocal", "num_tstreams", "num_tdgrams", "num_tseqpkgs", "num_pip", "num_ptcp", "num_pudp", "num_psctp", "num_cnt_bits",
    };
    ERL_NIF_TERM counts[KINDS + 1], no = truth(env, false);
    for (int i = 0; i < KINDS; i++) counts[i] = enif_make_int64(env, there[i]);
    counts[KINDS] = enif_make_int(env, 64);
    ERL_NIF_TERM backend[] = {name(env, "unix_essio"), name(env, "undefined")};
#ifdef HAVE_LINUX_SCTP
    if (have_sctp && interface_minor() >= 18) backend[1] = sctp_backend(env);
#endif
    ERL_NIF_TERM values[] = {
        MAP(env, names, counts), truth(env, debugs), no, truth(env, registers), truth(env, tells_overflow), truth(env, true), enif_make_int(env, MOST_PIECES),
        make_map(env, ((const char *const[]){"name", "sctp"}), backend, interface_minor() < 18 ? 1 : 2),
    };
    return MAP(env, ((const char *const[]){"counters", "debug", "socket_debug", "use_registry", "iow", "eei", "iov_max", "io_backend"}), values);
}
ENTRY(command)
{
    (void)count;
    ERL_NIF_TERM what, data;
    bool on;
    if (!enif_is_map(env, a[0]) || !enif_get_map_value(env, a[0], name(env, "command"), &what) || !enif_get_map_value(env, a[0], name(env, "data"), &data)) return badarg(env);
    bool *to = what == name(env, "use_registry") ? &registers : what == name(env, "debug") || what == name(env, "socket_debug") ? &debugs : NULL;
    if (!to) return enif_raise_exception(env, pair(env, name(env, "invalid"), pair(env, name(env, "command"), what)));
    if (!read_truth(env, data, &on)) return enif_raise_exception(env, pair(env, name(env, "invalid"), pair(env, name(env, "data"), data)));
    /* There is nothing that it would print here. */
    if (to == &registers) registers = on;
    return name(env, "ok");
}

static ERL_NIF_TERM list_back(ErlNifEnv *env, ERL_NIF_TERM back)
{
    ERL_NIF_TERM list = enif_make_list_from_array(env, NULL, 0), x;
    while (enif_get_list_cell(env, back, &x, &back)) list = enif_make_list_cell(env, x, list);
    return list;
}
static ERL_NIF_TERM write_table(ErlNifEnv *env, const struct Flag *all, size_t n)
{
    ERL_NIF_TERM list = enif_make_list_from_array(env, NULL, 0);
    for (size_t i = n; i-- > 0;) list = enif_make_list_cell(env, pair(env, name(env, all[i].name), enif_make_int64(env, all[i].number)), list);
    return list;
}
static ERL_NIF_TERM write_options(ErlNifEnv *env)
{
    static const struct { const char *name; int level; } levels[] = {
        {"socket", SOL_SOCKET}, {"ip", IPPROTO_IP}, {"ipv6", IPPROTO_IPV6}, {"tcp", IPPROTO_TCP}, {"udp", IPPROTO_UDP},
    };
    ERL_NIF_TERM all[COUNT(levels) + 1];
    for (size_t l = 0; l < COUNT(levels); l++) {
        ERL_NIF_TERM list = enif_make_list_from_array(env, NULL, 0);
        for (size_t i = COUNT(options); i-- > 0;) {
            const struct Option *o = &options[i];
            if (o->level != levels[l].level || !available_in_release(o)) continue;
            list = enif_make_list_cell(env, o->number < 0 ? name(env, o->name) : pair(env, name(env, o->name), enif_make_int(env, o->number)), list);
        }
        ERL_NIF_TERM three[] = {name(env, levels[l].name), enif_make_int(env, levels[l].level), list};
        all[l] = enif_make_tuple_from_array(env, three, 3);
    }
    size_t n = COUNT(levels);
#ifdef HAVE_LINUX_SCTP
    if (have_sctp) all[n++] = write_sctp_options(env);
#endif
    return enif_make_list_from_array(env, all, n);
}
/* First those that are always there, and then what the system lists. */
static ERL_NIF_TERM write_protocols(ErlNifEnv *env)
{
    static const struct Flag sure[] = {
        {"ip", IPPROTO_IP}, {"tcp", IPPROTO_TCP}, {"udp", IPPROTO_UDP}, {"igmp", IPPROTO_IGMP}, {"ipv6", IPPROTO_IPV6},
#ifdef HAVE_LINUX_SCTP
        {"sctp", IPPROTO_SCTP},
#endif
#if defined(__linux__) && defined(IPPROTO_MPTCP)
        /* Linux exposes MPTCP as a socket protocol even when getprotoent omits it. */
        {"mptcp", IPPROTO_MPTCP},
#endif
    };
    ERL_NIF_TERM none = enif_make_list_from_array(env, NULL, 0), back = none;
    for (size_t i = 0; i < COUNT(sure); i++) {
#ifdef HAVE_LINUX_SCTP
        if (!have_sctp && sure[i].number == IPPROTO_SCTP) continue;
#endif
        ERL_NIF_TERM own = name(env, sure[i].name);
        back = enif_make_list_cell(env, pair(env, enif_make_list_from_array(env, &own, 1), enif_make_int64(env, sure[i].number)), back);
    }
    setprotoent(0);
    for (struct protoent *p; (p = getprotoent());) {
        ERL_NIF_TERM names = none;
        for (char **alias = p->p_aliases; *alias; alias++) names = enif_make_list_cell(env, name(env, *alias), names);
        back = enif_make_list_cell(env, pair(env, enif_make_list_cell(env, name(env, p->p_name), names), enif_make_int(env, p->p_proto)), back);
    }
    endprotoent();
    return list_back(env, back);
}
ENTRY(supports)
{
    if (count == 0) {
        const struct { const char *name; bool is; } all[] = {{"sctp", have_sctp}, {"ipv6", true}, {"local", true}, {"netns", have_netns}, {"sendfile", true}};
        ERL_NIF_TERM list[COUNT(all)];
        for (size_t i = 0; i < COUNT(all); i++) list[i] = pair(env, name(env, all[i].name), truth(env, all[i].is));
        return enif_make_list_from_array(env, list, COUNT(all));
    }
    if (a[0] == name(env, "options")) return write_options(env);
    if (a[0] == name(env, "protocols")) return write_protocols(env);
    if (a[0] == name(env, "msg_flags")) return write_table(env, message_flags, message_flag_count);
    if (a[0] == name(env, "ioctl_requests")) return write_table(env, requests, COUNT(requests));
    if (a[0] == name(env, "ioctl_flags")) return write_table(env, interface_flags, interface_flag_count);
    return enif_make_list_from_array(env, NULL, 0);
}

/* ---- the library */

/* The first ones are those of the libraries that OTP loads before this one: of `zlib`, `prim_buffer` and `prim_file`, which are none here. */
static const char atoms[] =
    "not_initialized already_initialized stream_end stream_error mem_error buf_error version_error unknown_error gc_zlib trace_ts lock_order_violation "
    "acquired out_of_memory gc_buffer skip_type_check random will_need dont_need no_reuse device symlink adaptation_layer >address addr_unreach <address "
    "adm_prohibited association assoc_id atmark authentication boolean bufsz closing cookie_life counter_wrap ctype >cwnd data_io dest_unreach "
    ">disable_heartbeats >disable_pmtu_discovery >disable_sack do dont >dscp dtor eei >enable_heartbeats >enable_pmtu_discovery >enable_sack exclude "
    ">fragmentation_point frag_needed >gap_ack_recv genaddr gifaddr gifbrdaddr gifconf gifdstaddr gifflags gifhwaddr gifindex gifmap gifmtu gifname "
    "gifnetmask giftxqlen >heartbeat_interval host_unknown host_unreach how >include >indication >initial >interface >in_ctrl_chunks >in_dup_chunks "
    ">in_ordered_chunks >in_packets >in_sacks >in_streams >in_unordered_chunks in4_sockaddr in6_sockaddr <include <initial <interface iov_max io_backend "
    "io_num_threads >ipv6_flowlabel listening local_addr local_rwnd max_attempts max_init_timeo max_instreams >max_rto >max_rto_addr asocmaxrxt missing "
    "multiaddr net_unknown net_unreach nogroup noroute not_neighbour nread nspace nwrite null num_acceptors num_cnt_bits num_dinet num_dinet6 num_dlocal "
    "num_outstreams number_peer_destinations num_pip num_psctp num_ptcp num_pudp num_readers num_sockets num_tdgrams num_tseqpkgs num_tstreams num_writers "
    "offender onoff origin otp_socket_option <partial_delivery >out_ctrl_chunks >out_dup_chunks >out_ordered_chunks >out_of_seq_tsns >out_packets "
    ">out_sacks >out_streams >out_unordered_chunks >path_max_rxt >path_mtu peer_error peer_rwnd >pending_data pkt_toobig policy_fail port_unreach "
    ">potentially_failed probe rcvall rcvall_igmpmcast rcvall_mcast read_pkg_max read_waits >rto >rtx_chunks >rwnd reject_route remote remote_addr rstates "
    ">sack_delay selected <sender_dry send_failure >send_heartbeat_immediately >set_heartbeat_delay_to_zero sifaddr sifbrdaddr sifdstaddr sifmtu sifnetmask "
    "siftxqlen slist socket_level sourceaddr >srtt tcp_info time_exceeded txstatus txtime >unacked_data >unconfirmed want write_pkg_max wstates zerocopy "
    "6to4 acceptconn acceptfilter acc_success acc_fails acc_tries acc_waits <adaption_layer >action >adaptation_event >adaptation_indication addrform "
    ">addr_added >addr_available >addr_confirmed >addr_made_prim >addr_potentially_failed >addr_removed >addr_unreachable add_socket add_source_membership "
    ">af11 >af12 >af13 >af21 >af22 >af23 >af31 >af32 >af33 >af41 >af42 >af43 alen allmulti already >altkeynumber appletlk arcnet associnfo >assoc_change "
    ">assoc_reset atm authhdr >authinfo >authkey auth_active_key auth_asconf auth_chunk auth_delete_key auth_key auth_level autoclose automedia ax25 "
    "bad_data base_addr bindtodevice block_source bridge bsp_state busy_poll bytes_in bytes_in_flight bytes_out bytes_reordered bytes_retrans cancelled "
    "cantconfig >cant_str_assoc cellular chaos checksum close_wait cmsg_cloexec >comm_lost >comm_up completion_status confirm congestion connection_time "
    "context >cookie_echoed >cookie_wait cork credentials >critical_ecp >cs0 >cs1 >cs2 >cs3 >cs4 >cs5 >cs6 >cs7 ctrunc <cwnd >cum_tsn >data_sent data_size "
    "<default_send_params >data_unsent >default_send_param delayed_ack_time >denied dhcprunning disable_fragments dlci dma dontfrag dormant "
    "drop_source_membership >dstaddrv4 >dstaddrv6 dstopts dup dup_acks_in dying dynamic echo eether >ef egp eor errqueue esp_network_level esp_trans_level "
    "established eui64 events explicit_eor >failed faith fastroute fast_retrans file_not_found fin_wait_1 fin_wait_2 >flash >flashoverride "
    "fragment_interleave freebind frelay >get_assoc_stats get_overlapped_result get_peer_addr_info gif hatype hdh1822 hdrincl hmac_ident hoplimit hopopts "
    "host icmp icmp6 ieee802 ieee1394 ifindex igmp >immediate implink >inbound_streams >incoming_ssn infiniband initmsg integer_range >internetcontrol ip "
    "ipcomp_level ipip iplevel ipv4 ipv6 irq i_want_mapped_v4_addr join_group kernel >keynumber >key_number knowsepoch last_ack >le leave_group link0 link1 "
    "link2 localtlk local_auth_chunks >local_tsn lowdelay lower_up mark master maxburst maxdg maxseg max_msg_size md5sig mem_end mem_start metricom mincost "
    "minttl min_rtt msfilter mss mtu_discover multicast_all multicast_hops >netcontrol netrom nlen noarp nodefrag noopt nosignal >notification notrailers "
    "not_bound >nqb num_general_errors >num_ostreams num_threads num_unexpected_accepts num_unexpected_connects num_unexpected_reads num_unexpected_writes "
    "num_unknown_cmds >nxtinfo oactive off on oob oobinline origdstaddr otherhost >outbound_streams outgoing <partial_delivery_point >outgoing_ssn "
    ">partial_delivery passcred peek >peer_addr_change peer_addr_params peer_auth_chunks peercred pktinfo pkttype pointopoint >policy portrange portsel "
    ">ppid >ppp ppromisc <ppp >precedence primary_addr >prinfo promisc pronet pup rawip rcvbufforce >rcvinfo rcvlowat rcvtimeo rcv_buf rcv_wnd rdm "
    "read_byte read_fails read_pkg read_tries recvdstaddr recverr recvhoplimit recvif recvopts recvorigdstaddr recvpktinfo reliability >remote_causes "
    ">remote_error >remote_tsn renaming reset_streams retopts rights rm router_alert >routine rthdr rtoinfo rtt rxq_ovfl >sctp_notification sec "
    "select_failed select_sent >sender_dry sendfile_byte sendfile_fails sendfile_max sendfile_pkg sendfile_pkg_max sendfile_tries sendfile_waits "
    "sendsrcaddr >send_failed >send_failed_event >seq setfib set_peer_primary_addr >shutdown_ack_sent >shutdown_comp >shutdown_event >shutdown_pending "
    ">shutdown_received >shutdown_sent >sid simplex slave slen sndbufforce >sndinfo sndlowat >sndrcv sndtimeo snd_wnd >socket_tag socktype spec_dst >ssn "
    "staticarp stf >streams >stream_change >stream_reset syncnt syn_rcvd syn_retrans syn_sent throughput >timestampns transparent timeout_episodes "
    "timestamp_enabled >time_to_live time_wait >tsn tunnel tunnel6 txqlen unblock_source unicast_hops unknown update_accept_context update_connect_context "
    "usec >nsec use_ext_recvinfo use_min_mtu >voice_admit void v6only write_byte write_fails write_pkg write_tries write_waits x25ddn x25 zero "
    "create_accept_socket eagain select_write >$esock_name ";

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    (void)data;
    make_atoms(env, atoms);
#ifdef HAVE_LINUX_SCTP
    have_sctp = sctp_build != 0 && load_sctp();
    for (size_t i = 0; i < message_flag_count; i++)
        if (!strcmp(message_flags[i].name, "notification")) message_flags[i].number = have_sctp ? MSG_NOTIFICATION : 0;
#endif
    ERL_NIF_TERM t;
    ErlNifResourceTypeInit does = {.dtor = drop_socket, .stop = stopped, .down = went_down, .members = 3};
    if (!enif_is_map(env, info) || !enif_get_map_value(env, info, name(env, "registry"), &t) || !enif_get_local_pid(env, t, &registry)) return 1;
    if (enif_get_map_value(env, info, name(env, "use_registry"), &t)) read_truth(env, t, &registers);
    sockets = enif_open_resource_type_x(env, "sockets", &does, ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, NULL);
    return sockets ? 0 : 1;
}
static int upgrade(ErlNifEnv *env, void **data, void **old, ERL_NIF_TERM info) { return (void)old, load(env, data, info); }

static ErlNifFunc functions[] = {
    /* Only in OTP 28. */
    {"nif_getopt", 4, get_option, 0},
    {"nif_info", 0, about_all, 0}, {"nif_info", 1, about_socket, 0}, {"nif_supports", 0, supports, 0}, {"nif_supports", 1, supports, 0}, {"nif_command", 1, command, 0},
    {"nif_open", 2, open_file_number, 0}, {"nif_open", 4, open_new, 0}, {"nif_bind", 2, bind_socket, 0}, {"nif_connect", 1, connected, 0},
    {"nif_connect", 3, connect_socket, 0}, {"nif_listen", 2, listen_socket, 0}, {"nif_accept", 2, accept_connection, 0}, {"nif_send", 4, send_bytes, 0},
    {"nif_sendto", 5, send_bytes_to, 0}, {"nif_sendmsg", 5, send_message, 0}, {"nif_sendv", 3, send_pieces, 0}, {"nif_sendfile", 5, begin_file, 0},
    {"nif_sendfile", 4, continue_file, 0}, {"nif_sendfile", 1, forget_file, 0}, {"nif_recv", 4, receive, 0}, {"nif_recvfrom", 4, receive_from, 0},
    {"nif_recvmsg", 5, receive_message, 0}, {"nif_close", 1, close_socket, 0}, {"nif_finalize_close", 1, finish_close, 0}, {"nif_shutdown", 2, shut_down, 0},
    {"nif_setopt", 5, set_option, 0}, {"nif_getopt", 3, get_option, 0}, {"nif_sockname", 1, name_of_socket, 0}, {"nif_peername", 1, name_of_peer, 0},
    {"nif_ioctl", 2, ask_plain, 0}, {"nif_ioctl", 3, ask_about_interface, 0}, {"nif_ioctl", 4, change_interface, 0}, {"nif_cancel", 3, cancel, 0},
    /* Only in OTP 29. */
    {"nif_getopt", 5, get_option, 0}, {"nif_recvmmsg", 6, receive_messages, 0}, {"nif_bind", 3, bind_many, 0}, {"nif_sendmmsg", 4, send_messages, 0},
    {"nif_peeloff", 2, peel, 0}, {"nif_socknames", 2, local_names, 0}, {"nif_peernames", 2, peer_names, 0},
};
enum { ONLY_NEW = 7 };
static ErlNifEntry entry = {
    .major = 2, .minor = 17, .name = "prim_socket", .load = load, .upgrade = upgrade, .vm_variant = "beam.vanilla", .options = 1,
    .sizeof_ErlNifResourceTypeInit = sizeof(ErlNifResourceTypeInit), .min_erts = "erts-14.0",
};
ErlNifEntry *own_prim_socket(void)
{
    /* Either without the first one or without the last ones. */
    bool is_new = interface_minor() >= 18;
    if (!is_new) forget_notification();
    entry.funcs = functions + (is_new ? 1 : 0);
    entry.num_of_funcs = (int)COUNT(functions) - (is_new ? 1 : ONLY_NEW);
    return &entry;
}
