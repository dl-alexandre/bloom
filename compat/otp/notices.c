/* Libraries for notices.erl, with threads of their own. One source, compiled in several ways: without a flag it is `notices`,
 * with -DCHURN it is `notices_churn`, which is upgraded and removed all the time (-DNO_DOWN: without a down callback),
 * and with -DOF_FALSE it is the library of the module `false`. */
#include <erl_nif.h>
#include <stdatomic.h>
#include <pthread.h>
#include <stdint.h>
#include <unistd.h>

static ERL_NIF_TERM ok(ErlNifEnv *env) { return enif_make_atom(env, "ok"); }
static _Atomic int *counter_at(ErlNifEnv *env, ERL_NIF_TERM t)
{
    ErlNifUInt64 at = 0;
    enif_get_uint64(env, t, &at);
    return (_Atomic int *)(uintptr_t)at;
}

#if defined CHURN
enum { TYPES = 8 };
static ErlNifResourceType *kinds[TYPES], *watching;
struct Counted { _Atomic int *count; };
static void ends(ErlNifEnv *env, void *at)
{
    (void)env;
    struct Counted *c = at;
    /* Long enough for an upgrade to come by while another thread is here. */
    usleep(50);
    atomic_fetch_add(c->count, 1);
}
static void called(ErlNifEnv *env, void *at, void *data) { (void)env, (void)at, ++*(int *)data; }
#ifndef NO_DOWN
static void told(ErlNifEnv *env, void *at, ErlNifPid *pid, ErlNifMonitor *m) { (void)env, (void)pid, (void)m, atomic_fetch_add(((struct Counted *)at)->count, 1000); }
#endif
static void *made(ErlNifResourceType *type, _Atomic int *count)
{
    struct Counted *c = enif_alloc_resource(type, sizeof *c);
    c->count = count;
    return c;
}
/* Resources as numbers, for the other library to give back. */
static ERL_NIF_TERM give(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int n = 0;
    enif_get_int(env, argv[0], &n);
    ERL_NIF_TERM list = enif_make_list(env, 0);
    for (int i = 0; i < n; i++) list = enif_make_list_cell(env, enif_make_uint64(env, (uintptr_t)made(kinds[i % TYPES], counter_at(env, argv[1]) + i)), list);
    return list;
}
static ERL_NIF_TERM term_of(ErlNifEnv *env, void *at)
{
    ERL_NIF_TERM t = enif_make_resource(env, at);
    enif_release_resource(at);
    return t;
}
static ERL_NIF_TERM thing(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) { return (void)argc, term_of(env, made(kinds[0], counter_at(env, argv[0]))); }
static ERL_NIF_TERM watch(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    ErlNifPid pid;
    ErlNifMonitor m;
    enif_get_local_pid(env, argv[0], &pid);
    void *at = made(watching, counter_at(env, argv[1]));
    int code = enif_monitor_process(env, at, &pid, &m);
    return enif_make_tuple2(env, enif_make_int(env, code), term_of(env, at));
}
static int begin(ErlNifEnv *env)
{
    static const char *const names[TYPES] = {"t0", "t1", "t2", "t3", "t4", "t5", "t6", "t7"};
    ErlNifResourceTypeInit does = {.dtor = ends, .members = 4, .dyncall = called};
    for (int i = 0; i < TYPES; i++)
        if (!(kinds[i] = enif_init_resource_type(env, names[i], &does, ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, NULL))) return 1;
#ifndef NO_DOWN
    does.down = told;
#endif
    watching = enif_init_resource_type(env, "watching", &does, ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, NULL);
    return !watching;
}
static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info) { return (void)data, (void)info, begin(env); }
static int upgrade(ErlNifEnv *env, void **data, void **old, ERL_NIF_TERM info) { return (void)data, (void)old, (void)info, begin(env); }
static ErlNifFunc functions[] = {{"give", 2, give, 0}, {"thing", 1, thing, 0}, {"watch", 2, watch, 0}};
ERL_NIF_INIT(notices_churn, functions, load, NULL, upgrade, NULL)

