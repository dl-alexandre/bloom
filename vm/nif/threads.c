/* Memory, threads, locks, time and queues of bytes: what a library could have from the system, under the names it knows. A library
 * that waits on a seat lets the engine serve other threads meanwhile, or the two would wait for each other. */
#include "library.h"
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <math.h>
#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* ---- memory */

EXPORT void *enif_alloc(size_t size) { return malloc(size ? size : 1); }
EXPORT void *enif_realloc(void *at, size_t size) { return realloc(at, size ? size : 1); }
EXPORT void enif_free(void *at) { free(at); }

/* ---- locks */

struct ErlDrvMutex_ { pthread_mutex_t lock; char *name; };
struct ErlDrvCond_ { pthread_cond_t cond; char *name; };
struct ErlDrvRWLock_ { pthread_rwlock_t lock; char *name; };

static char *named(const char *name) { return strdup(name ? name : ""); }
/* Tries until it works. */
#define UNTIL(attempt)                                       \
    do {                                                     \
        if (!on_seat()) break;                               \
        while (!(attempt)) if (!serve_strangers()) poll(NULL, 0, 1); \
        return;                                              \
    } while (0)

EXPORT ErlNifMutex *enif_mutex_create(char *name)
{
    ErlNifMutex *m = malloc(sizeof *m);
    if (!m) return NULL;
    pthread_mutex_init(&m->lock, NULL);
    m->name = named(name);
    return m;
}
EXPORT void enif_mutex_destroy(ErlNifMutex *m) { pthread_mutex_destroy(&m->lock), free(m->name), free(m); }
EXPORT int enif_mutex_trylock(ErlNifMutex *m) { return pthread_mutex_trylock(&m->lock) ? EBUSY : 0; }
EXPORT void enif_mutex_lock(ErlNifMutex *m)
{
    if (pthread_mutex_trylock(&m->lock) == 0) return;
    UNTIL(pthread_mutex_trylock(&m->lock) == 0);
    pthread_mutex_lock(&m->lock);
}
EXPORT void enif_mutex_unlock(ErlNifMutex *m) { pthread_mutex_unlock(&m->lock); }
EXPORT char *enif_mutex_name(ErlNifMutex *m) { return m ? m->name : NULL; }

EXPORT ErlNifCond *enif_cond_create(char *name)
{
    ErlNifCond *c = malloc(sizeof *c);
    if (!c) return NULL;
    pthread_cond_init(&c->cond, NULL);
    c->name = named(name);
    return c;
}
EXPORT void enif_cond_destroy(ErlNifCond *c) { pthread_cond_destroy(&c->cond), free(c->name), free(c); }
EXPORT void enif_cond_signal(ErlNifCond *c) { pthread_cond_signal(&c->cond); }
EXPORT void enif_cond_broadcast(ErlNifCond *c) { pthread_cond_broadcast(&c->cond); }
EXPORT char *enif_cond_name(ErlNifCond *c) { return c ? c->name : NULL; }
/* Waits for a millisecond at most. */
static void wait_a_little(pthread_cond_t *c, pthread_mutex_t *m)
{
    struct timespec until;
    clock_gettime(CLOCK_REALTIME, &until);
    until.tv_nsec += 1000000;
    if (until.tv_nsec >= 1000000000) until.tv_nsec -= 1000000000, until.tv_sec++;
    pthread_cond_timedwait(c, m, &until);
}
EXPORT void enif_cond_wait(ErlNifCond *c, ErlNifMutex *m)
{
    if (!on_seat()) {
        pthread_cond_wait(&c->cond, &m->lock);
        return;
    }
    /* It comes back even if nobody has told it, as a condition may, and the caller looks for itself. Waiting on would be wrong: who is told
     * just after the time was up, while the other thread still has the lock, never hears of it. */
    wait_a_little(&c->cond, &m->lock);
    serve_strangers();
}

