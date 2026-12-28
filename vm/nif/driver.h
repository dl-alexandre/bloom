/* The types that drivers share with the runtime system, and what the parts of this half share about them. The layout is fixed by
 * OTP's documentation of `erl_driver` and by the drivers that are already compiled. compat/otp/layout.c compares it with OTP's own
 * header. */
#ifndef VM_NIF_DRIVER_H
#define VM_NIF_DRIVER_H

#include "library.h"
#include <stdarg.h>
#include <sys/types.h>

typedef uint64_t ErlDrvTermData;
typedef struct erl_drv_binary { long orig_size; char orig_bytes[1]; } ErlDrvBinary;
typedef struct _erl_drv_data *ErlDrvData;
typedef struct _erl_drv_event *ErlDrvEvent;
/* Not an address in memory, but the engine's address of the port: it stays harmless when the port is gone. */
typedef struct _erl_drv_port *ErlDrvPort;
typedef struct _erl_drv_port *ErlDrvThreadData;
typedef struct { unsigned long megasecs, secs, microsecs; } ErlDrvNowData;
typedef struct erl_io_vec {
    int vsize;
    size_t size;
    SysIOVec *iov;
    ErlDrvBinary **binv;
} ErlIOVec;
typedef struct erl_drv_port_data_lock *ErlDrvPDL;
typedef ErlNifMonitor ErlDrvMonitor;

typedef struct erl_drv_entry {
    int (*init)(void);
    ErlDrvData (*start)(ErlDrvPort, char *command);
    void (*stop)(ErlDrvData);
    void (*output)(ErlDrvData, char *, size_t);
    void (*ready_input)(ErlDrvData, ErlDrvEvent);
    void (*ready_output)(ErlDrvData, ErlDrvEvent);
    char *driver_name;
    void (*finish)(void);
    void *handle;
    ssize_t (*control)(ErlDrvData, unsigned command, char *, size_t, char **to, size_t room);
    void (*timeout)(ErlDrvData);
    void (*outputv)(ErlDrvData, ErlIOVec *);
    void (*ready_async)(ErlDrvData, ErlDrvThreadData);
    void (*flush)(ErlDrvData);
    ssize_t (*call)(ErlDrvData, unsigned command, char *, size_t, char **to, size_t room, unsigned *flags);
    void (*unused_event_callback)(void);
    int extended_marker, major_version, minor_version, driver_flags;
    void *handle2;
    void (*process_exit)(ErlDrvData, ErlDrvMonitor *);
    void (*stop_select)(ErlDrvEvent, void *reserved);
    void (*emergency_close)(ErlDrvData);                       /* since 3.2 */
} ErlDrvEntry;

#define EXTENDED_MARKER ((int)0xfeeeeeed)
enum { DRIVER_MAJOR = 3, DRIVER_MINOR = 3, DRIVER_OLDEST_MAJOR = 2 };
enum { ERL_DRV_FLAG_USE_PORT_LOCKING = 1, ERL_DRV_FLAG_SOFT_BUSY = 2, ERL_DRV_FLAG_NO_BUSY_MSGQ = 4, ERL_DRV_FLAG_USE_INIT_ACK = 8 };
enum { PORT_CONTROL_FLAG_BINARY = 1, PORT_FLAG_BINARY = 1, PORT_FLAG_LINE = 2, DRIVER_CALL_KEEP_BUFFER = 1 };
enum { ERL_DRV_READ = ERL_NIF_SELECT_READ, ERL_DRV_WRITE = ERL_NIF_SELECT_WRITE, ERL_DRV_USE = ERL_NIF_SELECT_STOP, ERL_DRV_USE_NO_CALLBACK = 3 * ERL_NIF_SELECT_STOP };
enum {
    ERL_DRV_NIL = 1, ERL_DRV_ATOM, ERL_DRV_INT, ERL_DRV_PORT, ERL_DRV_BINARY, ERL_DRV_STRING, ERL_DRV_TUPLE, ERL_DRV_LIST, ERL_DRV_STRING_CONS,
    ERL_DRV_PID, ERL_DRV_FLOAT, ERL_DRV_EXT2TERM, ERL_DRV_UINT, ERL_DRV_BUF2BINARY, ERL_DRV_INT64, ERL_DRV_UINT64, ERL_DRV_MAP
};
#define BUSY_MSGQ_DISABLED (~(size_t)0)
#define NO_PORT ((ErlDrvPort)-1)

