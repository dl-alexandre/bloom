/* I10. Build like native_lifetime.c. Run with down, length, retired or stop. */
#define main lifetime_main
#define ask4 seat_ask4
#include "native_lifetime.c"
#undef ask4
#undef main

/* Answer the atom queries from terms.c, including the Latin-1 length limit. */
Word ask4(ErlNifEnv *env, int what, Word name, Word size, Word make, Word utf8)
{
    assert(what == ASK_ATOM);
    return size > 255 ? 0 : 8;
}

static struct Library replacement;
static void remove_callbacks(struct Resource *r)
{
    struct Opened *o = calloc(1, sizeof *o);
    o->type = r->type;
    replacement.module = r->type->module;
    replacement.opened = o;
    settle_types(&replacement, true);
}

static bool held;
static void down(ErlNifEnv *env, void *p, ErlNifPid *who, ErlNifMonitor *m)
{
    assert(enif_priv_data(env) == &original);
    remove_callbacks(resource_of(p));
    held = !unloaded;
}

static void monitors(void)
{
    struct Library *l = instance();
    void *p = resource(l);
    struct Resource *r = resource_of(p);
    r->type->does.down = down;
    library_done(l);
    for (Word n = 1; n <= 2; n++) {
        struct Watch *w = calloc(1, sizeof *w);
        w->resource = r;
        vm_nif_register_watch((Word)w, n, 0);
    }
    watch_ended(1, 0);
    assert(unloaded == 1);
    watch_ended(2, 0);
    assert(held && !r->watched && !r->watches && r->count == 1);
    end_types(&replacement);
    enif_release_resource(p);
}

static ERL_NIF_TERM reference(ErlNifEnv *env, void *p)
{
    Word offset;
    Word *at = add_words(env, 3, &offset);
    at[0] = header(REFERENCE, 2), at[1] = 17, at[2] = OUTSIDE | 1;
    note_entry(1, 17, resource_of(p));
    return outer(env, offset << 4 | BOXED);
}

static void long_name(void)
{
    struct Library *l = instance();
    l->module = 1;
    l->begins = true;
    ErlNifEnv *env = callback_environment(l);
    char name[257];
    memset(name, 'a', 256);
    name[256] = 0;
    ErlNifResourceType *t = enif_open_resource_type(env, NULL, name, NULL, ERL_NIF_RT_CREATE, NULL);
    assert(t && !env->raised);
    settle_types(l, true);
    void *p = enif_alloc_resource(t, 1);
    assert(enif_dynamic_resource_call(env, atom(l->module), atom(7), reference(env, p), NULL) == 1);
    assert(!env->raised);
    enif_release_resource(p);
    end_types(l);
    enif_free_env(env);
    library_done(l);
}

static void count_call(ErlNifEnv *env, void *p, void *data) { ++*(int *)data; }

static void retirement(void)
{
    struct Library *l = instance();
    void *p = resource(l);
    types->module = l->module; /* false */
    types->name = strdup("thing");
    types->does.dyncall = count_call;
    ErlNifEnv *env = callback_environment(l);
    ERL_NIF_TERM ref = reference(env, p);
    int calls = 0;
    assert(!enif_dynamic_resource_call(env, atom(0), atom(7), ref, &calls) && calls == 1);
    end_types(l);
    assert(enif_dynamic_resource_call(env, atom(0), atom(7), ref, &calls) == 1 && calls == 1);
    // A live module named false can create and keep its own type of that name.
    replacement.begins = true;
    env->library = &replacement;
    ErlNifResourceType *t = enif_open_resource_type(env, NULL, "thing", NULL, ERL_NIF_RT_CREATE, NULL);
    assert(t && t != resource_of(p)->type);
    settle_types(&replacement, true);
    enif_release_resource(p);
    enif_release_resource(enif_alloc_resource(t, 1));
    assert(types == t);
    end_types(&replacement);
    enif_free_env(env);
    library_done(l);
}

/* Force takeover exactly between the availability check and direct dispatch. */
static bool checked(struct Resource *r)
{
    assert(can_stop(r));
    remove_callbacks(r);
    return true;
}
#define can_stop checked
#include "files.c"
#undef can_stop

/* A direct stop involves neither a driver nor logging. */
void door_done(struct Door *d) { abort(); }
void driver_done(struct Driver *d) { abort(); }
void file_is_ready(struct Door *d, int fd, int way) { abort(); }
void write_port(char to[40], Word address) { abort(); }
void log_text(const char *text) { abort(); }
int enif_vsnprintf(char *to, size_t size, const char *format, va_list args) { abort(); }

static void stop(ErlNifEnv *env, void *p, ErlNifEvent fd, int direct) { abort(); }
static void direct_stop(void)
{
    for (int known = 0; known <= 1; known++) {
        struct Library *l = instance();
        void *p = resource(l);
        types->does.stop = stop;
        if (known) {
            new_file(3)->resource = resource_of(p);
            enif_keep_resource(p);
        }
        int answer = enif_select(NULL, 3, ERL_NIF_SELECT_STOP, p, NULL, atom(0));
        assert((answer & ERL_NIF_SELECT_FAILED) && !(answer & ERL_NIF_SELECT_STOP_CALLED));
        assert(resource_of(p)->count == 1);
        enif_release_resource(p);
        end_types(&replacement);
        library_done(l);
    }
}

int main(int argc, char **argv)
{
    assert(argc == 2);
    if (!strcmp(argv[1], "down")) monitors();
    else if (!strcmp(argv[1], "length")) long_name();
    else if (!strcmp(argv[1], "retired")) retirement();
    else if (!strcmp(argv[1], "stop")) direct_stop();
    else abort();
    assert(!types && !libraries);
    puts("ok");
}