EXPORT ErlNifRWLock *enif_rwlock_create(char *name)
{
    ErlNifRWLock *l = malloc(sizeof *l);
    if (!l) return NULL;
    pthread_rwlock_init(&l->lock, NULL);
    l->name = named(name);
    return l;
}
EXPORT void enif_rwlock_destroy(ErlNifRWLock *l) { pthread_rwlock_destroy(&l->lock), free(l->name), free(l); }
EXPORT int enif_rwlock_tryrlock(ErlNifRWLock *l) { return pthread_rwlock_tryrdlock(&l->lock) ? EBUSY : 0; }
EXPORT int enif_rwlock_tryrwlock(ErlNifRWLock *l) { return pthread_rwlock_trywrlock(&l->lock) ? EBUSY : 0; }
EXPORT void enif_rwlock_rlock(ErlNifRWLock *l)
{
    UNTIL(pthread_rwlock_tryrdlock(&l->lock) == 0);
    pthread_rwlock_rdlock(&l->lock);
}
EXPORT void enif_rwlock_rwlock(ErlNifRWLock *l)
{
    UNTIL(pthread_rwlock_trywrlock(&l->lock) == 0);
    pthread_rwlock_wrlock(&l->lock);
}
EXPORT void enif_rwlock_runlock(ErlNifRWLock *l) { pthread_rwlock_unlock(&l->lock); }
EXPORT void enif_rwlock_rwunlock(ErlNifRWLock *l) { pthread_rwlock_unlock(&l->lock); }
EXPORT char *enif_rwlock_name(ErlNifRWLock *l) { return l ? l->name : NULL; }

/* ---- threads */

struct ErlDrvTid_ {
    pthread_t thread;
    char *name;
    void *(*run)(void *);
    void *argument, *answer;
    bool ended;
    pthread_mutex_t lock;
    pthread_cond_t end;
};
static _Thread_local struct ErlDrvTid_ *this_thread;

static void ended(void *at)
{
    struct ErlDrvTid_ *t = at;
    pthread_mutex_lock(&t->lock);
    t->ended = true;
    pthread_cond_broadcast(&t->end);
    pthread_mutex_unlock(&t->lock);
}
static void *begin(void *at)
{
    struct ErlDrvTid_ *t = this_thread = at;
    pthread_cleanup_push(ended, t);
    t->answer = t->run(t->argument);
    pthread_cleanup_pop(1);
    return t->answer;
}
EXPORT ErlNifThreadOpts *enif_thread_opts_create(char *name)
{
    (void)name;
    ErlNifThreadOpts *o = malloc(sizeof *o);
    if (o) o->suggested_stack_size = -1;
    return o;
}
EXPORT void enif_thread_opts_destroy(ErlNifThreadOpts *o) { free(o); }
EXPORT int enif_thread_create(char *name, ErlNifTid *to, void *(*run)(void *), void *argument, ErlNifThreadOpts *o)
{
    struct ErlDrvTid_ *t = calloc(1, sizeof *t);
    if (!t) return ENOMEM;
    t->name = named(name), t->run = run, t->argument = argument;
    pthread_mutex_init(&t->lock, NULL);
    pthread_cond_init(&t->end, NULL);
    pthread_attr_t how;
    pthread_attr_init(&how);
    /* Given in kilowords. */
    if (o && o->suggested_stack_size > 0) {
        size_t page = (size_t)sysconf(_SC_PAGESIZE), size = ((size_t)o->suggested_stack_size * 1024 * sizeof(void *) + page - 1) / page * page;
        pthread_attr_setstacksize(&how, size < PTHREAD_STACK_MIN ? PTHREAD_STACK_MIN : size);
    }
    *to = t;
    int code = pthread_create(&t->thread, &how, begin, t);
    pthread_attr_destroy(&how);
    if (code) free(t->name), free(t);
    return code;
}
EXPORT ErlNifTid enif_thread_self(void)
{
    if (!this_thread) {
        this_thread = calloc(1, sizeof *this_thread);
        if (!this_thread) abort();
        this_thread->thread = pthread_self();
    }
    return this_thread;
}
EXPORT int enif_equal_tids(ErlNifTid a, ErlNifTid b) { return a == b; }
EXPORT char *enif_thread_name(ErlNifTid t) { return t ? t->name : NULL; }
EXPORT void enif_thread_exit(void *answer)
{
    if (this_thread) this_thread->answer = answer;
    pthread_exit(answer);
}
EXPORT int enif_thread_join(ErlNifTid t, void **answer)
{
    if (on_seat()) {
        pthread_mutex_lock(&t->lock);
        while (!t->ended) {
            wait_a_little(&t->end, &t->lock);
            pthread_mutex_unlock(&t->lock);
            serve_strangers();
            pthread_mutex_lock(&t->lock);
        }
        pthread_mutex_unlock(&t->lock);
    }
    void *said;
    int code = pthread_join(t->thread, &said);
    if (code) return code;
    if (answer) *answer = said;
    pthread_mutex_destroy(&t->lock);
    pthread_cond_destroy(&t->end);
    free(t->name);
    free(t);
    return 0;
}
/* 1 on a scheduler, 2 and 3 on those for functions that compute or wait for long. */
static _Thread_local int thread_type = 1;
void vm_nif_thread_type(int type) { thread_type = type; }
EXPORT int enif_thread_type(void) { return on_seat() ? thread_type : 0; }

