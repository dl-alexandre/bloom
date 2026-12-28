/* Native functions that take long, of both kinds, and one that goes from kind to kind. */
#include <erl_nif.h>
#include <time.h>
#include <unistd.h>
static long now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000 + t.tv_nsec / 1000000; }
static ERL_NIF_TERM spin(ErlNifEnv *e, int c, const ERL_NIF_TERM a[]) { int ms; if (!enif_get_int(e, a[0], &ms)) return enif_make_badarg(e); long end = now() + ms; while (now() < end) {} return enif_make_tuple2(e, a[0], enif_make_list1(e, a[1])); }
static ERL_NIF_TERM nap(ErlNifEnv *e, int c, const ERL_NIF_TERM a[]) { int ms; if (!enif_get_int(e, a[0], &ms)) return enif_make_badarg(e); usleep(ms * 1000); return enif_make_tuple2(e, a[0], a[1]); }
static ERL_NIF_TERM raises(ErlNifEnv *e, int c, const ERL_NIF_TERM a[]) { usleep(1000); return enif_raise_exception(e, enif_make_tuple2(e, enif_make_atom(e, "raised"), a[0])); }
static ERL_NIF_TERM hops(ErlNifEnv *e, int c, const ERL_NIF_TERM a[])
{
    int n; if (!enif_get_int(e, a[0], &n)) return enif_make_badarg(e);
    if (n == 0) return a[1];
    ERL_NIF_TERM b[2] = {enif_make_int(e, n - 1), enif_make_list_cell(e, enif_make_int(e, enif_thread_type()), a[1])};
    static const int kinds[] = {0, ERL_NIF_DIRTY_JOB_CPU_BOUND, ERL_NIF_DIRTY_JOB_IO_BOUND};
    return enif_schedule_nif(e, "hops", kinds[n % 3], hops, 2, b);
}
static ERL_NIF_TERM tells(ErlNifEnv *e, int c, const ERL_NIF_TERM a[])
{
    ErlNifPid p; if (!enif_get_local_pid(e, a[0], &p)) return enif_make_badarg(e);
    for (int i = 0; i < 10; i++) { ErlNifEnv *m = enif_alloc_env(); enif_send(e, &p, m, enif_make_tuple2(m, enif_make_copy(m, a[1]), enif_make_int(m, i))); enif_free_env(m); usleep(300); }
    return enif_make_atom(e, "ok");
}
static ERL_NIF_TERM type(ErlNifEnv *e, int c, const ERL_NIF_TERM a[]) { return enif_make_int(e, enif_thread_type()); }
static ErlNifFunc all[] = {{"spin", 2, spin, ERL_NIF_DIRTY_JOB_CPU_BOUND}, {"nap", 2, nap, ERL_NIF_DIRTY_JOB_IO_BOUND}, {"raises", 1, raises, ERL_NIF_DIRTY_JOB_CPU_BOUND},
    {"hops", 2, hops, 0}, {"tells", 2, tells, ERL_NIF_DIRTY_JOB_IO_BOUND}, {"type", 0, type, 0}, {"dirty_type", 0, type, ERL_NIF_DIRTY_JOB_IO_BOUND}};
ERL_NIF_INIT(dirty, all, NULL, NULL, NULL, NULL)
