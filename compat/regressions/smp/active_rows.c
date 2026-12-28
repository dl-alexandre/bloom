#include <erl_nif.h>

static int marker;

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    (void)env;
    (void)info;
    *data = &marker;
    return 0;
}

static ERL_NIF_TERM probe(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    (void)argv;
    if (enif_thread_type() != ERL_NIF_THR_DIRTY_CPU_SCHEDULER)
        return enif_make_atom(env, "wrong_scheduler");
    return enif_make_atom(env, enif_priv_data(env) == &marker ? "installed" : "wrong_library");
}

static ErlNifFunc functions[] = {{"probe", 0, probe, ERL_NIF_DIRTY_JOB_CPU_BOUND}};
ERL_NIF_INIT(active_rows, functions, load, NULL, NULL, NULL)