/* What is kept for each thread. There may be more keys than the system has, so that has one only: for all that a thread keeps. */
struct Kept { int room; void *of[]; };
static pthread_key_t kept_key;
static pthread_once_t kept_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t keys_lock = PTHREAD_MUTEX_INITIALIZER;
static bool *keys;
static int key_count;
static void make_kept_key(void) { if (pthread_key_create(&kept_key, free)) abort(); }

EXPORT int enif_tsd_key_create(char *name, ErlNifTSDKey *to)
{
    (void)name;
    pthread_once(&kept_once, make_kept_key);
    pthread_mutex_lock(&keys_lock);
    int i = 0;
    while (i < key_count && keys[i]) i++;
    if (i == key_count) {
        int room = key_count ? 2 * key_count : 32;
        bool *more = realloc(keys, (size_t)room * sizeof *keys);
        if (!more) abort();
        memset(more + key_count, 0, (size_t)(room - key_count) * sizeof *more);
        keys = more, key_count = room;
    }
    keys[i] = true;
    *to = i;
    pthread_mutex_unlock(&keys_lock);
    return 0;
}
EXPORT void enif_tsd_key_destroy(ErlNifTSDKey k)
{
    pthread_mutex_lock(&keys_lock);
    if (k >= 0 && k < key_count) keys[k] = false;
    pthread_mutex_unlock(&keys_lock);
}
EXPORT void enif_tsd_set(ErlNifTSDKey k, void *data)
{
    struct Kept *all = pthread_getspecific(kept_key);
    if (!all || k >= all->room) {
        if (!data) return;
        int old = all ? all->room : 0, room = 32;
        while (room <= k) room *= 2;
        all = realloc(all, sizeof *all + (size_t)room * sizeof *all->of);
        if (!all) abort();
        memset(all->of + old, 0, (size_t)(room - old) * sizeof *all->of);
        all->room = room;
        pthread_setspecific(kept_key, all);
    }
    all->of[k] = data;
}
EXPORT void *enif_tsd_get(ErlNifTSDKey k)
{
    struct Kept *all = pthread_getspecific(kept_key);
    return all && k < all->room ? all->of[k] : NULL;
}

/* ---- the system */

static ErlNifSysInfo about = {3, 3, "", "", 1, 1, 1, 1, 2, 17, 1};
/* What this runtime system says it is. */
void vm_nif_about(const char *erts, const char *otp, int minor)
{
    about.erts_version = named(erts);
    about.otp_release = named(otp);
    about.nif_minor_version = minor;
}
int interface_minor(void) { return about.nif_minor_version; }
EXPORT void enif_system_info(ErlNifSysInfo *to, size_t size) { memcpy(to, &about, size < sizeof about ? size : sizeof about); }