struct Driver {
    /* NULL if the driver was not loaded from a file. */
    void *handle;
    ErlDrvEntry *entry;
    /* A copy of it. What a driver leaves out does nothing. */
    ErlDrvEntry does;
    /* Instead of `start`, or NULL. */
    ErlDrvData (*start_with)(ErlDrvPort, struct enif_environment_t *, ERL_NIF_TERM options);
    /* Files and other threads that still need its code. */
    _Atomic int users;
    /* The engine wants to be told when nobody does. */
    _Atomic bool leaving;
    struct Driver *next;
};

/* A driver of this runtime system whose ports are told more at the start than a name. */
struct OwnDriver { ErlDrvEntry *entry; ErlDrvData (*start)(ErlDrvPort, struct enif_environment_t *, ERL_NIF_TERM options); };

/* Something that another thread has done for a port. */
struct Event {
    struct Event *next;
    /* Which file is ready, and for what; or -1 and what has been worked out. */
    int file, way;
    void *data;
    void (*free)(void *);
    ErlDrvPDL lock;
    struct Driver *driver;
};
/* A process whose end the driver wants to hear of. */
struct Sight { struct Sight *next; Word number; ERL_NIF_TERM pid; };

struct Door {
    struct Door *next;
    Word address;
    struct Driver *driver;
    /* As it was opened: the name of the driver, and what follows it. And the first alone, which outlives the driver. */
    char *name, *driver_name;
    ErlDrvData data;
    /* As a library sees them. Another thread may read the first. */
    _Atomic ERL_NIF_TERM connected;
    ERL_NIF_TERM caller;
    int flags, control_flags;
    /* The option `eof`: the port stays when its output has ended. */
    bool soft_eof;
    /* It starts; everybody else thinks that it has ended, but it waits until its queue is empty; it has ended. */
    bool starting;
    _Atomic bool closing, ended;
    /* Its driver hears of the end at this moment. */
    bool ending;
    bool busy, unlinks, waits_for_ack, acked, limits_changed, before_eof;
    Word reason, refused;
    /* For whole lines: at most so many bytes, and what there is of the next one. */
    size_t line_most, line_used;
    char *line;
    enum { WITHIN, FULL, CR_INSIDE, CR_AFTER } line_state;
    /* What the driver has yet to write. */
    SysIOVec *iov;
    ErlDrvBinary **of;
    size_t first, used, room, size;
    ErlDrvPDL lock;
    /* When the timer ends, or 0. */
    int64_t due;
    struct Sight *sights;
    struct Event *events, **last;
    pthread_mutex_t events_lock;
    /* The engine knows that there is something to look after. */
    _Atomic bool woken;
    size_t low, high;
    int64_t os_pid;
    Word bytes_in;
    int spent;
    /* Who needs this memory: the engine, the lock, files, and work on other threads. */
    _Atomic int count;
};

/* `#Port<0.7>`, with the same number as in vm/ports.blood. */
void write_port(char to[40], Word address);
/* The port that a driver means, or NULL if it is gone. */
struct Door *door_of(ErlDrvPort p);
struct Door *door_at(Word address);
void door_done(struct Door *d);
/* Tells the engine that this port needs a turn. */
void wake_door(struct Door *d);
void file_is_ready(struct Door *d, int file, int way);
/* What a thread has worked out: the driver gets it with `ready_async`. If the port is gone, `release` gets it. */
void hand_over(struct Door *d, void *data, void (*release)(void *));
void driver_done(struct Driver *r);
/* Says something to the connected process: `{Port, What}`. The environment is used up. */
void tell_connected(struct Door *d, struct enif_environment_t *env, ERL_NIF_TERM what);
void clear_queue(struct Door *d);
void end_lines(struct Door *d);
int64_t steady_now(void);
void log_text(const char *text);

