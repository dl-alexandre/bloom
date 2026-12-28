#include <erl_nif.h>

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    int code;
    return enif_get_int(env, info, &code) ? code : -1;
}

static ERL_NIF_TERM ping(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    return enif_make_int(env, 42);
}

static ErlNifFunc functions[] = {{"ping", 0, ping}};
ERL_NIF_INIT(probe_load, functions, load, NULL, NULL, NULL)