EXPORT int enif_getenv(const char *key, char *value, size_t *size)
{
    struct Question q = {.what = ASK_VARIABLE, .a = {(Word)key, strlen(key)}};
    ask(&q);
    size_t n = q.a[1] - 1, room = *size - 1;
    /* The manual says that the size becomes the one needed, but OTP answers this one. */
    *size = room;
    if (!q.a[1]) return -1;
    char *found = (char *)q.a[0];
    if (n <= room) memcpy(value, found, n), value[n] = 0, *size = n;
    free(found);
    return n > room;
}

static const int64_t units[] = {1, 1000, 1000000, 1000000000};
static int64_t in_unit(int64_t ns, int unit)
{
    if (unit < 0 || unit > 3) return INT64_MIN;
    int64_t by = 1000000000 / units[unit], n = ns / by;
    return ns % by < 0 ? n - 1 : n;
}
/* A single-scheduler test host lends its current sample to callbacks on
 * this thread. A zero sample drops the loan. OS waits and other threads
 * (including threads created by an external library) keep their clocks. */
static _Thread_local int64_t manual_steady, manual_wall;
void vm_nif_manual_clock(int64_t steady, int64_t wall)
{
    manual_steady = steady;
    manual_wall = wall;
}
static int64_t clock_of(clockid_t c)
{
    if (unlikely(manual_steady != 0))
        return c == CLOCK_REALTIME ? manual_wall : c == CLOCK_PROCESS_CPUTIME_ID ? 0 : manual_steady;
#ifdef __APPLE__
    return (int64_t)clock_gettime_nsec_np(c);
#else
    struct timespec t;
    clock_gettime(c, &t);
    return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
#endif
}
/* The clock of the engine, which does not run while the machine sleeps. */
#ifdef __APPLE__
#define STEADY CLOCK_UPTIME_RAW
#else
#define STEADY CLOCK_MONOTONIC
#endif
/* The engine asks for the first `many` of these: the steady clock, that on the wall, and how long processors have worked for this program. */
void vm_nif_clock(int64_t *to, size_t n, uint32_t many)
{
    static const clockid_t all[] = {STEADY, CLOCK_REALTIME, CLOCK_PROCESS_CPUTIME_ID};
    for (uint32_t i = 0; i < many && i < n; i++) to[i] = clock_of(all[i]);
}
/* What OTP answers for the functions of math, to the last bit. The order is that of Curve in maths.blood. */
double vm_nif_curve(uint32_t f, double x, double y)
{
    static double (*const all[])(double) = {sin, cos, tan, asin, acos, atan, sinh, cosh, tanh, asinh, acosh, atanh, exp, log, log2, log10, erf, erfc};
    enum { SO_MANY = sizeof all / sizeof *all };
    return f < SO_MANY ? all[f](x) : f == SO_MANY ? atan2(x, y) : pow(x, y);
}
int64_t steady_now(void) { return clock_of(STEADY); }
EXPORT ErlNifTime enif_monotonic_time(int unit) { return in_unit(clock_of(STEADY), unit); }
EXPORT ErlNifTime enif_time_offset(int unit) { return in_unit(clock_of(CLOCK_REALTIME) - clock_of(STEADY), unit); }
EXPORT ErlNifTime enif_convert_time_unit(ErlNifTime t, int from, int to)
{
    if (from < 0 || from > 3 || to < 0 || to > 3) return INT64_MIN;
    if (units[to] >= units[from]) return t * (units[to] / units[from]);
    int64_t by = units[from] / units[to], n = t / by;
    return t % by < 0 ? n - 1 : n;
}

EXPORT void *enif_dlopen(const char *path, void (*failed)(void *, const char *), void *argument)
{
    /* The path is one without its ending, and a library that has functions for Erlang is told where ours are, as in OTP. */
    char *whole = malloc(strlen(path) + 4);
    if (!whole) abort();
    void *handle = open_file_of(strcat(strcpy(whole, path), ".so"));
    free(whole);
    if (!handle) {
        if (failed) failed(argument, dlerror());
        return NULL;
    }
    void *(*begin)(void) = (void *(*)(void))dlsym(handle, "nif_init");
    if (begin) begin();
    return handle;
}
EXPORT void *enif_dlsym(void *handle, const char *name, void (*failed)(void *, const char *), void *argument)
{
    dlerror();
    void *at = dlsym(handle, name);
    const char *e = at ? NULL : dlerror();
    if (e && failed) failed(argument, e);
    return at;
}