#elif defined OF_FALSE
static ErlNifResourceType *things;
static int way;
static void ends(ErlNifEnv *env, void *at) { (void)env, atomic_fetch_add(*(_Atomic int **)at, 1); }
static int begin(ErlNifEnv *env)
{
    ErlNifResourceFlags tried;
    things = enif_open_resource_type(env, NULL, "thing", ends, ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, &tried);
    way = tried;
    return !things;
}
static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info) { return (void)data, (void)info, begin(env); }
static int upgrade(ErlNifEnv *env, void **data, void **old, ERL_NIF_TERM info) { return (void)data, (void)old, (void)info, begin(env); }
static ERL_NIF_TERM tried(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc, (void)argv;
    return enif_make_atom(env, way == ERL_NIF_RT_CREATE ? "create" : "takeover");
}
static ERL_NIF_TERM thing(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    _Atomic int **at = enif_alloc_resource(things, sizeof *at);
    *at = counter_at(env, argv[0]);
    ERL_NIF_TERM t = enif_make_resource(env, at);
    enif_release_resource(at);
    return t;
}
static ErlNifFunc functions[] = {{"tried", 0, tried, 0}, {"thing", 1, thing, 0}};
ERL_NIF_INIT(false, functions, load, NULL, upgrade, NULL)

#else
static ErlNifResourceType *tellers, *shared, *long_named;
/* The thread of the round, which `join` waits for. */
static ErlNifTid thread;

/* Just the worker and the Erlang caller, once each before the join. */
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ready = PTHREAD_COND_INITIALIZER;
static int arrived;
static void meet(void)
{
    pthread_mutex_lock(&lock);
    if (++arrived == 2) pthread_cond_signal(&ready);
    else while (arrived != 2) pthread_cond_wait(&ready, &lock);
    pthread_mutex_unlock(&lock);
}
static ERL_NIF_TERM barrier(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc, (void)argv;
    meet();
    return ok(env);
}

static ERL_NIF_TERM join(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) { return (void)argc, (void)argv, enif_thread_join(thread, NULL), ok(env); }
static void started(void *(*run)(void *), void *with)
{
    arrived = 0;
    if (enif_thread_create("notices", &thread, run, with, NULL)) _exit(70);
}

/* One counter per resource, including the sixteen of each upgrade. */
enum { ROUNDS = 1000, TELLERS = 4, SHARED = TELLERS + ROUNDS, CHURNED = SHARED + ROUNDS };
static _Atomic int counters[CHURNED + 16 * ROUNDS];
static ERL_NIF_TERM counter(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int i = 0;
    enif_get_int(env, argv[0], &i);
    if (i < 0 || i >= CHURNED + 16 * ROUNDS) return enif_make_badarg(env);
    return enif_make_uint64(env, (uintptr_t)&counters[i]);
}
static ERL_NIF_TERM count(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) { return (void)argc, enif_make_int(env, atomic_load(counter_at(env, argv[0]))); }

/* A thread asks to be told of the end of a process while that ends. */
struct Teller { ErlNifPid tell, about; int round; };
static void teller_ends(ErlNifEnv *env, void *at)
{
    (void)env;
    atomic_fetch_add(&counters[TELLERS + ((struct Teller *)at)->round], 1);
}
static void told(ErlNifEnv *env, void *at, ErlNifPid *pid, ErlNifMonitor *m)
{
    (void)pid;
    struct Teller *t = at;
    ErlNifEnv *own = enif_alloc_env();
    enif_send(env, &t->tell, own, enif_make_tuple3(own, enif_make_atom(own, "down"), enif_make_int(own, t->round), enif_make_monitor_term(own, m)));
    enif_free_env(own);
}
static void *monitoring(void *at)
{
    struct Teller *t = at;
    ErlNifMonitor m;
    meet();
    int code = enif_monitor_process(NULL, t, &t->about, &m);
    ErlNifEnv *own = enif_alloc_env();
    /* The callback can run before this thread returns. Compare the two references in Erlang. */
    ERL_NIF_TERM result = code ? enif_make_int(own, code) : enif_make_monitor_term(own, &m);
    enif_send(NULL, &t->tell, own, enif_make_tuple3(own, enif_make_atom(own, "monitored"), enif_make_int(own, t->round), result));
    enif_free_env(own);
    return NULL;
}
static ERL_NIF_TERM monitor_aside(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    struct Teller *t = enif_alloc_resource(tellers, sizeof *t);
    enif_self(env, &t->tell);
    enif_get_local_pid(env, argv[0], &t->about);
    enif_get_int(env, argv[1], &t->round);
    ERL_NIF_TERM made = enif_make_resource(env, t);
    enif_release_resource(t);
    started(monitoring, t);
    return made;
}

