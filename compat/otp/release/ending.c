#include <erl_nif.h>
#include <stdio.h>

static ErlNifResourceType *type;

static void down(ErlNifEnv *env, void *at, ErlNifPid *pid, ErlNifMonitor *m) {}

static void ends(ErlNifEnv *env, void *at)
{
    ErlNifMonitor m;
    int code = enif_monitor_process(env, at, at, &m);
    printf("monitor %d\n", code);
    fflush(stdout);
    if (!code) enif_demonitor_process(env, at, &m);
}

static void released(ErlNifEnv *env, void *at)
{
    puts("released");
    fflush(stdout);
}

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    int fail;
    if (!enif_get_int(env, info, &fail)) return 2;
    ErlNifResourceTypeInit init = {.dtor = fail ? released : ends, .down = down};
    type = enif_open_resource_type_x(env, "ending", &init, ERL_NIF_RT_CREATE, NULL);
    if (!type) return 2;
    if (fail) {
        void *at = enif_alloc_resource(type, 1);
        enif_make_resource(env, at);
        enif_release_resource(at);
        puts("made");
        fflush(stdout);
    }
    return fail;
}

static ERL_NIF_TERM make(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    ErlNifPid *pid = enif_alloc_resource(type, sizeof *pid);
    enif_self(env, pid);
    enif_release_resource(pid);
    return enif_make_atom(env, "ok");
}

static ErlNifFunc functions[] = {{"make", 0, make, 0}};
ERL_NIF_INIT(ending, functions, load, NULL, NULL, NULL)
