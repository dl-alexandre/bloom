/* The threads of the schedulers.
 *
 * Each runs one function of the engine, `vm_scheduler`, from its beginning to the end of the program. This is the only place where C calls Blood, and
 * it does so with an empty stack: nothing of C is in between when that function has a trap or ends the program. */
#define _GNU_SOURCE
#include "library.h"
#include <pthread.h>
#ifdef __GLIBC__
#include <malloc.h>
#endif
#include <sched.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <errno.h>
#include <poll.h>
#include <sys/eventfd.h>
#endif

/* Standalone library tests omit the engine entry point. */
extern void vm_scheduler(uint64_t seat, uint64_t number) __attribute__((weak));

struct Start { uint64_t seat, number; };

static void *run(void *at)
{
    struct Start s = *(struct Start *)at;
    free(at);
    vm_scheduler(s.seat, s.number);
    return NULL;
}

static size_t stack_size(void)
{
    struct rlimit most;
    size_t size = getrlimit(RLIMIT_STACK, &most) || most.rlim_cur == RLIM_INFINITY || most.rlim_cur < 8 << 20 ? 8 << 20 : (size_t)most.rlim_cur;
    if (size > 64 << 20) size = 64 << 20;
    return size;
}

void vm_nif_no_room(void)
{
    fputs("vm.cli: insufficient address space for shared tables and scheduler stacks\n", stderr);
    _exit(2);
}

bool vm_nif_unlimited(void)
{
    struct rlimit limit;
    return !getrlimit(RLIMIT_AS, &limit) && limit.rlim_cur == RLIM_INFINITY;
}

/* Probe the remaining address space before creating any aliases. Allow
 * 12 GiB for the large vectors including the JIT, plus the tables that
 * keep their full size, thread stacks, native seats and working memory.
 * A probe also accounts for mappings inherited from the launcher. */
uint64_t vm_nif_table_scale(uint64_t threads)
{
    if (vm_nif_unlimited()) return 1;
    const uint64_t mib = 1u << 20;
    uint64_t spare = 768 * mib + threads * (stack_size() + 8 * mib);
    for (uint64_t scale = 1; scale <= 32; scale *= 2) {
        uint64_t bytes = spare + 12288 * mib / scale;
        void *at = mmap(NULL, bytes, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
        if (at == MAP_FAILED) continue;
        munmap(at, bytes);
#ifdef __GLIBC__
        /* Otherwise each thread can reserve another 64 MiB arena. */
        if (scale > 1) mallopt(M_ARENA_MAX, 4);
#endif
        return scale;
    }
    vm_nif_no_room();
    return 0;
}

/* Starts a scheduler. Its stack is as large as that of the first thread, for the engine is the same. */
int32_t vm_nif_start(uint64_t seat, uint64_t number)
{
    if (!vm_scheduler) return -1;
    struct Start *s = malloc(sizeof *s);
    if (!s) return -1;
    *s = (struct Start){seat, number};
    pthread_attr_t how;
    pthread_attr_init(&how);
    pthread_attr_setdetachstate(&how, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&how, stack_size());
    pthread_t t;
    int code = pthread_create(&t, &how, run, s);
    pthread_attr_destroy(&how);
    if (code) free(s);
    return code;
}

/* Room for tables that never move: blank, and nothing of it is there before somebody writes to it. */
uint64_t vm_nif_room(uint64_t bytes)
{
    void *at = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
    if (at == MAP_FAILED) vm_nif_no_room();
    return (uint64_t)at;
}

/* Two words of this thread, to write something down in. */
uint64_t vm_nif_pair(void)
{
    static _Thread_local uint64_t pair[2];
    return (uint64_t)pair;
}

/* How many processors this program may use. */
int32_t vm_nif_processors(void)
{
#ifdef __linux__
    cpu_set_t set;
    if (sched_getaffinity(0, sizeof set, &set) == 0 && CPU_COUNT(&set) > 0) return CPU_COUNT(&set);
#endif
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    return n > 0 ? (int32_t)n : 1;
}

/* ---- waiting */

/* Between two looks at something that others hold: at first only a breath, then the processor goes to others, for whoever is waited for may need it. */
void vm_nif_pause(uint32_t looks)
{
    if (looks < 64) {
#if defined(__x86_64__)
        for (int i = 0; i < 16; i++) __builtin_ia32_pause();
#elif defined(__aarch64__)
        for (int i = 0; i < 16; i++) __asm__ volatile("yield");
#endif
        return;
    }
    if (looks < 128) {
        sched_yield();
        return;
    }
    struct timespec t = {0, looks < 256 ? 20000 : 200000};
    nanosleep(&t, NULL);
}

/* Where schedulers sleep. Who is woken too early finds that out here and does not sleep. */
struct Bed { pthread_mutex_t lock; pthread_cond_t come; uint32_t calls; int bell; bool polling, reading; char apart[128 - sizeof(pthread_mutex_t) - sizeof(pthread_cond_t) - 8 - 2 * sizeof(bool)]; };
/* Ordinary, dirty CPU, dirty I/O host and file worker. See found in cli/schedulers.blood. */
static struct Bed beds[2 * 1024 + 10 + 2];
static pthread_once_t made = PTHREAD_ONCE_INIT;
static void make_beds(void)
{
    pthread_condattr_t how;
    pthread_condattr_init(&how);
#ifndef __APPLE__
    pthread_condattr_setclock(&how, CLOCK_MONOTONIC);
#endif
    for (size_t i = 0; i < sizeof beds / sizeof *beds; i++) pthread_mutex_init(&beds[i].lock, NULL), pthread_cond_init(&beds[i].come, &how);
    pthread_condattr_destroy(&how);
}

/* One hint, usually the scheduler that just ran the port. Beds never
 * move. Check under the bed lock in case the sleeper has already left.
 * Interrupting this wait counts as a timeout, never as a rouse. Only
 * the runtime may remove a scheduler from its sleeping list. */
static _Atomic(struct Bed *) poller;
/* Held across publication and interruption. A signal issued before
 * ppoll starts stays readable. Ordinary wake credits still live in calls. */
static void signal_bed(struct Bed *b)
{
#ifdef __linux__
    if (b->reading) {
        uint64_t one = 1;
        while (write(b->bell - 1, &one, sizeof one) < 0 && errno == EINTR) {}
        return;
    }
#endif
    pthread_cond_signal(&b->come);
}

#ifdef __linux__
int wait_read(uint32_t bed, uint64_t ns, int fd)
{
    pthread_once(&made, make_beds);
    struct Bed *b = &beds[bed];
    pthread_mutex_lock(&b->lock);
    if (!b->calls && !b->bell) b->bell = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK) + 1;
    bool ready = false;
    if (!b->calls && b->bell) {
        b->polling = b->reading = true;
        atomic_store(&poller, b);
        struct pollfd fds[2] = {{fd, POLLIN, 0}, {b->bell - 1, POLLIN, 0}};
        /* Defer only a short reply. Long waits belong to the shared watcher. */
        struct timespec limit = {0, ns < 150000 ? (long)ns : 150000};
        pthread_mutex_unlock(&b->lock);
        int n = ppoll(fds, 2, &limit, NULL);
        pthread_mutex_lock(&b->lock);
        b->reading = false;
        if (!b->polling || b->calls) {
            uint64_t value;
            while (read(b->bell - 1, &value, sizeof value) < 0 && errno == EINTR) {}
        }
        b->polling = false;
        ready = n > 0 && (fds[0].revents & (POLLIN | POLLHUP | POLLERR));
    }
    int result = ready ? -1 : 0;
    if (b->calls) b->calls--, result = 1;
    pthread_mutex_unlock(&b->lock);
    return result;
}
#endif

