/* A driver that calls all functions of `erl_driver`. drivers.erl sends it small programs with `port_control`: each step is a number and
 * two arguments, one byte each. The answer is what every step has to say, as text. Made with OTP's own header, for both sides. */
#include "erl_driver.h"
#include <errno.h>
#include <pthread.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* What the file is called, too. */
#ifndef NAME
#define NAME driver
#endif
/* In OTP a driver that is locked as a whole waits for itself in `driver_create_port`. */
#ifndef FLAGS
#define FLAGS ERL_DRV_FLAG_USE_PORT_LOCKING | ERL_DRV_FLAG_SOFT_BUSY
#endif
#define TEXT(X) #X
#define NAMED(X) TEXT(X)
#define ROOM 60000
typedef struct Port {
    ErlDrvPort port;
    ErlDrvPDL lock;
    /* A binary of its own, a pipe, and whom it watches. */
    ErlDrvBinary *bin;
    int fd[2];
    ErlDrvMonitor sight;
    int watches;
    /* Count every reply promised by this control, even if another port already sent it. */
    int due, timer;
    int is_second, is_quiet;
    /* The writing end, and one, of a pipe whose reading end it took from its maker. */
    int taken;
    /* Who made this port with `driver_create_port`, and how it ends. */
    ErlDrvTermData maker;
    int how;
    ErlDrvTermData id;
} Port;
typedef struct { Port *of; int n, id; char *text; } Job;

static ErlDrvMutex *log_lock;
static char noted[400];
static char *said;
static size_t said_used;

static void say(const char *format, ...)
{
    va_list args;
    va_start(args, format);
    if (said_used < ROOM - 2000) said_used += (size_t)vsnprintf(said + said_used, 1900, format, args);
    va_end(args);
}
static void say_bytes(const char *at, size_t n)
{
    unsigned h = 7;
    for (size_t i = 0; i < n; i++) h = h * 31 + (unsigned char)at[i];
    say("%d:%u ", (int)n, h);
}
/* What happens when nobody can be told: step 40 reads it. For after the end, the environment can ask to have it written, too. */
static void note(const char *what)
{
    erl_drv_mutex_lock(log_lock);
    if (strlen(noted) + strlen(what) + 1 < sizeof noted) strcat(noted, what);
    if (getenv("DRIVER_SAYS")) fputs(what, stderr);
    erl_drv_mutex_unlock(log_lock);
}
static char *pattern(int n)
{
    static char all[70000];
    for (int i = 0; i < n; i++) all[i] = (char)(i % 11 == 10 ? '\n' : 'a' + (i * 7 + n) % 26);
    return all;
}
static ErlDrvBinary *some_binary(int n)
{
    ErlDrvBinary *b = driver_alloc_binary((ErlDrvSizeT)n);
    memcpy(b->orig_bytes, pattern(n), (size_t)n);
    return b;
}
/* `{done, What, N}` for the owner. */
static void done(ErlDrvTermData id, char *what, long n)
{
    ErlDrvTermData t[] = {ERL_DRV_ATOM, driver_mk_atom("done"), ERL_DRV_ATOM, driver_mk_atom(what), ERL_DRV_INT, (ErlDrvTermData)n, ERL_DRV_TUPLE, 3};
    erl_drv_output_term(id, t, sizeof t / sizeof *t);
}

/* ---- a random term, in the words of the interface */

