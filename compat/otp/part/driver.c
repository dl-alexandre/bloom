#include <erl_driver.h>
#include <unistd.h>

extern int ask_host(void);
extern void clear_saved(void);

static ErlDrvData start(ErlDrvPort port, char *name) { return (ErlDrvData)port; }
static void emergency(ErlDrvData data) { clear_saved(); }

/* Long enough for others to ask for the driver meanwhile. */
static int init(void)
{
    int failed = ask_host();
    usleep(200000);
    return failed;
}

static ErlDrvEntry entry = {
    .init = init, .start = start, .driver_name = "part",
    .extended_marker = ERL_DRV_EXTENDED_MARKER,
    .major_version = ERL_DRV_EXTENDED_MAJOR_VERSION,
    .minor_version = ERL_DRV_EXTENDED_MINOR_VERSION,
    .driver_flags = ERL_DRV_FLAG_USE_PORT_LOCKING,
    .emergency_close = emergency
};
DRIVER_INIT(part) { return &entry; }
