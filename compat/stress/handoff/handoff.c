/* Hold a native frame open until an ordinary scheduler answers. */
#include <erl_nif.h>
#include <stdatomic.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>

static _Atomic int released;
static ErlNifResourceType *type;

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    type = enif_open_resource_type(env, NULL, "sample", NULL, ERL_NIF_RT_CREATE, NULL);
    return type ? 0 : -1;
}

static ERL_NIF_TERM release(ErlNifEnv *e, int n, const ERL_NIF_TERM a[])
{
    atomic_store(&released, 1);
    return enif_make_int(e, enif_thread_type());
}

static ERL_NIF_TERM resume(ErlNifEnv *e, int n, const ERL_NIF_TERM a[])
{
    int *value;
    if (!enif_get_resource(e, a[1], type, (void **)&value)) return enif_make_badarg(e);
    return enif_make_tuple3(e, enif_make_int(e, *value), enif_make_int(e, enif_thread_type()), a[0]);
}

static ERL_NIF_TERM wait_for_reply(ErlNifEnv *e, int n, const ERL_NIF_TERM a[])
{
    ErlNifPid p;
    if (!enif_get_local_pid(e, a[0], &p)) return enif_make_badarg(e);
    atomic_store(&released, 0);
    if (!enif_send(e, &p, NULL, enif_make_atom(e, "entered"))) return enif_make_badarg(e);
    for (int i = 0; !atomic_load(&released); ++i) {
        if (i == 10000) return enif_make_atom(e, "timed_out");
        usleep(1000);
    }
    int *v = enif_alloc_resource(type, sizeof *v);
    *v = enif_thread_type();
    ERL_NIF_TERM args[] = {a[1], enif_make_resource(e, v)};
    enif_release_resource(v);
    return enif_schedule_nif(e, "resume", 0, resume, 2, args);
}

static ERL_NIF_TERM noop(ErlNifEnv *e, int n, const ERL_NIF_TERM a[]) { return a[0]; }

static ErlNifFunc functions[] = {
    {"cpu", 2, wait_for_reply, ERL_NIF_DIRTY_JOB_CPU_BOUND},
    {"io", 2, wait_for_reply, ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"release", 0, release, 0},
    {"noop", 1, noop, ERL_NIF_DIRTY_JOB_CPU_BOUND}
};
ERL_NIF_INIT(handoff, functions, load, NULL, NULL, NULL)