static ErlDrvTermData words[4000];
static int used, floats;
static double numbers[200];
static ErlDrvSInt64 longs[200];
static unsigned seed;
static ErlDrvBinary *shared;
static unsigned any(unsigned n) { seed = seed * 1103515245 + 12345; return (seed >> 16) % n; }
static void word(ErlDrvTermData w) { words[used++] = w; }
static void term(Port *p, int depth)
{
    static const ErlDrvSInt64 some[] = {0, 1, -1, 255, 1 << 27, -(1 << 27) - 1, 1LL << 59, -(1LL << 59) - 1, INT64_MAX, INT64_MIN};
    static char list[] = "\203l\0\0\0\2a\1d\0\3abcj", big[] = "\203n\11\0\1\2\3\4\5\6\7\10\11";
    int n;
    switch (any(depth ? 18 : 13)) {
    case 0: word(ERL_DRV_NIL); break;
    case 1: word(ERL_DRV_ATOM), word(driver_mk_atom(any(2) ? "atom" : "")); break;
    case 2: word(ERL_DRV_INT), word((ErlDrvTermData)some[any(10)]); break;
    case 3: word(ERL_DRV_UINT), word((ErlDrvTermData)some[any(10)]); break;
    case 4: word(ERL_DRV_PORT), word(driver_mk_port(p->port)); break;
    case 5: n = (int)any(100), word(ERL_DRV_BINARY), word((ErlDrvTermData)shared), word((ErlDrvTermData)n), word(any(100)); break;
    case 6: n = (int)any(90), word(ERL_DRV_BUF2BINARY), word(n ? (ErlDrvTermData)shared->orig_bytes : 0), word((ErlDrvTermData)n); break;
    case 7: word(ERL_DRV_STRING), word((ErlDrvTermData)shared->orig_bytes), word(any(20)); break;
    case 8: word(ERL_DRV_PID), word(any(2) ? driver_connected(p->port) : driver_caller(p->port)); break;
    case 9: numbers[floats % 200] = (double)some[any(10)] / 3, word(ERL_DRV_FLOAT), word((ErlDrvTermData)&numbers[floats++ % 200]); break;
    case 10: longs[floats % 200] = some[any(10)], word(any(2) ? ERL_DRV_INT64 : ERL_DRV_UINT64), word((ErlDrvTermData)&longs[floats++ % 200]); break;
    case 11: word(ERL_DRV_EXT2TERM), word((ErlDrvTermData)list), word(sizeof list - 1); break;
    case 12: word(ERL_DRV_EXT2TERM), word((ErlDrvTermData)big), word(sizeof big - 1); break;
    case 13: case 14:
        n = (int)any(4);
        for (int i = 0; i < n; i++) term(p, depth - 1);
        word(ERL_DRV_TUPLE), word((ErlDrvTermData)n);
        break;
    case 15:
        n = (int)any(4);
        for (int i = 0; i < n; i++) term(p, depth - 1);
        word(ERL_DRV_NIL), word(ERL_DRV_LIST), word((ErlDrvTermData)n + 1);
        break;
    case 16: term(p, depth - 1), word(ERL_DRV_STRING_CONS), word((ErlDrvTermData)shared->orig_bytes), word(any(9)); break;
    case 17:
        n = (int)any(4);
        for (int i = 0; i < n; i++) word(ERL_DRV_INT), word(any(5) ? (ErlDrvTermData)i : 0), term(p, depth - 1);
        word(ERL_DRV_MAP), word((ErlDrvTermData)n);
        break;
    }
}
/* Descriptions that say nothing sensible. None of them reads memory that is not there. */
static void wrong_term(int which)
{
    static const ErlDrvTermData all[][4] = {{ERL_DRV_TUPLE, 1}, {99, 1}, {ERL_DRV_INT}, {ERL_DRV_NIL, ERL_DRV_NIL}, {ERL_DRV_NIL, ERL_DRV_LIST, 0}, {0}, {ERL_DRV_MAP, 1},
                                            {ERL_DRV_ATOM, 0}, {ERL_DRV_PORT, 0}, {ERL_DRV_PID, 0}};
    static const int sizes[] = {2, 2, 1, 2, 3, 0, 2, 2, 2, 2};
    used = sizes[which % 10];
    memcpy(words, all[which % 10], (size_t)used * sizeof *words);
}

/* ---- vectors */

/* Three pieces: from a binary, from memory without one, and from the middle of a binary. */
static ErlIOVec vector(int a, int b, SysIOVec at[4], ErlDrvBinary *of[4])
{
    ErlDrvBinary *one = some_binary(a), *two = some_binary(b + 10);
    static char plain[300];
    int n = (a + b) % 200;
    memcpy(plain, pattern(n), (size_t)n);
    at[0] = (SysIOVec){NULL, 0}, of[0] = NULL;
    at[1] = (SysIOVec){one->orig_bytes, (size_t)a}, of[1] = one;
    at[2] = (SysIOVec){plain, (size_t)n}, of[2] = NULL;
    at[3] = (SysIOVec){two->orig_bytes + 5, (size_t)b}, of[3] = two;
    return (ErlIOVec){4, (ErlDrvSizeT)(a + n + b), at, of};
}
static void free_vector(ErlDrvBinary *of[4]) { driver_free_binary(of[1]), driver_free_binary(of[3]); }

/* ---- other threads */

static void work(void *data)
{
    Job *j = data;
    for (int i = 0; i < 1000; i++) j->n = (j->n * 7 + i) % 10007;
    if (j->of->lock) {
        driver_pdl_lock(j->of->lock);
        j->n += (int)driver_sizeq(j->of->port);
        driver_pdl_unlock(j->of->lock);
    }
}
static void drop_job(void *data) { note("j"), driver_free(data); }
/* A thread sends a numbered sequence. Its port sends the next number after joining. */
static void sequence(ErlDrvTermData id, int n)
{
    ErlDrvTermData t[] = {ERL_DRV_INT, (ErlDrvTermData)n};
    erl_drv_output_term(id, t, 2);
}
static void *in_sequence(void *data)
{
    Job *j = data;
    for (int i = 0; i < j->n; i++) sequence(j->of->id, i);
    return NULL;
}
static void *in_thread(void *data)
{
    Job *j = data;
    static ErlDrvTSDKey key;
    static int has_key;
    if (!has_key) has_key = 1, erl_drv_tsd_key_create("a key", &key);
    int before = erl_drv_tsd_get(key) != NULL;
    erl_drv_tsd_set(key, j);
    j->n = before * 2 + (erl_drv_tsd_get(key) == j);
    ErlDrvTermData t[] = {ERL_DRV_ATOM, driver_mk_atom("thread"), ERL_DRV_INT, (ErlDrvTermData)j->id, ERL_DRV_TUPLE, 2};
    j->id = erl_drv_send_term(driver_mk_port(j->of->port), (ErlDrvTermData)j->text, t, 6);
    if (j->text && t[3] % 2) erl_drv_thread_exit("gone");
    return "back";
}