/* A thread gives the last use of a resource back while its process ends. */
static struct { _Atomic int told; int wait; void *resource; } slots[ROUNDS];
static _Atomic int wrong;
struct Shared { int slot; };
static void shared_ends(ErlNifEnv *env, void *at) { (void)env, atomic_fetch_add(&counters[SHARED + ((struct Shared *)at)->slot], 1); }
static void shared_told(ErlNifEnv *env, void *at, ErlNifPid *pid, ErlNifMonitor *m)
{
    (void)env, (void)pid, (void)m;
    int slot = ((struct Shared *)at)->slot;
    if (slot < 0 || slot >= ROUNDS || atomic_fetch_add(&slots[slot].told, 1) || atomic_load(&counters[SHARED + slot])) { atomic_fetch_add(&wrong, 1); return; }
    usleep(20);
    if (atomic_load(&counters[SHARED + slot])) atomic_fetch_add(&wrong, 1);
}
static void *releasing(void *at)
{
    int slot = (int)(intptr_t)at;
    meet();
    usleep(slots[slot].wait);
    enif_release_resource(slots[slot].resource);
    return NULL;
}
static ERL_NIF_TERM release_aside(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    ErlNifPid pid;
    ErlNifMonitor m;
    int slot = 0, wait = 0;
    enif_get_local_pid(env, argv[0], &pid);
    enif_get_int(env, argv[1], &slot);
    enif_get_int(env, argv[2], &wait);
    struct Shared *s = enif_alloc_resource(shared, sizeof *s);
    s->slot = slot;
    slots[slot].wait = wait, slots[slot].resource = s;
    int code = enif_monitor_process(env, s, &pid, &m);
    started(releasing, (void *)(intptr_t)slot);
    return enif_make_int(env, code);
}
static ERL_NIF_TERM violations(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) { return (void)argc, (void)argv, enif_make_int(env, atomic_load(&wrong)); }

/* A thread gives back resources of the library that changes meanwhile. */
static void *given[64];
static unsigned given_count;
static void *releasing_all(void *unused)
{
    (void)unused;
    meet();
    for (unsigned i = 0; i < given_count; i++) enif_release_resource(given[i]);
    return NULL;
}
static ERL_NIF_TERM release_all(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    ERL_NIF_TERM list = argv[0], head;
    ErlNifUInt64 at;
    for (given_count = 0; given_count < 64 && enif_get_list_cell(env, list, &head, &list) && enif_get_uint64(env, head, &at); given_count++) given[given_count] = (void *)(uintptr_t)at;
    started(releasing_all, NULL);
    return ok(env);
}

static ERL_NIF_TERM dynamic(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int calls = 0;
    int code = enif_dynamic_resource_call(env, argv[0], argv[1], argv[2], &calls);
    return enif_make_tuple2(env, enif_make_int(env, code), enif_make_int(env, calls));
}
static void long_called(ErlNifEnv *env, void *at, void *data) { (void)env, (void)at, (void)data; }
/* A type whose name is no atom. OTP may not even open it. */
static ERL_NIF_TERM long_name(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc, (void)argv;
    if (long_named) {
        void *at = enif_alloc_resource(long_named, 1);
        ERL_NIF_TERM t = enif_make_resource(env, at);
        enif_release_resource(at);
        if (!enif_dynamic_resource_call(env, enif_make_atom(env, "notices"), ok(env), t, NULL)) return enif_make_atom(env, "called");
    }
    return enif_make_atom(env, "refused");
}
static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    (void)data, (void)info;
    static char name[301];
    for (int i = 0; i < 300; i++) name[i] = 'n';
    ErlNifResourceTypeInit does = {.down = told, .dtor = teller_ends, .members = 3};
    tellers = enif_init_resource_type(env, "teller", &does, ERL_NIF_RT_CREATE, NULL);
    does.down = shared_told, does.dtor = shared_ends;
    shared = enif_init_resource_type(env, "shared", &does, ERL_NIF_RT_CREATE, NULL);
    ErlNifResourceTypeInit called = {.members = 4, .dyncall = long_called};
    long_named = enif_init_resource_type(env, name, &called, ERL_NIF_RT_CREATE, NULL);
    return !tellers || !shared;
}
static ErlNifFunc functions[] = {{"barrier", 0, barrier, 0}, {"join", 0, join, 0}, {"counter", 1, counter, 0}, {"count", 1, count, 0}, {"monitor_aside", 2, monitor_aside, 0},
    {"release_aside", 3, release_aside, 0}, {"violations", 0, violations, 0}, {"release_all", 1, release_all, 0}, {"dynamic", 3, dynamic, 0}, {"long_name", 0, long_name, 0}};
ERL_NIF_INIT(notices, functions, load, NULL, NULL, NULL)
#endif
