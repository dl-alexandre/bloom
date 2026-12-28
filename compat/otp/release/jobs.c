/* I7, I11. Put the competing action exactly between two operations. */
#include <assert.h>
#include <stdio.h>
#include "functions.h"
#include "seat.c"

static int halts, unloads;
static void halt(void *data) { assert(!unloads); halts++; }
static void unload(ErlNifEnv *env, void *data) { assert(halts == 2); unloads++; }

static void last_words(void)
{
    ErlNifEntry entry = {.unload = unload};
    for (int i = 0; i < 2; i++) {
        struct Library *l = calloc(1, sizeof *l);
        l->next = libraries;
        libraries = l;
        l->entry = &entry;
        l->users = 1;
        l->begun = true;
        l->on_halt = halt;
    }
    /* A retired resource type still holds the unsuccessful load. */
    struct Library *failed = calloc(1, sizeof *failed);
    failed->next = libraries;
    failed->users = 1;
    failed->on_halt = halt;
    libraries = failed;
    Word first = vm_nif_last_words(0), second = vm_nif_last_words(first);
    assert(first != (Word)failed && second != (Word)failed);
    library_done(failed);
    assert(first && second && first != second && !vm_nif_last_words(second));
    library_done((struct Library *)first);
    library_done((struct Library *)second);
    assert(!unloads);
    struct Seat s = {.job = {DO_HALT, second}};
    run_job(&s);
    s.job[1] = first;
    run_job(&s);
    assert(halts == 2 && !unloads);
    s.job[0] = DO_UNPIN;
    run_job(&s);
    s.job[1] = second;
    run_job(&s);
    assert(unloads == 2 && !libraries);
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
        new_file(0)->resource = resource_of(at);
        enif_keep_resource(at);
    }
    int answer = enif_select(NULL, 0, ERL_NIF_SELECT_STOP, at, NULL, 0);
    assert((answer & ERL_NIF_SELECT_FAILED) && !(answer & ERL_NIF_SELECT_STOP_CALLED));
    assert(resource_of(at)->count == 1);
    enif_release_resource(at);
    assert(!*file_at(0));
}

static ErlNifMonitor monitor;
static void *resource;
static bool installed;

void vm_nif_register_watch(Word watch, Word number, Word target);
static int cancellations;

/* Cancel as soon as the handle becomes visible, before ASK_MONITOR
 * returns. The engine now installs the number before exposing the handle. */
Word __wrap_ask4(ErlNifEnv *env, int what, Word a, Word b, Word c, Word d)
{
    if (what == ASK_DEMONITOR) {
        assert(a == 7 && installed && ++cancellations == 1);
        installed = false;
        return 0;
    }
    assert(what == ASK_MONITOR);
    assert(c && d == (Word)&monitor);
    installed = true;
    vm_nif_register_watch(c, 7, d);
    assert(!enif_demonitor_process(NULL, resource, &monitor));
    return 7;
}

static void down(ErlNifEnv *env, void *at, ErlNifPid *pid, ErlNifMonitor *m) { abort(); }
static void cancellation(void)
{
    ErlNifResourceType type = {.does.down = down};
    ErlNifPid pid = {addressed(1)};
    resource = enif_alloc_resource(&type, 1);
    assert(!enif_monitor_process(NULL, resource, &pid, &monitor));
    assert(!installed && cancellations == 1);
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