#ifdef __APPLE__
/* The header of OTP 28 does not have these two, only the emulator. */
extern int erl_drv_steal_main_thread(char *name, ErlDrvTid *to, void *(*run)(void *), void *argument, ErlDrvThreadOpts *options);
extern int erl_drv_stolen_main_thread_join(ErlDrvTid thread, void **to);
static void *in_first_thread(void *data)
{
    Job *j = data;
    j->n = pthread_main_np();
    ErlDrvTermData t[] = {ERL_DRV_ATOM, driver_mk_atom("first_thread"), ERL_DRV_INT, (ErlDrvTermData)j->id, ERL_DRV_TUPLE, 2};
    j->id = erl_drv_send_term(driver_mk_port(j->of->port), (ErlDrvTermData)j->text, t, 6);
    return "the first";
}
#endif

/* ---- further drivers, which this one brings along */

static ErlDrvData late_start(ErlDrvPort port, char *name)
{
    Port *p = driver_alloc(sizeof *p);
    memset(p, 0, sizeof *p);
    p->port = port, p->fd[0] = p->fd[1] = -1, p->is_second = strstr(name, "wrong") ? 2 : strstr(name, "no") ? 3 : 1;
    driver_set_timer(port, 5);
    return (ErlDrvData)p;
}
static void late_timeout(ErlDrvData d)
{
    Port *p = (Port *)d;
    errno = EACCES;
    erl_drv_init_ack(p->port, p->is_second == 1 ? d : p->is_second == 2 ? ERL_DRV_ERROR_ERRNO : ERL_DRV_ERROR_GENERAL);
}
static void late_stop(ErlDrvData d) { note("l"), driver_free(d); }
static void late_output(ErlDrvData d, char *at, ErlDrvSizeT n) { driver_output(((Port *)d)->port, at, n); }
static ErlDrvEntry late_entry = {.start = late_start, .stop = late_stop, .output = late_output, .timeout = late_timeout, .driver_name = "test_late",
    .extended_marker = ERL_DRV_EXTENDED_MARKER, .major_version = ERL_DRV_EXTENDED_MAJOR_VERSION, .minor_version = ERL_DRV_EXTENDED_MINOR_VERSION,
    .driver_flags = ERL_DRV_FLAG_USE_INIT_ACK};
static ErlDrvData plain_start(ErlDrvPort port, char *name)
{
    if (strstr(name, "errno")) { errno = ENOENT; return ERL_DRV_ERROR_ERRNO; }
    if (strstr(name, "general")) return ERL_DRV_ERROR_GENERAL;
    if (strstr(name, "badarg")) return ERL_DRV_ERROR_BADARG;
    Port *p = driver_alloc(sizeof *p);
    memset(p, 0, sizeof *p);
    p->port = port, p->fd[0] = p->fd[1] = -1;
    return (ErlDrvData)p;
}
static void plain_output(ErlDrvData d, char *at, ErlDrvSizeT n) { driver_output2(((Port *)d)->port, "plain", 5, at, n); }
static ErlDrvEntry plain_entry = {.start = plain_start, .stop = late_stop, .output = plain_output, .driver_name = "test_plain",
    .extended_marker = ERL_DRV_EXTENDED_MARKER, .major_version = ERL_DRV_EXTENDED_MAJOR_VERSION, .minor_version = ERL_DRV_EXTENDED_MINOR_VERSION};

/* ---- the steps */

static void of_bytes(Port *p, int what, int a, int b)
{
    char head[8] = "HEADERS";
    SysIOVec at[4];
    ErlDrvBinary *of[4], *bin;
    ErlIOVec v;
    char *to;
    switch (what) {
    case 0: say("%d ", driver_output(p->port, pattern(a), (ErlDrvSizeT)a)); break;
    case 1: say("%d ", driver_output2(p->port, head, (ErlDrvSizeT)(b % 8), pattern(a), (ErlDrvSizeT)a)); break;
    case 2:
        bin = some_binary(a + 100);
        say("%d ", driver_output_binary(p->port, head, (ErlDrvSizeT)(b % 8), bin, (ErlDrvSizeT)(b % 100), (ErlDrvSizeT)a));
        driver_free_binary(bin);
        break;
    case 3:
        v = vector(a, b, at, of);
        say("%d ", driver_outputv(p->port, head, (ErlDrvSizeT)(b % 8), &v, (ErlDrvSizeT)(b % 50)));
        free_vector(of);
        break;
    case 4:
        v = vector(a, b, at, of);
        to = driver_alloc(1000);
        memset(to, 1, 1000);
        /* Not every vector is empty at the start. */
        if (b % 2) v.iov++, v.binv++, v.vsize--;
        say("%d ", (int)driver_vec_to_buf(&v, to, (ErlDrvSizeT)(b * 3)));
        say_bytes(to, 1000);
        driver_free(to), free_vector(of);
        break;
    }
}