EXPORT int enif_set_option(ErlNifEnv *env, int option, ...)
{
    if (!env || !env->library || !env->library->begins) return EINVAL;
    va_list args;
    va_start(args, option);
    int code = 0;
    switch (option) {
    case ERL_NIF_OPT_DELAY_HALT:
        if (env->library->delay_halt) code = EINVAL;
        env->library->delay_halt = true;
        break;
    case ERL_NIF_OPT_ON_HALT:
        if (env->library->on_halt || !(env->library->on_halt = va_arg(args, void (*)(void *)))) code = EINVAL;
        break;
    case ERL_NIF_OPT_ON_UNLOAD_THREAD:
        if (env->library->on_unload_thread || !(env->library->on_unload_thread = va_arg(args, void (*)(void *)))) code = EINVAL;
        break;
    default: code = EINVAL;
    }
    va_end(args);
    return code;
}

/* A list of tuples of the distribution. There is no cache of atoms for libraries here. */
EXPORT int enif_get_atom_cache_index(ErlNifEnv *env, ERL_NIF_TERM t, unsigned *index)
{
    if (!enif_is_atom(env, t)) return 0;
    *index = (unsigned)((shown(t) >> 4) % 2048);
    return 1;
}
EXPORT unsigned enif_max_atom_cache_index(void) { return 2047; }

/* ---- vectors and queues of bytes. Each piece is a copy with a count, because terms do not last. */

struct Bytes { _Atomic int count; size_t size; unsigned char at[]; };
static struct Bytes *bytes_copy(const void *from, size_t size)
{
    struct Bytes *b = malloc(sizeof *b + size);
    if (!b) abort();
    b->count = 1, b->size = size;
    memcpy(b->at, from, size);
    return b;
}
static void bytes_done(struct Bytes *b) { if (b && --b->count == 0) free(b); }

enum { GIVEN = 1 };
#define PIECES (sizeof ((ErlNifIOVec *)NULL)->small_iov / sizeof(SysIOVec))

/* Empty pieces are left out. What does not fit into the vector of the caller goes into a new one, which belongs to the environment. */
EXPORT int enif_inspect_iovec(ErlNifEnv *env, size_t most, ERL_NIF_TERM list, ERL_NIF_TERM *rest, ErlNifIOVec **to)
{
    int n = 0;
    size_t taken = 0, total = 0;
    ERL_NIF_TERM t = list;
    unsigned char *at;
    size_t size;
    struct enif_environment_t *memory = env ? env : (shown(list) & 7) == CONS && !(shown(list) & LITERAL) ? home(list) : NULL;
    /* One is taken even if none was allowed, as OTP does. */
    for (; (shown(t) & 7) == CONS && (!taken || taken < most); taken++) {
        if (!bytes_of(memory, beside(t, object(t)[0]), &at, &size, true)) return 0;
        total += size, n += size > 0;
        t = beside(t, object(t)[1]);
    }
    if ((shown(t) & 7) != CONS && shown(t) != NIL) return 0;
    ErlNifIOVec *v = *to;
    if (v && (size_t)n < PIECES) v->iov = v->small_iov, v->ref_bins = v->small_ref_bin, v->flags = GIVEN;
    else {
        size_t room = sizeof *v + (size_t)n * (sizeof *v->iov + sizeof *v->ref_bins);
        v = env ? piece(env, room) : malloc(room);
        if (!v) abort();
        v->iov = (SysIOVec *)(v + 1), v->ref_bins = (void **)(v->iov + n), v->flags = 0;
        *to = v;
    }
    v->iovcnt = n, v->size = total;
    t = list;
    for (int i = 0; taken--; t = beside(t, object(t)[1])) {
        bytes_of(memory, beside(t, object(t)[0]), &at, &size, true);
        if (!size) continue;
        /* Within a call the bytes stay where they are. Without an environment nobody says for how long they are needed. */
        struct Bytes *b = env ? NULL : bytes_copy(at, size);
        v->ref_bins[i] = b;
        v->iov[i++] = (SysIOVec){b ? b->at : at, size};
    }
    *rest = t;
    return 1;
}
EXPORT void enif_free_iovec(ErlNifIOVec *v)
{
    for (int i = 0; i < v->iovcnt; i++) bytes_done(v->ref_bins[i]);
    if (!(v->flags & GIVEN)) free(v);
}

