#include <erl_nif.h>
#include <stdio.h>

static void last(void *unused)
{
    puts("late_on_halt");
    fflush(stdout);
    fclose(fopen("late_told", "w"));
}

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    puts("late_loaded");
    fflush(stdout);
    return enif_set_option(env, ERL_NIF_OPT_ON_HALT, last);
}

static ErlNifFunc functions[] = {};
ERL_NIF_INIT(late, functions, load, NULL, NULL, NULL)