static void say_queue(Port *p)
{
    int n;
    SysIOVec *v = driver_peekq(p->port, &n);
    ErlIOVec all;
    ErlDrvSizeT size = driver_peekqv(p->port, &all);
    say("queue %d %d %d ", (int)driver_sizeq(p->port), (int)size, n);
    unsigned h = 7;
    for (int i = 0; i < n; i++) for (size_t k = 0; k < v[i].iov_len; k++) h = h * 31 + (unsigned char)v[i].iov_base[k];
    say("%u %d %d ", h, all.vsize, (int)all.size);
    for (int i = 0; i < n; i++) say("%d ", (int)v[i].iov_len);
}
static void of_queue(Port *p, int what, int a, int b)
{
    SysIOVec at[4];
    ErlDrvBinary *of[4], *bin;
    ErlIOVec v;
    if (p->lock) driver_pdl_lock(p->lock);
    switch (what) {
    case 5: say("%d ", driver_enq(p->port, pattern(a), (ErlDrvSizeT)a)); break;
    case 14:
        /* The queue shares the binary until everything of it is written. */
        bin = some_binary(a + 1);
        say("%d ", driver_enq_bin(p->port, bin, 0, (ErlDrvSizeT)a + 1));
        say("%d ", (int)driver_binary_get_refc(bin));
        driver_deq(p->port, driver_sizeq(p->port) - (ErlDrvSizeT)(b % 2));
        say("%d ", (int)driver_binary_get_refc(bin));
        driver_deq(p->port, driver_sizeq(p->port));
        say("%d ", (int)driver_binary_get_refc(bin));
        driver_free_binary(bin);
        break;
    case 6: say("%d ", driver_pushq(p->port, pattern(a), (ErlDrvSizeT)a)); break;
    case 7: case 8:
        bin = some_binary(a + 100);
        say("%d ", (what == 7 ? driver_enq_bin : driver_pushq_bin)(p->port, bin, (ErlDrvSizeT)(b % 100), (ErlDrvSizeT)a));
        driver_free_binary(bin);
        break;
    case 9: case 10:
        v = vector(a, b, at, of);
        /* A piece without a binary would be put in the wrong place by OTP's `driver_pushqv`. */
        if (what == 10) at[2].iov_len = 0, v.size = (ErlDrvSizeT)(a + b);
        say("%d ", (what == 9 ? driver_enqv : driver_pushqv)(p->port, &v, (ErlDrvSizeT)(b % 40)));
        free_vector(of);
        break;
    case 11: say("%d ", (int)driver_deq(p->port, (ErlDrvSizeT)(a * 3))); break;
    }
    say_queue(p);
    if (p->lock) driver_pdl_unlock(p->lock);
}

static void of_memory(Port *p, int what, int a, int b)
{
    switch (what) {
    case 12: {
        ErlDrvBinary *bin = some_binary(a);
        say("%d ", (int)driver_binary_get_refc(bin));
        say("%d ", (int)driver_binary_inc_refc(bin));
        say("%d ", (int)driver_binary_inc_refc(bin));
        say("%d ", (int)driver_binary_dec_refc(bin));
        bin = driver_realloc_binary(bin, (ErlDrvSizeT)(a + b));
        say("%d %d ", (int)bin->orig_size, (int)driver_binary_get_refc(bin));
        say_bytes(bin->orig_bytes, (size_t)a);
        driver_free_binary(bin);
        say("%d ", (int)driver_binary_get_refc(bin));
        driver_free_binary(bin);
        char *at = driver_realloc(NULL, 10);
        memcpy(at, "0123456789", 10);
        at = driver_realloc(at, (ErlDrvSizeT)(1000 + a));
        say_bytes(at, 10);
        driver_free(at);
        break;
    }
    case 13:
        if (!p->lock) p->lock = driver_pdl_create(p->port), say("new %d ", driver_pdl_create(p->port) == NULL);
        say("%d ", (int)driver_pdl_get_refc(p->lock));
        say("%d ", (int)driver_pdl_inc_refc(p->lock));
        driver_pdl_lock(p->lock);
        say("%d ", (int)driver_pdl_get_refc(p->lock));
        driver_pdl_unlock(p->lock);
        say("%d ", (int)driver_pdl_dec_refc(p->lock));
        break;
    }
}

static void of_terms(Port *p, int what, int a, int b)
{
    ErlDrvTermData me = driver_mk_port(p->port);
    seed = (unsigned)(a * 256 + b), used = floats = 0;
    shared = some_binary(200);
    if (what == 15) wrong_term(a); else term(p, 4);
    int code;
    switch (what == 15 ? b % 4 : what - 16) {
    case 0: code = erl_drv_output_term(me, words, used); break;
    case 1: code = erl_drv_send_term(me, driver_caller(p->port), words, used); break;
    case 2: code = driver_output_term(p->port, words, used); break;
    default: code = driver_send_term(p->port, driver_caller(p->port), words, used); break;
    }
    say("%d ", code);
    driver_free_binary(shared);
}

