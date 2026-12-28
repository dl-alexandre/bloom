/* Native functions that hold on to a term while others change what it was read from. */
#include <erl_nif.h>
#include <unistd.h>

static void tell(ErlNifEnv *env, ERL_NIF_TERM who)
{
    ErlNifPid to;
    if (!enif_get_local_pid(env, who, &to)) return;
    ErlNifEnv *own = enif_alloc_env();
    enif_send(env, &to, own, enif_make_atom(own, "inside"));
    enif_free_env(own);
}

/* A long call: says that it is in it, sleeps and answers its argument. */
static ERL_NIF_TERM hold(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    int ms;
    if (!enif_get_int(env, argv[2], &ms)) return enif_make_badarg(env);
    tell(env, argv[1]);
    usleep((useconds_t)ms * 1000);
    return argv[0];
}

/* Sleeps and then sends its argument on, from the call itself. */
static ERL_NIF_TERM pass_on(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    int ms;
    ErlNifPid to;
    if (!enif_get_int(env, argv[2], &ms) || !enif_get_local_pid(env, argv[1], &to)) return enif_make_badarg(env);
    usleep((useconds_t)ms * 1000);
    ERL_NIF_TERM late = enif_make_tuple2(env, enif_make_atom(env, "late"), argv[0]);
    return enif_make_int(env, enif_send(env, &to, NULL, late));
}

/* Goes on so many times, each in a new slice, with the term as an argument. */
static ERL_NIF_TERM often(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    int left;
    if (!enif_get_int(env, argv[2], &left)) return enif_make_badarg(env);
    if (left == 1999) tell(env, argv[1]);
    if (left == 0) return argv[0];
    usleep(100);
    ERL_NIF_TERM next[3] = {argv[0], argv[1], enif_make_int(env, left - 1)};
    return enif_schedule_nif(env, "often", 0, often, 3, next);
}

static ErlNifFunc functions[] = {
    {"hold", 3, hold, ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"pass_on", 3, pass_on, ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"often", 3, often},
};

ERL_NIF_INIT(holders_nif, functions, NULL, NULL, NULL, NULL)