/* ---- those functions of the interface that other parts use: driver_data.c */

ErlDrvBinary *driver_alloc_binary(size_t size);
void driver_free_binary(ErlDrvBinary *b);
void driver_free(void *at);
long driver_pdl_inc_refc(ErlDrvPDL l);
long driver_pdl_dec_refc(ErlDrvPDL l);
ErlDrvPDL driver_pdl_create(ErlDrvPort p);
void driver_pdl_lock(ErlDrvPDL l);
void driver_pdl_unlock(ErlDrvPDL l);
int driver_output(ErlDrvPort p, char *from, size_t size);
int driver_enqv(ErlDrvPort p, ErlIOVec *v, size_t skip);
size_t driver_sizeq(ErlDrvPort p);
size_t driver_deq(ErlDrvPort p, size_t size);
SysIOVec *driver_peekq(ErlDrvPort p, int *n);

/* ---- files that a port waits for: files.c */

int select_file(struct Door *d, int fd, int mode, int on);
/* Whether the port still waits for this. */
bool still_selected(struct Door *d, int fd, int way);
/* It has been dealt with. If the port still wants to know, it hears of it again. */
void select_again(struct Door *d, int fd, int way);
/* The port is gone. If its driver has left files behind, that is reported when one of them is ready. */
void forget_files(struct Door *d);

/* ---- jobs: drivers.c */

int driver_select(ErlDrvPort p, ErlDrvEvent event, int mode, int on);
int driver_failure_eof(ErlDrvPort p);
int driver_failure_posix(ErlDrvPort p, int code);
void driver_report_exit(ErlDrvPort p, int status);
void set_busy_port(ErlDrvPort p, int on);
void erl_drv_set_os_pid(ErlDrvPort p, long pid);
void erl_drv_init_ack(ErlDrvPort p, ErlDrvData data);
long driver_async(ErlDrvPort p, unsigned *key, void (*run)(void *), void *data, void (*release)(void *));
ERL_NIF_TERM drive(struct enif_environment_t *env, Word at, const ERL_NIF_TERM arguments[], Word said[]);

/* ---- of terms.c and threads.c */

ERL_NIF_TERM enif_make_string_len(ErlNifEnv *, const char *, size_t, int);
ERL_NIF_TERM enif_make_int64(ErlNifEnv *, int64_t);
ERL_NIF_TERM enif_make_uint64(ErlNifEnv *, uint64_t);
ERL_NIF_TERM enif_make_double(ErlNifEnv *, double);
ERL_NIF_TERM enif_make_list_from_array(ErlNifEnv *, const ERL_NIF_TERM[], unsigned);
int enif_make_map_from_arrays(ErlNifEnv *, ERL_NIF_TERM[], ERL_NIF_TERM[], size_t, ERL_NIF_TERM *);
size_t read_term(ErlNifEnv *, const void *bytes, size_t size, ERL_NIF_TERM *to, bool safe, bool compressed);
ErlNifMutex *enif_mutex_create(char *);
void enif_mutex_destroy(ErlNifMutex *);
void enif_mutex_lock(ErlNifMutex *);
void enif_mutex_unlock(ErlNifMutex *);
ErlNifTime enif_monotonic_time(int);
ErlNifTime enif_time_offset(int);
ErlNifTime enif_convert_time_unit(ErlNifTime, int, int);
void enif_system_info(ErlNifSysInfo *, size_t);
int enif_getenv(const char *, char *, size_t *);
int enif_vsnprintf(char *, size_t, const char *, va_list);
#endif