struct erts_io_queue { SysIOVec *iov; struct Bytes **of; size_t first, used, room, size; };
EXPORT ErlNifIOQueue *enif_ioq_create(int options) { return options == 1 ? calloc(1, sizeof(ErlNifIOQueue)) : NULL; }
EXPORT void enif_ioq_destroy(ErlNifIOQueue *q)
{
    for (size_t i = q->first; i < q->used; i++) bytes_done(q->of[i]);
    free(q->iov), free(q->of), free(q);
}
/* `b` belongs to the queue from now on. */
static void append(ErlNifIOQueue *q, struct Bytes *b, unsigned char *at, size_t size)
{
    if (q->used == q->room) {
        if (q->first > q->room / 2) {
            memmove(q->iov, q->iov + q->first, (q->used - q->first) * sizeof *q->iov);
            memmove(q->of, q->of + q->first, (q->used - q->first) * sizeof *q->of);
            q->used -= q->first, q->first = 0;
        } else {
            q->room = q->room * 2 + 8;
            q->iov = realloc(q->iov, q->room * sizeof *q->iov);
            q->of = realloc(q->of, q->room * sizeof *q->of);
            if (!q->iov || !q->of) abort();
        }
    }
    q->iov[q->used] = (SysIOVec){at, size};
    q->of[q->used++] = b;
    q->size += size;
}
EXPORT int enif_ioq_enq_binary(ErlNifIOQueue *q, ErlNifBinary *b, size_t skip)
{
    bool well = skip <= b->size;
    if (b->size > skip) {
        struct Bytes *copy = bytes_copy(b->data + skip, b->size - skip);
        append(q, copy, copy->at, copy->size);
    }
    /* It is used up in any case. */
    free(b->ref_bin);
    b->ref_bin = NULL;
    return well;
}
EXPORT int enif_ioq_enqv(ErlNifIOQueue *q, ErlNifIOVec *v, size_t skip)
{
    if (skip > v->size) return 0;
    for (int i = 0; i < v->iovcnt; i++) {
        size_t size = v->iov[i].iov_len;
        if (size <= skip) {
            skip -= size;
            continue;
        }
        unsigned char *at = (unsigned char *)v->iov[i].iov_base + skip;
        size -= skip, skip = 0;
        struct Bytes *b = v->ref_bins[i];
        if (b) b->count++; else b = bytes_copy(at, size), at = b->at;
        append(q, b, at, size);
    }
    return 1;
}
EXPORT size_t enif_ioq_size(ErlNifIOQueue *q) { return q->size; }
EXPORT int enif_ioq_deq(ErlNifIOQueue *q, size_t n, size_t *left)
{
    if (n > q->size) return 0;
    q->size -= n;
    while (n) {
        SysIOVec *v = &q->iov[q->first];
        if (v->iov_len > n) {
            v->iov_base = (char *)v->iov_base + n, v->iov_len -= n;
            break;
        }
        n -= v->iov_len;
        bytes_done(q->of[q->first++]);
    }
    if (left) *left = q->size;
    return 1;
}
EXPORT SysIOVec *enif_ioq_peek(ErlNifIOQueue *q, int *n)
{
    *n = (int)(q->used - q->first);
    return q->iov + q->first;
}
EXPORT int enif_ioq_peek_head(ErlNifEnv *env, ErlNifIOQueue *q, size_t *size, ERL_NIF_TERM *to)
{
    if (q->first == q->used) return 0;
    SysIOVec *v = &q->iov[q->first];
    if (size) *size = v->iov_len;
    if (to) {
        ErlNifBinary b = {v->iov_len, v->iov_base, NULL, {NULL, NULL}};
        *to = enif_make_binary(env, &b);
    }
    return 1;
}
