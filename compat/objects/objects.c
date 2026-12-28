#include <erl_nif.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static ErlNifResourceType *type;
static void *held;

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    type = enif_open_resource_type(env, NULL, "held", NULL, ERL_NIF_RT_CREATE, NULL);
    if (!type) return 1;
    held = enif_alloc_resource(type, 1);
    return held == NULL;
}

static void unload(ErlNifEnv *env, void *data)
{
    enif_release_resource(held);
}

static ERL_NIF_TERM make(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    return enif_make_resource(env, held);
}

static int same(ErlNifEnv *env, ERL_NIF_TERM term)
{
    void *at;
    return enif_get_resource(env, term, type, &at) && at == held;
}

static ERL_NIF_TERM check(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    return enif_make_int(env, same(env, argv[0]));
}

struct Trial {
    pthread_barrier_t *gate;
    ErlNifEnv *env;
    ERL_NIF_TERM term;
    int seen;
};

static void *convert(void *arg)
{
    struct Trial *t = arg;
    t->env = enif_alloc_env();
    pthread_barrier_wait(t->gate);
    t->term = enif_make_resource(t->env, held);
    t->seen = same(t->env, t->term);
    return NULL;
}

/* Keep the host answering a second thread through the collections. */
static ErlNifTid other;
static _Atomic int done;

static void *pulse(void *unused)
{
    ErlNifEnv *env = enif_alloc_env();
    while (!done) enif_make_atom(env, "pulse");
    enif_free_env(env);
    return NULL;
}

static ERL_NIF_TERM twins(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    pthread_barrier_t gate;
    if (pthread_barrier_init(&gate, NULL, 2)) abort();
    struct Trial t[2] = {{&gate}, {&gate}};
    ErlNifTid id[2];
    for (int i = 0; i < 2; i++)
        if (enif_thread_create("make", &id[i], convert, &t[i], NULL)) abort();
    for (int i = 0; i < 2; i++)
        if (enif_thread_join(id[i], NULL)) abort();
    pthread_barrier_destroy(&gate);
    ERL_NIF_TERM a = enif_make_copy(env, t[0].term);
    ERL_NIF_TERM b = enif_make_copy(env, t[1].term);
    for (int i = 0; i < 2; i++) enif_free_env(t[i].env);
    if (enif_thread_create("pulse", &other, pulse, NULL, NULL)) abort();
    return enif_make_tuple4(env, enif_make_int(env, t[0].seen), enif_make_int(env, t[1].seen), a, b);
}

/* Start the thread before the dynamic loader can hold its own locks. */
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ready = PTHREAD_COND_INITIALIZER;
static int request, answer;

static void *serve(void *unused)
{
    ErlNifEnv *env = enif_alloc_env();
    pthread_mutex_lock(&lock);
    while (answer < 3) {
        while (answer == request) pthread_cond_wait(&ready, &lock);
        pthread_mutex_unlock(&lock);
        enif_make_atom(env, "worker_answer");
        pthread_mutex_lock(&lock);
        answer++;
        pthread_cond_broadcast(&ready);
    }
    pthread_mutex_unlock(&lock);
    enif_free_env(env);
    return NULL;
}

void ask_worker(const char *place)
{
    struct timespec end;
    clock_gettime(CLOCK_REALTIME, &end);
    end.tv_sec++;
    pthread_mutex_lock(&lock);
    request++;
    pthread_cond_broadcast(&ready);
    while (answer != request && !pthread_cond_timedwait(&ready, &lock, &end)) {}
    dprintf(1, "worker %s %s\n", place, answer == request ? "answered" : "blocked");
    pthread_mutex_unlock(&lock);
}

static ERL_NIF_TERM worker(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    pthread_t thread;
    if (pthread_create(&thread, NULL, serve, NULL)) abort();
    pthread_detach(thread);
    ask_worker("control");
    done = 1;
    if (enif_thread_join(other, NULL)) abort();
    return enif_make_int(env, 1);
}

static ErlNifFunc functions[] = {
    {"twins", 0, twins},
    /* This ordinary scheduler cannot park until the host answers. */
    {"worker", 0, worker},
    {"make", 0, make},
    {"check", 1, check}
};
ERL_NIF_INIT(objects, functions, load, NULL, NULL, unload)