static void of_port(Port *p, int what, int a, int b)
{
    ErlDrvSizeT low, high;
    switch (what) {
    case 20: set_port_control_flags(p->port, a % 2); break;
    case 21: say("%d ", get_port_flags(p->port)); break;
    case 22: set_busy_port(p->port, a % 2); break;
    case 23:
        low = a % 3 == 0 ? 0 : a % 3 == 1 ? (ErlDrvSizeT)(a + 1) : ERL_DRV_BUSY_MSGQ_DISABLED, high = b % 3 == 0 ? 0 : b % 3 == 1 ? (ErlDrvSizeT)(b + 1) : (ErlDrvSizeT)(b * 1000);
        /* Without limits nothing is ever limited again. */
        if (low == ERL_DRV_BUSY_MSGQ_DISABLED) low = 50;
        erl_drv_busy_msgq_limits(p->port, &low, &high);
        say("%d %d ", (int)low, (int)high);
        break;
    case 24:
        say("%d ", driver_monitor_process(p->port, driver_caller(p->port), &p->sight));
        say("%d ", driver_get_monitored_process(p->port, &p->sight) == driver_caller(p->port));
        say("%d ", driver_compare_monitors(&p->sight, &p->sight));
        if (a % 2) p->watches++;
        else {
            say("%d ", driver_demonitor_process(p->port, &p->sight));
            say("%d ", driver_demonitor_process(p->port, &p->sight));
            say("%d ", driver_get_monitored_process(p->port, &p->sight) == driver_term_nil);
        }
        break;
    case 25: erl_drv_set_os_pid(p->port, a * b); break;
    case 26: {
        Port *q = driver_alloc(sizeof *q);
        memset(q, 0, sizeof *q);
        q->fd[0] = q->fd[1] = -1, q->is_second = 1;
        q->port = driver_create_port(p->port, b % 5 ? driver_caller(p->port) : driver_mk_port(p->port), "the second one", (ErlDrvData)q);
        if (q->port == (ErlDrvPort)-1) { say("none "), driver_free(q); break; }
        say("%d %d ", driver_mk_port(q->port) != driver_mk_port(p->port), driver_connected(q->port) == driver_caller(p->port));
        driver_output(q->port, "from the second one", 19);
        q->maker = p->id, q->how = a, p->due++;
        driver_set_timer(q->port, 0);
        break;
    }
    case 28: {
        int fd[2];
        if (pipe(fd)) break;
        note("p");
        fcntl(fd[0], F_SETFL, O_NONBLOCK);
        Port *q = driver_alloc(sizeof *q);
        memset(q, 0, sizeof *q);
        q->fd[0] = q->fd[1] = -1, q->is_second = 1, q->is_quiet = 1, q->maker = p->id, q->taken = fd[1] + 1;
        say("%d ", driver_select(p->port, (ErlDrvEvent)(long)fd[0], ERL_DRV_READ | (b % 2 ? ERL_DRV_USE : 0), 1));
        q->port = driver_create_port(p->port, driver_caller(p->port), "the thief", (ErlDrvData)q);
        say("%d ", driver_select(q->port, (ErlDrvEvent)(long)fd[0], ERL_DRV_READ | ERL_DRV_USE, 1));
        p->due++;
        say("%d ", (int)write(fd[1], "abc", (size_t)(1 + a % 3)));
        break;
    }
    case 27: say("%d ", erl_drv_consume_timeslice(p->port, a % 101)); break;
    }
}

static void of_events(Port *p, int what, int a, int b)
{
    unsigned long left = 0;
    unsigned key;
    Job *j;
    switch (what) {
    case 30:
        say("%d ", driver_set_timer(p->port, (unsigned long)(a + 1000)));
        say("%d ", driver_read_timer(p->port, &left));
        say("%d ", left > (unsigned long)a + 900 && left <= (unsigned long)a + 1000);
        say("%d ", driver_cancel_timer(p->port));
        say("%d ", driver_read_timer(p->port, &left));
        say("%d ", (int)left);
        break;
    case 31:
        p->timer = 1, p->due++;
        driver_set_timer(p->port, (unsigned long)(a % 4));
        break;
    case 32:
        j = driver_alloc(sizeof *j);
        *j = (Job){p, a, 0, NULL};
        key = b % 3 ? driver_async_port_key(p->port) : (unsigned)b;
        p->due++;
        say("%d ", driver_async(p->port, b % 2 ? &key : NULL, work, j, b % 5 ? drop_job : driver_free) >= 0);
        break;
    case 33:
        if (p->fd[0] < 0) {
            if (pipe(p->fd)) break;
            fcntl(p->fd[0], F_SETFL, O_NONBLOCK);
            say("%d ", driver_select(p->port, (ErlDrvEvent)(long)p->fd[0], ERL_DRV_READ | ERL_DRV_USE, 1));
        }
        p->due++;
        say("%d ", (int)write(p->fd[1], pattern(a + 1), (size_t)a + 1));
        break;
    case 34: {
        Job all[3];
        ErlDrvTid tid[3];
        ErlDrvThreadOpts *o = erl_drv_thread_opts_create("some options");
        o->suggested_stack_size = 200;
        for (int i = 0; i < 1 + a % 3; i++) {
            all[i] = (Job){p, 0, i, (char *)driver_caller(p->port)};
            say("%d ", erl_drv_thread_create("a thread", &tid[i], in_thread, &all[i], b % 2 ? o : NULL));
            void *end = NULL;
            say("%s ", erl_drv_thread_name(tid[i]));
            say("%d ", erl_drv_equal_tids(tid[i], erl_drv_thread_self()) != 0);
            say("%d ", erl_drv_thread_join(tid[i], &end));
            say("%s %d %d ", (char *)end, all[i].n, all[i].id);
        }
        erl_drv_thread_opts_destroy(o);
        break;
    }
    case 29:
#ifdef __APPLE__
        for (int i = 0; i < 1 + a % 2; i++) {
            Job one = {p, 0, i, (char *)driver_caller(p->port)};
            ErlDrvTid tid;
            void *end = NULL;
            say("%d ", erl_drv_steal_main_thread("first", &tid, in_first_thread, &one, NULL));
            say("%d ", erl_drv_stolen_main_thread_join(tid, b % 2 ? &end : NULL));
            say("%d %d %s ", one.n, one.id, end ? (char *)end : "none");
        }
#endif
        break;
    }
}

