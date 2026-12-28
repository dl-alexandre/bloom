/* I10. Last releases, pending halt and active calls across upgrade. */
/* Linux. From the root, compile with
 * cc -O1 -pthread -ffunction-sections -Wl,--gc-sections -Ivm/nif \
 *    compat/regressions/smp/native_lifetime.c vm/nif/terms.c -ldl -lm
 * Also run with -fsanitize=thread. No real stack switch or driver is needed. */
#include <assert.h>
#include <stdio.h>
#include "seat.c"
#define number_of monitor_number
#include "resources.c"
#undef number_of

bool parallel_schedulers = true;
void *enif_priv_data(ErlNifEnv *);
ERL_NIF_TERM drive(ErlNifEnv *e, Word at, const ERL_NIF_TERM a[], Word b[]) { abort(); }

static int halted, unloaded, original, changed;
static void on_halt(void *p) { assert(!unloaded); halted++; }
static void unload(ErlNifEnv *e, void *p) { unloaded++; }
static int upgrade(ErlNifEnv *e, void **data, void **old, ERL_NIF_TERM info)
{
    assert(*old == &original);
    *old = &changed;
    return 0;
}

static ErlNifEntry entry = {.upgrade = upgrade, .unload = unload};
static struct Library *instance(void)
{
    struct Library *l = calloc(1, sizeof *l);
    l->entry = &entry;
    l->users = 1;
    l->begun = true;
    l->on_halt = on_halt;
    l->data = &original;
    return libraries = l;
}

static void *resource(struct Library *l)
{
    ErlNifResourceType *t = calloc(1, sizeof *t);
    t->library = l;
    t->module = 1;
    t->holds = true;
    l->users++;
    types = t;
    return enif_alloc_resource(t, 1);
}

static void halt_after_release(void)
{
    struct Library *l = instance();
    void *p = resource(l);
    end_types(l);
    library_done(l);
    Word listed = vm_nif_last_words(0);
    assert(listed && !vm_nif_last_words(listed));
    enif_release_resource(p);
    assert(!unloaded);
    struct Seat job = {.job = {DO_HALT, listed}};
    run_job(&job);
    /* The dispatcher keeps the batch pinned until all halt callbacks finish. */
    assert(halted == 1 && !unloaded && libraries == l);
    job.job[0] = DO_UNPIN;
    run_job(&job);
    assert(halted == 1 && unloaded == 1 && !libraries && !types);
}

static pthread_barrier_t meet;
static void *last_release(void *p)
{
    pthread_barrier_wait(&meet);
    enif_release_resource(p);
    return NULL;
}
static void retire(void)
{
    pthread_barrier_init(&meet, NULL, 2);
    for (int i = 0; i < 1000; i++) {
        struct Library *l = instance();
        pthread_t thread;
        assert(!pthread_create(&thread, NULL, last_release, resource(l)));
        pthread_barrier_wait(&meet);
        end_types(l);
        library_done(l);
        assert(!pthread_join(thread, NULL));
        assert(!libraries && !types);
    }
    pthread_barrier_destroy(&meet);
}

static ERL_NIF_TERM active(ErlNifEnv *e, int n, const ERL_NIF_TERM a[])
{
    assert(enif_priv_data(e) == &original);
    pthread_barrier_wait(&meet);
    pthread_barrier_wait(&meet);
    assert(enif_priv_data(e) == &original);
    return atom(0);
}
static void *call(void *arg)
{
    ErlNifEnv env = {.library = arg};
    struct Seat s = {.call = &env, .job = {DO_CALL, (Word)arg, (Word)active}};
    work(&s);
    return NULL;
}
static void replace(void)
{
    struct Library *l = instance(), newer = {.entry = &entry};
    pthread_t thread;
    pthread_barrier_init(&meet, NULL, 2);
    assert(!pthread_create(&thread, NULL, call, l));
    pthread_barrier_wait(&meet);
    struct Seat job = {.job = {DO_UPGRADE, (Word)&newer, (Word)l}};
    run_job(&job);
    pthread_barrier_wait(&meet);
    assert(!pthread_join(thread, NULL));
    assert(l->data == &changed);
    library_done(l);
    pthread_barrier_destroy(&meet);
}

int main(int argc, char **argv)
{
    if (argc == 1 || !strcmp(argv[1], "halt")) halt_after_release();
    if (argc == 1 || !strcmp(argv[1], "retire")) retire();
    if (argc == 1 || !strcmp(argv[1], "replace")) replace();
    puts("ok");
}
