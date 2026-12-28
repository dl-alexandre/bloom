#include <erl_nif.h>
#include <stdatomic.h>
#include <unistd.h>

static ErlNifMutex *lock;
static ErlNifEnv *box;
static ERL_NIF_TERM saved;
static atomic_int phase;

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    lock = enif_mutex_create("shared");
    return !lock;
}

static ERL_NIF_TERM slow(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    enif_mutex_lock(lock);
    usleep(200);
    ERL_NIF_TERM result = enif_make_atom(env, "done");
    enif_mutex_unlock(lock);
    return result;
}

static ERL_NIF_TERM ordinary(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    enif_mutex_lock(lock);
    enif_mutex_unlock(lock);
    return enif_make_atom(env, "done");
}

/* The waiting call predates the module defining the saved fun. */
static ERL_NIF_TERM wait_fun(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    phase = 1;
    while (phase != 2) usleep(100);
    ErlNifBinary b;
    if (!enif_term_to_binary(box, saved, &b)) return enif_make_badarg(env);
    enif_free_env(box);
    return enif_make_binary(env, &b);
}

static ERL_NIF_TERM ready(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    return enif_make_int(env, phase);
}

static ERL_NIF_TERM put_fun(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    box = enif_alloc_env();
    saved = enif_make_copy(box, argv[0]);
    phase = 2;
    return enif_make_int(env, 2);
}

static ErlNifFunc functions[] = {
    {"slow", 0, slow, ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"ordinary", 0, ordinary, 0},
    {"wait_fun", 0, wait_fun, ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"ready", 0, ready, 0}, {"put_fun", 1, put_fun, 0}
};
ERL_NIF_INIT(pause_calls, functions, load, NULL, NULL, NULL)
