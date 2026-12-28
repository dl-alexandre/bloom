/* The threads of the schedulers.
 *
 * Each runs one function of the engine, `vm_scheduler`, from its beginning to the end of the program. This is the only place where C calls Blood, and
 * it does so with an empty stack: nothing of C is in between when that function has a trap or ends the program. */
#define _GNU_SOURCE
#include "library.h"
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>

extern void vm_scheduler(uint64_t seat, uint64_t number);

struct Start { uint64_t seat, number; };

static void *run(void *at)
{
    struct Start s = *(struct Start *)at;
    free(at);
    vm_scheduler(s.seat, s.number);
    return NULL;
}

/* Starts a scheduler. Its stack is as large as that of the first thread, for the engine is the same. */
int32_t vm_nif_start(uint64_t seat, uint64_t number)
{
    struct Start *s = malloc(sizeof *s);
    if (!s) return -1;
    *s = (struct Start){seat, number};
    pthread_attr_t how;
    pthread_attr_init(&how);
    pthread_attr_setdetachstate(&how, PTHREAD_CREATE_DETACHED);
    struct rlimit most;
    size_t size = getrlimit(RLIMIT_STACK, &most) || most.rlim_cur == RLIM_INFINITY || most.rlim_cur < 8 << 20 ? 8 << 20 : (size_t)most.rlim_cur;
    if (size > 64 << 20) size = 64 << 20;
    pthread_attr_setstacksize(&how, size);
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
    return at == MAP_FAILED ? 0 : (uint64_t)at;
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
struct Bed { pthread_mutex_t lock; pthread_cond_t come; uint32_t calls; char apart[128 - sizeof(pthread_mutex_t) - sizeof(pthread_cond_t) - 4]; };
/* Ordinary, dirty CPU, dirty I/O and host. See found in cli/schedulers.blood. */
static struct Bed beds[2 * 1024 + 10 + 1];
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

/* Sleeps for so many nanoseconds, or forever if they are all ones. Answers whether somebody has woken it. */
uint32_t vm_nif_sleep(uint32_t bed, uint64_t ns)
{
    pthread_once(&made, make_beds);
    struct Bed *b = &beds[bed];
    int code = 0;
    pthread_mutex_lock(&b->lock);
    if (ns == UINT64_MAX) {
        while (!b->calls) pthread_cond_wait(&b->come, &b->lock);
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
        while (!b->calls && code == 0) code = pthread_cond_timedwait(&b->come, &b->lock, &t);
#endif
    }
    bool woken = b->calls > 0;
    if (woken) b->calls--;
    pthread_mutex_unlock(&b->lock);
    return woken;
}
void vm_nif_rouse(uint32_t bed)
{
    pthread_once(&made, make_beds);
    struct Bed *b = &beds[bed];
    pthread_mutex_lock(&b->lock);
    b->calls++;
    pthread_cond_signal(&b->come);
    pthread_mutex_unlock(&b->lock);
}

/* Ends the program while other threads still run. `exit` would take apart what they use. */
void vm_nif_leave(int32_t status)
{
    fflush(NULL);
    _exit(status);
}