typedef struct { ErlDrvMutex *lock; ErlDrvCond *moved; int at, slow; } Turn;
static void *take_turn(void *data)
{
    Turn *t = data;
    /* The other one waits by now. It is told after a while in which it could not have gone on. */
    if (t->slow) usleep(5000);
    erl_drv_mutex_lock(t->lock);
    if (t->slow) usleep(5000);
    t->at = 1, erl_drv_cond_signal(t->moved);
    while (t->at != 2) erl_drv_cond_wait(t->moved, t->lock);
    t->at = 3, erl_drv_cond_signal(t->moved);
    erl_drv_mutex_unlock(t->lock);
    return NULL;
}
static void of_locks(int slow)
{
    ErlDrvMutex *m = erl_drv_mutex_create("a mutex");
    ErlDrvCond *c = erl_drv_cond_create("a condition");
    ErlDrvRWLock *l = erl_drv_rwlock_create("a lock");
    Turn turn = {m, c, 0, slow};
    ErlDrvTid tid;
    ErlDrvTSDKey key;
    say("%d ", erl_drv_tsd_key_create("another key", &key));
    erl_drv_tsd_set(key, &turn);
    say("%d ", erl_drv_tsd_get(key) == &turn);
    erl_drv_tsd_set(key, NULL), erl_drv_tsd_key_destroy(key);
    /* Each waits for the other once. */
    say("%d ", erl_drv_thread_create("a turn", &tid, take_turn, &turn, NULL));
    erl_drv_mutex_lock(m);
    while (turn.at != 1) erl_drv_cond_wait(c, m);
    turn.at = 2, erl_drv_cond_broadcast(c);
    while (turn.at != 3) erl_drv_cond_wait(c, m);
    erl_drv_mutex_unlock(m);
    say("%d ", erl_drv_thread_join(tid, NULL));
    say("%s %s %s ", erl_drv_mutex_name(m), erl_drv_cond_name(c), erl_drv_rwlock_name(l));
    say("%d ", erl_drv_mutex_trylock(m));
    say("%d ", erl_drv_mutex_trylock(m) == EBUSY);
    erl_drv_mutex_unlock(m);
    erl_drv_cond_signal(c), erl_drv_cond_broadcast(c);
    say("%d ", erl_drv_rwlock_tryrlock(l));
    say("%d ", erl_drv_rwlock_tryrwlock(l) == EBUSY);
    erl_drv_rwlock_runlock(l);
    say("%d ", erl_drv_rwlock_tryrwlock(l));
    say("%d ", erl_drv_rwlock_tryrlock(l) == EBUSY);
    erl_drv_rwlock_rwunlock(l);
    erl_drv_rwlock_rlock(l), erl_drv_rwlock_runlock(l), erl_drv_rwlock_rwlock(l), erl_drv_rwlock_rwunlock(l);
    erl_drv_rwlock_destroy(l), erl_drv_cond_destroy(c), erl_drv_mutex_destroy(m);
}
static void of_time(int a)
{
    ErlDrvNowData x, y;
    static const ErlDrvTime some[] = {0, 1, -1, 999, 1000, -999, -1000, 1234567890123LL, -1234567890123LL};
    say("%d %d ", driver_get_now(&x), driver_get_now(&y));
    say("%d ", (y.megasecs - x.megasecs) * 1000000000000ul + (y.secs - x.secs) * 1000000 + y.microsecs - x.microsecs > 0);
    for (int from = ERL_DRV_SEC; from <= ERL_DRV_NSEC; from++) for (int to = ERL_DRV_SEC; to <= ERL_DRV_NSEC; to++) {
        ErlDrvTime t = erl_drv_convert_time_unit(some[a % 9], (ErlDrvTimeUnit)from, (ErlDrvTimeUnit)to);
        say("%d ", (int)(t % 1000003));
    }
    ErlDrvTime m = erl_drv_monotonic_time(ERL_DRV_USEC), o = erl_drv_time_offset(ERL_DRV_USEC);
    ErlDrvTime now = (ErlDrvTime)(y.megasecs * 1000000 + y.secs) * 1000000 + (ErlDrvTime)y.microsecs;
    say("%d ", m + o - now > -1000000 && m + o - now < 1000000);
    say("%d %d ", erl_drv_monotonic_time((ErlDrvTimeUnit)77) == ERL_DRV_TIME_ERROR, erl_drv_time_offset((ErlDrvTimeUnit)77) == ERL_DRV_TIME_ERROR);
}
static void of_system(Port *p, int a)
{
    ErlDrvSysInfo i;
    memset(&i, 77, sizeof i);
    driver_system_info(&i, sizeof i);
    say("%d.%d %s %s %d %d %d %d ", i.driver_major_version, i.driver_minor_version, i.erts_version, i.otp_release, i.thread_support, i.smp_support, i.nif_major_version, i.nif_minor_version);
    char value[20];
    size_t n = sizeof value;
    char *text = pattern(a % 30);
    text[a % 30] = 0;
    say("%d ", erl_drv_putenv("OF_A_DRIVER", text));
    int code = erl_drv_getenv("OF_A_DRIVER", value, &n);
    say("%d %d ", code, (int)n);
    if (!code) say("%s ", value);
    n = 20;
    say("%d ", erl_drv_getenv("SURELY_NOT_THERE", value, &n));
    /* This library again, whose name is given without its ending. */
    char path[1000];
    snprintf(path, sizeof path, "%s/driver%s", getenv("DRIVERS"), a % 2 ? "" : ".so");
    void *none = driver_dl_open("/surely/not/there"), *lib;
    say("%d %d ", none == NULL, driver_dl_error() != NULL);
    lib = driver_dl_open(path);
    say("%d ", lib != NULL);
    if (lib) say("%d ", driver_dl_sym(lib, "driver_init") != NULL), say("%d ", driver_dl_close(lib));
    say("%d %d ", null_func(), driver_mk_term_nil() == driver_term_nil);
    say("%d ", driver_connected(p->port) == driver_caller(p->port));
}

