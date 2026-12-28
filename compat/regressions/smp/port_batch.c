#include <erl_driver.h>
#include <stdint.h>
#include <stdbool.h>
#include <unistd.h>
#include <stdatomic.h>

/* Replay delayed port notifications just before the real completion.
 * On stock the driver only posts its completion. */
extern bool leave_woken(uint64_t) __attribute__((weak));
static uint64_t stale[16];
static _Atomic int count;

static ErlDrvData start(ErlDrvPort p, char *arg) { return (ErlDrvData)p; }
static void stop(ErlDrvData d)
{
    int i = count;
    if (i < 16) {
        stale[i] = (uintptr_t)d;
        count = i + 1;
    }
}
static void work(void *arg)
{
    usleep(100000);
    if (leave_woken)
        for (int i = 0; i < count; ++i) leave_woken(stale[i]);
}
static void output(ErlDrvData d, char *buf, ErlDrvSizeT len)
{
    driver_async((ErlDrvPort)d, NULL, work, d, NULL);
}
static void ready(ErlDrvData d, ErlDrvThreadData arg)
{
    driver_output((ErlDrvPort)d, "ok", 2);
}
static ErlDrvEntry entry = {
    .start = start, .stop = stop, .driver_name = "port_batch", .output = output,
    .ready_async = ready, .extended_marker = ERL_DRV_EXTENDED_MARKER,
    .major_version = ERL_DRV_EXTENDED_MAJOR_VERSION, .minor_version = ERL_DRV_EXTENDED_MINOR_VERSION
};
DRIVER_INIT(port_batch) { return &entry; }