bool wake_for_port(void)
{
    struct Bed *b = atomic_exchange(&poller, NULL);
    if (!b) return false;
    pthread_mutex_lock(&b->lock);
    bool found = b->polling;
    if (found) {
        b->polling = false;
        signal_bed(b);
    }
    pthread_mutex_unlock(&b->lock);
    return found;
}

/* Sleeps for so many nanoseconds, or forever if they are all ones. Answers whether somebody has woken it. */
static uint32_t sleep_on(uint32_t bed, uint64_t ns, bool ports)
{
    pthread_once(&made, make_beds);
    struct Bed *b = &beds[bed];
    int code = 0;
    pthread_mutex_lock(&b->lock);
    if (ports) {
        b->polling = true;
        atomic_store(&poller, b);
    }
    if (ns == UINT64_MAX) {
        while (!b->calls && (!ports || b->polling)) pthread_cond_wait(&b->come, &b->lock);
    } else {
        if (ns > 3600000000000u) ns = 3600000000000u;
#ifdef __APPLE__
        struct timespec t = {(time_t)(ns / 1000000000), (long)(ns % 1000000000)};
        if (!b->calls) code = pthread_cond_timedwait_relative_np(&b->come, &b->lock, &t);
#else
        struct timespec t;
        clock_gettime(CLOCK_MONOTONIC, &t);
        ns += (uint64_t)t.tv_nsec;
        t.tv_sec += (time_t)(ns / 1000000000), t.tv_nsec = (long)(ns % 1000000000);
        while (!b->calls && (!ports || b->polling) && code == 0) code = pthread_cond_timedwait(&b->come, &b->lock, &t);
#endif
    }
    b->polling = false;
    bool woken = b->calls > 0;
    if (woken) b->calls--;
    pthread_mutex_unlock(&b->lock);
    return woken;
}
uint32_t vm_nif_sleep(uint32_t bed, uint64_t ns) { return sleep_on(bed, ns, false); }
uint32_t vm_nif_poll_sleep(uint32_t bed, uint64_t ns) { return sleep_on(bed, ns, true); }
void vm_nif_rouse(uint32_t bed)
{
    pthread_once(&made, make_beds);
    struct Bed *b = &beds[bed];
    pthread_mutex_lock(&b->lock);
    b->calls++;
    signal_bed(b);
    pthread_mutex_unlock(&b->lock);
}

/* Ends the program while other threads still run. `exit` would take apart what they use. */
void vm_nif_leave(int32_t status)
{
    fflush(NULL);
    _exit(status);
}