static void ends(Port *p, int how)
{
    switch (how % 6) {
    case 0: say("%d ", driver_failure_eof(p->port)); break;
    case 1: say("%d ", driver_failure_atom(p->port, "some_reason")); break;
    case 2: say("%d ", driver_failure_posix(p->port, ENOSPC)); break;
    case 3: say("%d ", driver_failure(p->port, -1)); break;
    case 4: say("%d ", driver_exit(p->port, 0)); break;
    case 5: say("%d ", driver_exit(p->port, EPIPE)); break;
    }
}

/* ---- what the engine calls */

static ErlDrvData start(ErlDrvPort port, char *name)
{
    Port *p = driver_alloc(sizeof *p);
    memset(p, 0, sizeof *p);
    p->port = port, p->fd[0] = p->fd[1] = -1, p->id = driver_mk_port(port);
    if (strchr(name, 'b')) set_port_control_flags(port, PORT_CONTROL_FLAG_BINARY);
    p->is_quiet = strstr(name, "notes") != NULL;
    return (ErlDrvData)p;
}
static void stop(ErlDrvData d)
{
    Port *p = (Port *)d;
    /* Whoever reads a "p" waits for a "c", too. */
    if (p->fd[0] >= 0) note("p");
    if (!p->is_quiet) note(p->is_second ? "2" : "s");
    if (p->fd[0] >= 0) driver_select(p->port, (ErlDrvEvent)(long)p->fd[0], ERL_DRV_USE, 0), close(p->fd[1]);
    driver_free(p);
}
static void stop_select(ErlDrvEvent event, void *none) { (void)none, note("c"), close((int)(long)event); }
static void emergency_close(ErlDrvData d) { (void)d, note("e"); }
static void flush(ErlDrvData d)
{
    Port *p = (Port *)d;
    /* The owner is not told anything more. */
    ErlDrvTermData t[] = {ERL_DRV_ATOM, driver_mk_atom("too_late")};
    int sent = erl_drv_output_term(driver_mk_port(p->port), t, 2);
    note(sent > 0 ? "f+" : sent ? "f-" : "f");
    driver_set_timer(p->port, 1);
}
static void timeout(ErlDrvData d)
{
    Port *p = (Port *)d;
    if (p->maker) {
        ErlDrvTermData maker = p->maker;
        int how = p->how;
        if (how % 3 == 0) driver_exit(p->port, 0); else if (how % 3 == 1) driver_failure_atom(p->port, "second"); else driver_failure_eof(p->port);
        done(maker, "second", how % 3);
        return;
    }
    if (p->timer) { p->timer = 0, done(p->id, "timeout", 0); return; }
    if (p->lock) driver_pdl_lock(p->lock);
    ErlDrvSizeT n = driver_sizeq(p->port);
    /* The port is closed and has something left to write. */
    if (n) note("w"), driver_set_timer(p->port, 1), driver_deq(p->port, n > 100 ? 100 : n);
    if (p->lock) driver_pdl_unlock(p->lock);
}
static void ready_input(ErlDrvData d, ErlDrvEvent event)
{
    /* Different ports can read at once, even on threads with small stacks. */
    enum { capacity = 70000 };
    char *all = driver_alloc(capacity);
    if (!all) { driver_failure_posix(((Port *)d)->port, ENOMEM); return; }
    ssize_t n = read((int)(long)event, all, capacity);
    unsigned h = 7;
    for (ssize_t i = 0; i < n; i++) h = (h * 31 + (unsigned char)all[i]) % 1000003;
    driver_free(all);
    Port *p = (Port *)d;
    if (p->taken) {
        /* This was the file of another port. */
        close(p->taken - 1), p->taken = 0;
        driver_select(p->port, event, ERL_DRV_READ | ERL_DRV_USE, 0);
        done(p->maker, "taken", (int)n);
        driver_exit(p->port, 0);
        return;
    }
    if (n > 0) {
        ErlDrvTermData t[] = {ERL_DRV_ATOM, driver_mk_atom("read"), ERL_DRV_INT, (ErlDrvTermData)n, ERL_DRV_INT, (ErlDrvTermData)h, ERL_DRV_TUPLE, 3};
        erl_drv_output_term(p->id, t, sizeof t / sizeof *t);
    }
}
static void ready_async(ErlDrvData d, ErlDrvThreadData data)
{
    Job *j = (Job *)data;
    done(((Port *)d)->id, "async", j->n);
    driver_free(j);
}
static void process_exit(ErlDrvData d, ErlDrvMonitor *m)
{
    Port *p = (Port *)d;
    note(driver_compare_monitors(m, &p->sight) == 0 && driver_get_monitored_process(p->port, m) != driver_term_nil ? "x" : "?");
}
/* It does not remove the drivers it has added, though the documentation says so: OTP would wait for its own lock. */
static void finish(void)
{
    driver_free(said), erl_drv_mutex_destroy(log_lock);
}
static int init(void)
{
    said = driver_alloc(ROOM), log_lock = erl_drv_mutex_create("notes"), noted[0] = 0;
    return said && log_lock ? 0 : -1;
}

