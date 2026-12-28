/* I10. Build like native_lifetime.c, also with -fsanitize=thread. */
#include "functions.h"
/* Supply the atom query locally so the dynamic call needs no engine. */
#define enif_make_atom(env, name) atom(7)
#define main lifetime_main
#include "native_lifetime.c"
#undef main
#undef enif_make_atom
#include "files.c"

/* Take over from within the callback. The type owns the only other
 * reference and the replacement has neither callback. */
static struct Library replacement;
static void takeover(void *p)
{
    struct Opened *o = calloc(1, sizeof *o);
    o->type = resource_of(p)->type;
    replacement.opened = o;
    settle_types(&replacement, true);
    assert(!unloaded);
}
static void stopped(ErlNifEnv *env, void *p, ErlNifEvent fd, int direct)
{
    assert(enif_priv_data(env) == &original);
    takeover(p);
    assert(enif_priv_data(env) == &original);
}
static void dynamic_call(ErlNifEnv *env, void *p, void *data)
{
    assert(data == &original);
    takeover(p);
}
static void callback(bool stop)
{
    struct Library *l = instance();
    void *p = resource(l);
    types->does.stop = stopped;
    types->does.dyncall = dynamic_call;
    types->name = strdup("thing");
    replacement.module = types->module;
    library_done(l);
    if (stop) {
        stop_object(resource_of(p), 3, false);
    } else {
        ErlNifEnv *env = enif_alloc_env();
        Word offset;
        Word *at = add_words(env, 3, &offset);
        at[0] = header(REFERENCE, 2), at[1] = 17, at[2] = OUTSIDE | 1;
        note_entry(1, 17, resource_of(p));
        ERL_NIF_TERM ref = outer(env, offset << 4 | BOXED);
        assert(!enif_dynamic_resource_call(env, atom(1), atom(7), ref, &original));
        assert(enif_dynamic_resource_call(env, atom(1), atom(7), ref, &original));
        enif_free_env(env);
    }
    assert(unloaded == 1 && !libraries);
    end_types(&replacement);
    enif_release_resource(p);
    assert(!types);
}
int main(int argc, char **argv)
{
    assert(argc == 2);
    parallel_schedulers = false;
    if (!strcmp(argv[1], "serial")) retire();
    else if (!strcmp(argv[1], "stop")) callback(true);
    else if (!strcmp(argv[1], "dynamic")) callback(false);
    else abort();
    puts("ok");
}
