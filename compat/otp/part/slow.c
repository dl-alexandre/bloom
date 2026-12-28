#include <erl_nif.h>
#include <stdio.h>
#include <unistd.h>

static void last(void *unused)
{
    puts("late_on_halt");
    fflush(stdout);
    fclose(fopen("late_told", "w"));
}

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    ErlNifPid to;
    if (!enif_get_local_pid(env, info, &to) || enif_set_option(env, ERL_NIF_OPT_ON_HALT, last)) return 1;
    enif_send(env, &to, NULL, enif_make_atom(env, "opening"));
    usleep(300000);
    puts("late_loaded");
    fflush(stdout);
    return 0;
}

static ErlNifFunc functions[] = {};
ERL_NIF_INIT(slow, functions, load, NULL, NULL, NULL)
