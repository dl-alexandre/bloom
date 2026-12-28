#include <erl_nif.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <unistd.h>

static ErlNifEnv *saved;
static _Atomic int halting;

static void *question(void *unused)
{
    ErlNifEnv *env = enif_alloc_env();
    enif_make_atom(env, "outside_question");
    enif_free_env(env);
    puts("answered");
    fflush(stdout);
    return NULL;
}

/* A raw join cannot answer for the other thread. The host has to do it. */
int ask_host(void)
{
    if (saved) return 0;
    pthread_t worker;
    return pthread_create(&worker, NULL, question, NULL) || pthread_join(worker, NULL);
}

static void last(void *unused)
{
    puts("on_halt");
    fflush(stdout);
    halting = 1;
}

/* The argument says which test: a pid, `late`, or nothing. */
static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    ErlNifPid to;
    if (enif_is_identical(info, enif_make_atom(env, "late")))
        return enif_set_option(env, ERL_NIF_OPT_ON_HALT, last) || enif_set_option(env, ERL_NIF_OPT_DELAY_HALT);
    if (!enif_get_local_pid(env, info, &to)) return 0;
    if (enif_set_option(env, ERL_NIF_OPT_ON_HALT, last)) return 1;
    if (!enif_send(env, &to, NULL, enif_make_atom(env, "loading"))) return 1;
    /* Let the host finish its first queue service before asking. */
    usleep(300000);
    return ask_host();
}

static ERL_NIF_TERM wait_halt(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    ErlNifPid to;
    if (!enif_get_local_pid(env, argv[0], &to)) return enif_make_badarg(env);
    /* From in here, so that the caller's turn does not end before the halt. */
    enif_send(env, &to, NULL, enif_make_atom(env, "waiting"));
    for (int i = 0; i < 5000 && !halting; i++) usleep(1000);
    return enif_make_atom(env, "ok");
}

/* Keeps the system alive until the late library has been told, or too long. */
static ERL_NIF_TERM delay(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    ErlNifPid to;
    if (!enif_get_local_pid(env, argv[0], &to)) return enif_make_badarg(env);
    /* Only from in here: now the halt waits for this call. */
    enif_send(env, &to, NULL, enif_make_atom(env, "delaying"));
    for (int i = 0; i < 1500 && access("late_told", F_OK); i++) usleep(1000);
    return enif_make_atom(env, "ok");
}

struct Send { ErlNifPid to; int sent; };
static void *send(void *arg)
{
    struct Send *s = arg;
    ErlNifEnv *env = enif_alloc_env();
    s->sent = enif_send(NULL, &s->to, env, enif_make_atom(env, "hello"));
    enif_free_env(env);
    return NULL;
}

/* What a thread of the library's own is answered when it sends to this process. */
static ERL_NIF_TERM outside(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    struct Send s;
    pthread_t worker;
    if (!enif_get_local_pid(env, argv[0], &s.to) || pthread_create(&worker, NULL, send, &s) || pthread_join(worker, NULL))
        return enif_make_badarg(env);
    return enif_make_int(env, s.sent);
}

static ERL_NIF_TERM keep(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    ERL_NIF_TERM binary;
    saved = enif_alloc_env();
    if (!enif_make_new_binary(saved, 65536, &binary)) return enif_make_badarg(env);
    return enif_make_atom(env, "ok");
}

void clear_saved(void)
{
    enif_free_env(saved);
    puts("cleared");
    fflush(stdout);
}

static ErlNifFunc functions[] = {
    {"keep", 0, keep}, {"outside", 1, outside}, {"wait_halt", 1, wait_halt}, {"delay", 1, delay, ERL_NIF_DIRTY_JOB_IO_BOUND}
};
ERL_NIF_INIT(part, functions, load, NULL, NULL, NULL)