/* Says which pieces it got. */
static void outputv(ErlDrvData d, ErlIOVec *v)
{
    Port *p = (Port *)d;
    char text[200];
    unsigned h = 7;
    size_t n = 0;
    for (int i = 0; i < v->vsize; i++) {
        for (size_t k = 0; k < v->iov[i].iov_len; k++) h = h * 31 + (unsigned char)v->iov[i].iov_base[k];
        n += v->iov[i].iov_len;
        ErlDrvBinary *b = v->binv[i];
        if (b && v->iov[i].iov_len && (v->iov[i].iov_base < b->orig_bytes || v->iov[i].iov_base + v->iov[i].iov_len > b->orig_bytes + b->orig_size)) n = 0;
    }
    int used = snprintf(text, sizeof text, "%d %d %u %d", (int)v->size, (int)n, h, v->iov[0].iov_len == 0 && !v->binv[0]);
    driver_outputv(p->port, text, (ErlDrvSizeT)used, v, v->size > 3 ? 3 : 0);
}
/* The first byte says what to do with the rest, a term in the external format. */
static ErlDrvSSizeT call(ErlDrvData d, unsigned command, char *at, ErlDrvSizeT n, char **to, ErlDrvSizeT room, unsigned *flags)
{
    static char kept[ROOM];
    (void)d;
    switch (command) {
    case 0: return -1;
    case 1:
        /* The answer is in memory that stays the driver's. */
        if (n > sizeof kept) return -1;
        memcpy(kept, at, n), *to = kept, *flags = DRIVER_CALL_KEEP_BUFFER;
        return (ErlDrvSSizeT)n;
    case 2: memcpy(*to, "\203a\7", 3); return 3;
    case 3: memcpy(*to, "no term", 7); return 7;
    default:
        if (n > room) *to = driver_alloc(n);
        memcpy(*to, at, n);
        return (ErlDrvSSizeT)n;
    }
}
static ErlDrvSSizeT control(ErlDrvData d, unsigned command, char *at, ErlDrvSizeT n, char **to, ErlDrvSizeT room)
{
    Port *p = (Port *)d;
    if (command == 99) return -1;
    int flags = command == 1 ? PORT_CONTROL_FLAG_BINARY : 0, gone = 0;
    said_used = 0;
    p->due = 0;
    for (ErlDrvSizeT i = 0; i + 2 < n; i += 3) {
        int what = (unsigned char)at[i], a = (unsigned char)at[i + 1], b = (unsigned char)at[i + 2];
        say("/%d ", what);
        if (what <= 4) of_bytes(p, what, a, b);
        else if (what <= 11 || what == 14) of_queue(p, what, a, b);
        else if (what <= 13) of_memory(p, what, a, b);
        else if (what >= 15 && what <= 19) of_terms(p, what, a, b);
        else if (what <= 28) of_port(p, what, a, b);
        else if (what <= 34) of_events(p, what, a, b);
        else if (what == 35) of_locks(0);
        else if (what == 36) of_time(a);
        else if (what == 37) of_system(p, a);
        else if (what == 38) say("%s ", erl_errno_id(a));
        else if (what == 39) { add_driver_entry(&late_entry), add_driver_entry(&plain_entry); }
        else if (what == 40) { erl_drv_mutex_lock(log_lock), say("%s ", noted), noted[0] = 0, erl_drv_mutex_unlock(log_lock); }
        else if (what == 41) say("%d ", remove_driver_entry(&late_entry));
        else if (what == 42) say("%d ", remove_driver_entry(&plain_entry));
        else if (what == 43) say("%d ", driver_lock_driver(p->port));
        else if (what == 45) of_locks(1);
        else if (what == 46) {
            ErlDrvTid tid;
            Job j = {p, a, 0, NULL};
            int code = erl_drv_thread_create("sequence", &tid, in_sequence, &j, NULL);
            if (!code) code = erl_drv_thread_join(tid, NULL);
            say("%d ", code);
            sequence(p->id, a);
        } else if (what == 44) {
            /* With the port `p` may go. */
            set_port_control_flags(p->port, flags), gone = 1;
            ends(p, a), say("|0");
            break;
        }
    }
    if (!gone) say("|%d", p->due), set_port_control_flags(p->port, flags);
    if (command > 1) return *to = NULL, 0;
    if (said_used <= room) return memcpy(*to, said, said_used), (ErlDrvSSizeT)said_used;
    if (flags) {
        ErlDrvBinary *b = driver_alloc_binary(said_used);
        memcpy(b->orig_bytes, said, said_used);
        *to = (char *)b;
    } else *to = memcpy(driver_alloc(said_used), said, said_used);
    return (ErlDrvSSizeT)said_used;
}

static ErlDrvEntry entry = {.init = init, .start = start, .stop = stop, .ready_input = ready_input, .driver_name = NAMED(NAME), .finish = finish, .control = control,
    .timeout = timeout, .outputv = outputv, .ready_async = ready_async, .flush = flush, .call = call, .extended_marker = ERL_DRV_EXTENDED_MARKER,
    .major_version = ERL_DRV_EXTENDED_MAJOR_VERSION, .minor_version = ERL_DRV_EXTENDED_MINOR_VERSION, .driver_flags = FLAGS, .process_exit = process_exit, .stop_select = stop_select, .emergency_close = emergency_close};
DRIVER_INIT(NAME) { return &entry; }
