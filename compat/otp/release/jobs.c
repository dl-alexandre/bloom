/* I7, I11. Put the competing action exactly between two operations. */
#include <assert.h>
#include <stdio.h>
#include "functions.h"
#include "seat.c"

static int order;
static void halt(void *data) { assert(order == 0); order = 1; }
static void unload(ErlNifEnv *env, void *data) { order = order == 1 ? 2 : -1; }

static void last_words(void)
{
    ErlNifEntry entry = {.unload = unload};
    struct Library *l = libraries = calloc(1, sizeof *l);
    l->entry = &entry;
    l->users = 1;
    l->begun = true;
    l->on_halt = halt;
    Word chosen = vm_nif_last_words(0);
    assert(chosen == (Word)l);
    library_done(l); /* The last other user leaves while the job waits. */
    assert(order == 0);
    assert(!vm_nif_last_words(chosen));
    struct Seat s = {.job = {DO_HALT, chosen}};
    run_job(&s);
    assert(order == 2 && !libraries);
}

static bool takeover(struct Resource *r)
{
    bool had = can_stop(r);
    lock_registry();
    r->type->does.stop = NULL;
    unlock_registry();
    return had;
}
#define can_stop takeover
#include "files.c"
#undef can_stop

static void stop(ErlNifEnv *env, void *at, int fd, int direct) { abort(); }
static void direct_stop(bool registered)
{
    ErlNifResourceType type = {.does.stop = stop};
    void *at = enif_alloc_resource(&type, 1);
    if (registered) {
        files_room = 1;
        files = calloc(1, sizeof *files);
        files[0] = others = calloc(1, sizeof *others);
        others->resource = resource_of(at);
        enif_keep_resource(at);
    }
    int answer = enif_select(NULL, 0, ERL_NIF_SELECT_STOP, at, NULL, 0);
    assert((answer & ERL_NIF_SELECT_FAILED) && !(answer & ERL_NIF_SELECT_STOP_CALLED));
    assert(resource_of(at)->count == 1);
    enif_release_resource(at);
    free(files);
}

static ErlNifMonitor monitor;
static void *resource;
static bool installed;

/* Cancel the watch just before the engine sees its registration. */
Word __wrap_ask4(ErlNifEnv *env, int what, Word a, Word b, Word c, Word d)
{
    if (what == ASK_DEMONITOR) {
        assert(a == 7);
        installed = false;
        return 0;
    }
    assert(what == ASK_MONITOR);
    if (c == ONLY_NUMBER) return 7;
    assert(c == 7 && !enif_demonitor_process(NULL, resource, &monitor));
    installed = true;
    return c;
}

static void down(ErlNifEnv *env, void *at, ErlNifPid *pid, ErlNifMonitor *m) { abort(); }
static void cancellation(void)
{
    ErlNifResourceType type = {.does.down = down};
    ErlNifPid pid = {addressed(1)};
    resource = enif_alloc_resource(&type, 1);
    assert(!enif_monitor_process(NULL, resource, &pid, &monitor));
    assert(!installed);
    enif_release_resource(resource);
}

int main(int argc, char **argv)
{
    assert(argc == 2);
    if (!strcmp(argv[1], "halt")) last_words();
    else if (!strcmp(argv[1], "stop")) direct_stop(false);
    else if (!strcmp(argv[1], "registered")) direct_stop(true);
    else if (!strcmp(argv[1], "cancel")) cancellation();
    else return 2;
    puts("ok");
}
