/* Where a library runs, and how it talks to the engine.
 *
 * Each thread of the engine has a second stack, its *seat*. A native function runs there. When it needs the engine it writes a
 * question down and switches back, the engine answers with ordinary Blood code, and then it goes on. So the engine is never
 * entered from C, and nothing of it is on the stack that a library may damage or leave by a jump.
 *
 * A thread that a library started has no seat. It puts its question into a queue and waits. The engine looks there between
 * two turns, or while a library on a seat waits for something. */
#include "driver.h"
#include <dlfcn.h>
#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#ifdef __APPLE__
#include <fcntl.h>
#include <sys/event.h>
#endif
#include <unistd.h>

const Word *_Atomic literal_words;
unsigned char *_Atomic literal_bytes;

struct Seat {
    /* Where the engine goes on, where a library that waits for an answer does, and where a job begins. */
    void *engine_stack, *library_stack, *top;
    struct enif_environment_t *call;
    /* Whether the library runs. */
    bool active;
    int what;
    /* The job: what to do, and with what. */
    Word job[8];
    int count;
    ERL_NIF_TERM arguments[256];
    /* What the library waits for, or NULL. Once its job is done, `ended` says how. */
    struct Question *question, ended;
};
static _Thread_local struct Seat *seat;

#define STACK_SIZE (8u << 20)

/* ---- from one stack to the other
 *
 * `vm_nif_enter` stores where this stack is, runs `work` on the other one and comes back when that returns: to the engine's place
 * of then, for meanwhile `vm_nif_switch` may have been there and back. It stores where this stack is and goes on with the other.
 * So a function that asks nothing is an ordinary call to the processor, which foresees where calls return to. */

void vm_nif_enter(void **from, void *top, void (*work)(struct Seat *), struct Seat *seat);
void vm_nif_switch(void **from, void *to);
#ifdef __APPLE__
#define SYMBOL(name) "_" name
#else
#define SYMBOL(name) name
#endif
#if defined(__aarch64__)
#define KEEP "stp x29, x30, [sp, #-160]!\nstp x19, x20, [sp, #16]\nstp x21, x22, [sp, #32]\nstp x23, x24, [sp, #48]\nstp x25, x26, [sp, #64]\nstp x27, x28, [sp, #80]\n" \
             "stp d8, d9, [sp, #96]\nstp d10, d11, [sp, #112]\nstp d12, d13, [sp, #128]\nstp d14, d15, [sp, #144]\n" \
             "mov x9, sp\nstr x9, [x0]\n"
#define RESTORE "ldp d14, d15, [sp, #144]\nldp d12, d13, [sp, #128]\nldp d10, d11, [sp, #112]\nldp d8, d9, [sp, #96]\n" \
                "ldp x27, x28, [sp, #80]\nldp x25, x26, [sp, #64]\nldp x23, x24, [sp, #48]\nldp x21, x22, [sp, #32]\nldp x19, x20, [sp, #16]\nldp x29, x30, [sp], #160\nret\n"
__asm__(".text\n.p2align 2\n.globl " SYMBOL("vm_nif_switch") "\n" SYMBOL("vm_nif_switch") ":\n" KEEP "mov sp, x1\n" RESTORE
        ".globl " SYMBOL("vm_nif_enter") "\n" SYMBOL("vm_nif_enter") ":\n" KEEP "mov x19, x0\nmov sp, x1\nmov x0, x3\nblr x2\nldr x9, [x19]\nmov sp, x9\n" RESTORE);
#elif defined(__x86_64__)
#define KEEP "pushq %rbp\npushq %rbx\npushq %r12\npushq %r13\npushq %r14\npushq %r15\nmovq %rsp, (%rdi)\n"
#define RESTORE "popq %r15\npopq %r14\npopq %r13\npopq %r12\npopq %rbx\npopq %rbp\nretq\n"
__asm__(".text\n.globl " SYMBOL("vm_nif_switch") "\n" SYMBOL("vm_nif_switch") ":\n" KEEP "movq %rsi, %rsp\n" RESTORE
        ".globl " SYMBOL("vm_nif_enter") "\n" SYMBOL("vm_nif_enter") ":\n" KEEP "movq %rdi, %rbx\nmovq %rsi, %rsp\nmovq %rcx, %rdi\ncallq *%rdx\nmovq (%rbx), %rsp\n" RESTORE);
#else
#error "no way to change stacks on this processor yet"
#endif

/* ---- jobs */

static _Atomic int queued;

static ERL_NIF_TERM number_of(int n) { return small((int64_t)n) ^ FACE; }

static ERL_NIF_TERM begun(struct Library *l, int code)
{
    l->begins = false;
    l->begun = code == 0;
    settle_types(l, l->begun);
    return number_of(code);
}

enum { DO_UNPIN = 10, DO_DELAY_HALT };

static ERL_NIF_TERM run_job(struct Seat *s)
{
    struct enif_environment_t *env = s->call;
    struct Library *l = (struct Library *)s->job[1];
    switch (s->job[0]) {
    case DO_LOAD: {
        l->begins = true;
        return begun(l, l->entry->load ? l->entry->load(env, &l->data, s->arguments[0]) : 0);
    }
    case DO_UPGRADE: {
        struct Library *old = (struct Library *)s->job[2];
        void *original = library_data(old), *before = original;
        l->begins = true;
        int code = l->entry->upgrade(env, &l->data, &before, s->arguments[0]);
        if (before != original) __atomic_store_n(&old->data, before, __ATOMIC_RELEASE);
        return begun(l, code);
    }
    case DO_UNLOAD:
        end_types(l);
        library_done(l);
        return atom(0);
    case DO_RELEASE: release((struct Resource *)s->job[2]); return atom(0);
    case DO_DOWN: watch_ended(s->job[2], s->arguments[0]); return atom(0);
    case DO_HALT:
        if (l->on_halt) l->on_halt(library_data(l));
        return atom(0);
    case DO_UNPIN: library_done(l); return atom(0);
    case DO_DELAY_HALT: return number_of(l->delay_halt);
    case DO_DRIVE: return drive(env, s->job[2], s->arguments, s->ended.a + 1);
    }
    return atom(0);
}

static void settle_fresh(struct enif_environment_t *env);

/* Does the job, on the stack of the library. */
static void work(struct Seat *s)
{
    struct enif_environment_t *env = s->call;
    ERL_NIF_TERM t;
    if (likely(s->job[0] == DO_CALL || s->job[0] == DO_PINNED)) {
        /* A long call acquired its own reference before leaving the engine.
         * An upgrade changes the pointer for subsequent calls only. */
        env->in_call = true;
        env->call_data = library_data(env->library);
        t = ((ERL_NIF_TERM(*)(ErlNifEnv *, int, const ERL_NIF_TERM[]))s->job[2])(env, s->count, s->arguments);
        env->in_call = false;
        if (s->job[0] == DO_PINNED) library_done(env->library);
    } else t = run_job(s);
    /* What other threads have done until now must be seen after this call. */
    if (unlikely(queued)) serve_strangers();
    struct Question *q = &s->ended;
    if (likely(!env->raised && !env->next)) {
        q->what = DONE;
        /* No library may answer 0. The engine says so. */
        q->a[0] = t ? inner(env, t) : HEADER;
    } else if (env->raised) {
        q->what = RAISED;
        q->a[0] = inner(env, env->reason);
    } else {
        q->what = LATER;
        q->a[0] = (Word)env->next;
        q->a[1] = (Word)env->next_count;
        q->a[2] = (Word)env->next_flags;
        q->a[3] = (Word)env->next_name;
        q->a[4] = strlen(env->next_name);
        q->a[5] = inner(env, env->reason);
    }
    q->a[7] = (Word)env->spent;
    if (env->fresh_used) settle_fresh(env);
}

static struct Seat *sit_down(void)
{
    struct Seat *s = calloc(1, sizeof *s);
    size_t page = (size_t)sysconf(_SC_PAGESIZE);
    char *memory = mmap(NULL, STACK_SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (!s || memory == MAP_FAILED) abort();
    mprotect(memory, page, PROT_NONE);
    s->top = memory + STACK_SIZE;
    s->call = new_environment();
    s->call->of_call = true;
    s->ended.env = s->call;
    seat = s;
    return s;
}

/* What was written to short binaries since the engine has them. */
static void settle_fresh(struct enif_environment_t *env)
{
    for (uint32_t i = 0; i < env->fresh_used; i++) {
        struct Fresh *f = &env->fresh[i];
        if (f->size) memcpy(f->offset < env->byte_base ? env->bytes + f->offset : env->more_bytes + (f->offset - env->byte_base), f->at, f->size);
    }
}

static void write_question(Word *talk, struct Question *q)
{
    talk[0] = q->env ? q->env->number : 0;
    talk[1] = q->env ? q->env->used : 0;
    talk[2] = q->env ? q->env->bytes_used : 0;
    /* Without an environment nothing changes, wherever that is. */
    talk[3] = q->env ? q->env->of_call : 1;
    memcpy(talk + 4, q->a, sizeof q->a);
}
static void read_answer(const Word *talk, struct Question *q, const Word *words, size_t n, unsigned char *bytes, size_t m)
{
    if (q->env) {
        q->env->words = words;
        q->env->base = n;
        q->env->used = 0;
        q->env->bytes = bytes;
        q->env->byte_base = m;
        q->env->bytes_used = 0;
        q->env->known = true;
    }
    memcpy(q->a, talk + 4, sizeof q->a);
}

/* Begins a job, or goes on after an answer. Answers what the library wants: talk[0] the number of the environment, talk[1]
 * and [2] how many words and bytes were added to it, talk[3] whether it is that of the call, and from talk[4] on the question. */
uint32_t vm_nif_go(Word *talk, size_t talk_size, const Word *words, size_t n, unsigned char *bytes, size_t m, const Word *literals, size_t literals_size,
                   unsigned char *text, size_t text_size)
{
    (void)literals_size, (void)text_size;
    struct Seat *s = seat ? seat : sit_down();
    literal_words = literals;
    literal_bytes = text;
    s->active = true;
    if (s->question) {
        read_answer(talk, s->question, words, n, bytes, m);
        s->question = NULL;
        vm_nif_switch(&s->engine_stack, s->library_stack);
    } else {
        /* talk: what to do, the library, an address, the process, the number of arguments, and those. */
        struct enif_environment_t *env = s->call;
        if (env->pieces || env->later) drop_memory(env);
        env->fresh_used = env->lent_used = 0;
        env->words = words, env->base = n, env->used = 0;
        env->bytes = bytes, env->byte_base = m, env->bytes_used = 0;
        env->raised = false, env->next = NULL, env->spent = 0;
        s->job[0] = talk[0], s->job[1] = talk[1], s->job[2] = talk[2];
        env->library = (struct Library *)talk[1];
        env->self = talk[3];
        Word count = talk[4];
        if (count > talk_size - 5 || count > 255) abort();
        s->count = (int)count;
        for (Word i = 0; i < count; i++) s->arguments[i] = outer(env, talk[5 + i]);
        vm_nif_enter(&s->engine_stack, s->top, work, s);
    }
    s->active = false;
    /* If the library waits for nothing, its job has ended. */
    struct Question *q = s->question ? s->question : &s->ended;
    if (likely(q == &s->ended && q->what == DONE)) {
        talk[0] = s->call->number, talk[1] = s->call->used, talk[2] = s->call->bytes_used, talk[3] = 1, talk[4] = q->a[0], talk[11] = q->a[7];
        /* What a job for a driver says of the port. */
        if (s->job[0] == DO_DRIVE) memcpy(talk + 5, q->a + 1, 6 * sizeof *talk);
        return DONE;
    }
    write_question(talk, q);
    return (uint32_t)q->what;
}

/* Copies what was added to an environment to the end of the engine's memory. */
void vm_nif_take(Word number, Word *words, size_t n, unsigned char *bytes, size_t m)
{
    struct enif_environment_t *env = environment_at(number);
    /* Neither is there before something has been added, and `memcpy` takes no null address, not even for nothing. */
    if (n) memcpy(words, env->more, n * sizeof(Word));
    if (m) memcpy(bytes, env->more_bytes, m);
}

/* The same with the words and the bytes of an environment that lie where they were seen last: `vm_nif_place` and `vm_nif_address`. They stay there,
 * for nobody but the thread that has the environment changes it. */
uint32_t vm_nif_go_there(Word *talk, size_t talk_size, Word words, Word n, Word bytes, Word m, const Word *literals, size_t literals_size, unsigned char *text, size_t text_size)
{
    return vm_nif_go(talk, talk_size, (const Word *)words, n, (unsigned char *)bytes, m, literals, literals_size, text, text_size);
}
Word vm_nif_place(const Word *words, size_t n) { return (void)n, (Word)words; }

/* ---- questions */

static pthread_mutex_t queue_lock = PTHREAD_MUTEX_INITIALIZER;
/* Those that the engine has yet to take over, those it has, and the one it answers. */
static struct Question *queue_first, *queue_last, *batch, *served;
/* It waits, and has to be woken. */
static bool asleep;
/* A scheduler has something for the thread that waits here. */
static _Atomic bool called;

/* Where the engine waits when it has nothing to do, and how another thread ends that. Everything here happens under the lock.
 *
 * macOS lets those that sleep, poll or wait for a condition wait up to half as long again. Only a timer that is called critical is
 * on time. */
#ifdef __APPLE__
static int events = -1;
static void wake_engine(void)
{
    struct kevent e;
    EV_SET(&e, 2, EVFILT_USER, 0, NOTE_TRIGGER, 0, NULL);
    if (events >= 0) kevent(events, &e, 1, NULL, 0, NULL);
}
static void wait_there(int64_t ns)
{
    struct kevent e[2];
    if (events < 0) {
        events = kqueue();
        fcntl(events, F_SETFD, FD_CLOEXEC);
        EV_SET(&e[0], 2, EVFILT_USER, EV_ADD | EV_CLEAR, 0, 0, NULL);
        kevent(events, e, 1, NULL, 0, NULL);
    }
    EV_SET(&e[0], 1, EVFILT_TIMER, EV_ADD | EV_ONESHOT, NOTE_CRITICAL | NOTE_NSECONDS, ns, NULL);
    pthread_mutex_unlock(&queue_lock);
    kevent(events, e, ns < 0 ? 0 : 1, e, 2, NULL);
    pthread_mutex_lock(&queue_lock);
}
#else
static pthread_cond_t question_came = PTHREAD_COND_INITIALIZER;
static void wake_engine(void) { pthread_cond_signal(&question_came); }
static void wait_there(int64_t ns)
{
    struct timespec t;
    if (ns < 0) {
        pthread_cond_wait(&question_came, &queue_lock);
        return;
    }
    clock_gettime(CLOCK_REALTIME, &t);
    ns += t.tv_nsec;
    t.tv_sec += ns / 1000000000, t.tv_nsec = ns % 1000000000;
    pthread_cond_timedwait(&question_came, &queue_lock, &t);
}
#endif

/* For a thread that has no question but news. */
void wake_from_outside(void)
{
    pthread_mutex_lock(&queue_lock);
    wake_engine();
    pthread_mutex_unlock(&queue_lock);
}

bool on_seat(void) { return seat && seat->active; }

static void enqueue(struct Question *q)
{
    q->next = NULL;
    if (queue_last) queue_last->next = q; else queue_first = q;
    queue_last = q;
    queued++;
    if (asleep) wake_engine();
}

/* The processes that threads have sent something to. The engine takes them out again when they end, so that threads need not ask it
 * whether they are alive. Everything here happens under the lock. */
static Word *known;
static size_t known_used, known_room;
/* A termination without a seat can withdraw the entire fast path before
 * sending DOWN. Common serializes removals and the subsequent reset. */
static const _Atomic Word *invalidated;
void vm_nif_forget_cache(void)
{
    pthread_mutex_lock(&queue_lock);
    free(known);
    known = NULL;
    known_room = known_used = 0;
    invalidated = NULL;
    pthread_mutex_unlock(&queue_lock);
}
static size_t place_of(Word address)
{
    size_t i = (address ^ address >> 32) * 0x9e3779b97f4a7c15 >> 20 & (known_room - 1);
    while (known[i] && known[i] != address) i = (i + 1) & (known_room - 1);
    return i;
}
static void add_known(Word address)
{
    if (2 * known_used >= known_room) {
        Word *old = known;
        size_t n = known_room;
        known_room = n ? 2 * n : 64;
        known = calloc(known_room, sizeof *known);
        if (!known) abort();
        for (size_t i = 0; i < n; i++) if (old[i]) known[place_of(old[i])] = old[i];
        free(old);
    }
    size_t i = place_of(address);
    known_used += !known[i];
    known[i] = address;
}
/* This process has ended. */
void vm_nif_gone(Word address)
{
    pthread_mutex_lock(&queue_lock);
    size_t i = known_room ? place_of(address) : 0;
    if (known_room && known[i]) {
        known[i] = 0, known_used--;
        /* Those after it may have been moved out of its place. */
        for (i = (i + 1) & (known_room - 1); known[i]; i = (i + 1) & (known_room - 1)) {
            Word a = known[i];
            known[i] = 0;
            known[place_of(a)] = a;
        }
    }
    pthread_mutex_unlock(&queue_lock);
}

bool leave(const struct Question *q)
{
    enum { MOST = 100000 };
    struct Question *own = malloc(sizeof *own);
    if (!own) abort();
    *own = *q;
    own->left = true;
    if (q->env && q->env->fresh_used) settle_fresh(q->env);
    pthread_mutex_lock(&queue_lock);
    /* A direct read on the sole scheduler must never block asking
     * itself for a wake. It drains this notice on the very next turn. */
    bool can = (taking_read && q->what == ASK_WAKE && !q->to) ||
               (queued < MOST && (!q->to || (known_room && known[place_of(q->to)] && !*invalidated)));
    if (can) enqueue(own);
    pthread_mutex_unlock(&queue_lock);
    if (!can) free(own);
    return can;
}

void ask(struct Question *q)
{
    if (q->env && q->env->fresh_used) settle_fresh(q->env);
    struct Seat *s = seat;
    if (s && s->active) {
        /* What a thread has sent comes before what is sent here: this call may have waited for the thread. */
        if (unlikely(queued) && q->what != ASK_STRANGERS) serve_strangers();
        s->question = q;
        vm_nif_switch(&s->library_stack, s->engine_stack);
        return;
    }
    q->answered = false;
    pthread_cond_init(&q->came, NULL);
    pthread_mutex_lock(&queue_lock);
    enqueue(q);
    while (!q->answered) pthread_cond_wait(&q->came, &queue_lock);
    pthread_mutex_unlock(&queue_lock);
    pthread_cond_destroy(&q->came);
}

Word ask4(struct enif_environment_t *env, int what, Word a, Word b, Word c, Word d)
{
    struct Question q = {.what = what, .env = env, .a = {a, b, c, d}};
    ask(&q);
    return q.a[0];
}

bool serve_strangers(void)
{
    if (!queued || !on_seat()) return false;
    ask4(NULL, ASK_STRANGERS, 0, 0, 0, 0);
    return true;
}

/* The next question of another thread. 0 if there is none, or after all that were there when the engine began to ask for them: it has
 * other things to do, too. */
uint32_t vm_nif_stranger(Word *talk, size_t size)
{
    (void)size;
    /* The common lock serializes batches. Until the last answer, other schedulers
     * must still see work in flight in ask() and work(), even after a join. */
    static int taken;
    if (!batch) {
        if (taken) {
            queued -= taken;
            taken = 0;
            return 0;
        }
        if (!queued) return 0;
        pthread_mutex_lock(&queue_lock);
        batch = queue_first;
        queue_first = queue_last = NULL;
        taken = queued;
        pthread_mutex_unlock(&queue_lock);
    }
    served = batch;
    batch = served->next;
    write_question(talk, served);
    return (uint32_t)served->what;
}
void vm_nif_answer(const Word *talk, size_t size, const Word *words, size_t n, unsigned char *bytes, size_t m, Word flag)
{
    (void)size;
    if (served->left) {
        if (served->env) put_away(served->env);
        free(served);
        served = NULL;
        return;
    }
    pthread_mutex_lock(&queue_lock);
    read_answer(talk, served, words, n, bytes, m);
    if (served->to && served->a[0]) {
        invalidated = (const _Atomic Word *)flag;
        add_known(served->to);
    }
    served->answered = true;
    pthread_cond_signal(&served->came);
    served = NULL;
    pthread_mutex_unlock(&queue_lock);
}

/* Ports for which something has happened on another thread. With several schedulers the first one that has a moment tells them, for that needs nothing of
 * the engine but a signal. */
static Word *woken;
static size_t woken_room;
static _Atomic size_t woken_count;
static _Atomic bool woken_are_taken;
static pthread_mutex_t woken_lock = PTHREAD_MUTEX_INITIALIZER;
_Thread_local bool taking_read;
bool leave_woken(Word address)
{
    if (!woken_are_taken) return false;
    pthread_mutex_lock(&woken_lock);
    if (woken_count == woken_room) {
        woken = realloc(woken, (woken_room = woken_room * 2 + 64) * sizeof *woken);
        if (!woken) abort();
    }
    bool first = !woken_count;
    woken[woken_count++] = address;
    pthread_mutex_unlock(&woken_lock);
    if (!first || taking_read || wake_for_port()) return true;
    /* The schedulers may all sleep. The thread that waits here does so with one eye open. */
    pthread_mutex_lock(&queue_lock);
    if (asleep) wake_engine();
    pthread_mutex_unlock(&queue_lock);
    return true;
}
/* Takes some of them, and answers how many. */
Word vm_nif_woken(Word *to, size_t most)
{
    if (!woken_count) {
        if (unlikely(!woken_are_taken)) woken_are_taken = true;
        return 0;
    }
    pthread_mutex_lock(&woken_lock);
    size_t n = woken_count < most ? woken_count : most;
    memcpy(to, woken, n * sizeof *to);
    memmove(woken, woken + n, (woken_count - n) * sizeof *woken);
    woken_count -= n;
    pthread_mutex_unlock(&woken_lock);
    return n;
}

/* The engine reads one file that may keep it waiting. A thread of its own watches that, so that there is one place to wait. */
static pthread_cond_t file_wanted = PTHREAD_COND_INITIALIZER;
static int watched = -1;
static _Atomic bool readable;

static void *watch_file(void *unused)
{
    (void)unused;
    pthread_mutex_lock(&queue_lock);
    for (;;) {
        while (watched < 0) pthread_cond_wait(&file_wanted, &queue_lock);
        struct pollfd p = {.fd = watched, .events = POLLIN};
        pthread_mutex_unlock(&queue_lock);
        int n = poll(&p, 1, -1);
        pthread_mutex_lock(&queue_lock);
        if (n < 0) continue;
        watched = -1;
        readable = true;
        wake_engine();
    }
    return NULL;
}

/* Ends the wait below, or the next one if nobody waits right now. */
void vm_nif_wake(void)
{
    if (called) return;
    pthread_mutex_lock(&queue_lock);
    called = true;
    if (asleep) wake_engine();
    pthread_mutex_unlock(&queue_lock);
}

/* Only a hint. The consumer still takes the queue lock before sleeping. */
bool vm_nif_incoming(void) { return woken_count || queued || called || readable; }

/* Waits for so many nanoseconds, below 0 forever, or until another thread has a question or `file` something to read. Answers
 * whether that has. */
uint32_t vm_nif_rest(int64_t ns, int file)
{
    if (ns == 0 && file < 0) return called = false;
    static bool watching;
    pthread_mutex_lock(&queue_lock);
    if (file >= 0 && watched < 0 && !readable) {
        pthread_t t;
        if (!watching && pthread_create(&t, NULL, watch_file, NULL) == 0) {
            pthread_detach(t);
            watching = true;
        }
        watched = file;
        pthread_cond_signal(&file_wanted);
    }
    asleep = true;
    if (ns && !queued && !readable && !called && !woken_count && !signal_came()) wait_there(ns);
    called = false;
    asleep = false;
    bool ready = file >= 0 && readable;
    if (ready) readable = false;
    pthread_mutex_unlock(&queue_lock);
    /* Somebody may have read it since. */
    struct pollfd p = {.fd = file, .events = POLLIN};
    return ready && poll(&p, 1, 0) > 0;
}

/* ---- bytes that go over */

/* A copy that the library half frees. */
Word vm_nif_keep(const unsigned char *from, size_t n)
{
    unsigned char *to = malloc(n + 1);
    if (!to) abort();
    memcpy(to, from, n);
    to[n] = 0;
    return (Word)to;
}
Word vm_nif_address(const unsigned char *at, size_t n) { (void)n; return (Word)at; }
void vm_nif_fetch(unsigned char *to, size_t n, Word from) { memcpy(to, (const void *)from, n); }

/* ---- libraries */

static struct Library *libraries;

static size_t say(unsigned char *to, size_t room, const char *what)
{
    size_t n = strlen(what);
    if (n > room) n = room;
    memcpy(to, what, n);
    return n;
}

/* The libraries that are always there, as they are in the BEAM. Their names have a colon in front. */
extern ErlNifEntry *own_zstd(void), *own_prim_socket(void), *own_prim_net(void);
static ErlNifEntry *own_entry(const char *path)
{
    return !strcmp(path, ":zstd") ? own_zstd() : !strcmp(path, ":prim_socket") ? own_prim_socket() : !strcmp(path, ":prim_net") ? own_prim_net() : NULL;
}

void *open_file_of(const char *path) { return dlopen(path, interface_minor() >= 18 ? RTLD_NOW | RTLD_LOCAL : RTLD_NOW); }

/* Opens a library. Answers its address, or 0 with a text in `why`, and in about[0] how long that is and in about[1] which kind of
 * failure it was. */
Word vm_nif_open(const char *path, unsigned char *why, size_t room, Word *about, size_t about_size)
{
    (void)about_size;
    bool own = path[0] == ':';
    ErlNifEntry *entry = own ? own_entry(path) : NULL;
    void *handle = own ? NULL : open_file_of(path);
    if (!handle && !entry) {
        const char *e = dlerror();
        about[0] = say(why, room, e ? e : "");
        about[1] = 1;
        return 0;
    }
    if (!own) {
        ErlNifEntry *(*init)(void) = (ErlNifEntry * (*)(void)) dlsym(handle, "nif_init");
        if (!init) init = (ErlNifEntry * (*)(void)) dlsym(handle, "_nif_init");
        if (!init) {
            const char *e = dlerror();
            about[0] = say(why, room, e ? e : "");
            about[1] = 2;
            dlclose(handle);
            return 0;
        }
        entry = init();
    }
    if (!entry) {
        about[0] = 0, about[1] = 3;
        dlclose(handle);
        return 0;
    }
    struct Library *l = calloc(1, sizeof *l);
    if (!l) abort();
    l->handle = handle;
    l->entry = entry;
    l->users = 1;
    lock_registry();
    l->next = libraries;
    libraries = l;
    unlock_registry();
    about[0] = (Word)entry->major;
    about[1] = (Word)entry->minor;
    about[2] = (Word)(entry->num_of_funcs < 0 ? 0 : entry->num_of_funcs);
    about[3] = (entry->load ? 1 : 0) | (entry->upgrade ? 2 : 0) | (entry->unload ? 4 : 0) | (entry->reload ? 8 : 0);
    return (Word)l;
}

/* What the library calls itself, or the variant of the runtime system it was made for. */
Word vm_nif_name(Word library, uint32_t which, unsigned char *to, size_t room)
{
    ErlNifEntry *e = ((struct Library *)library)->entry;
    const char *text = which == 0 ? e->name : which == 1 ? (e->major > 2 || e->minor >= 1 ? e->vm_variant : "beam.vanilla") : e->major > 2 || e->minor >= 14 ? e->min_erts : "";
    return say(to, room, text ? text : "");
}
/* Function `i`: its name, and in `about` the arity, the flags and the address. */
Word vm_nif_function(Word library, Word i, unsigned char *to, size_t room, Word *about, size_t about_size)
{
    (void)about_size;
    ErlNifFunc *f = &((struct Library *)library)->entry->funcs[i];
    about[0] = f->arity, about[1] = f->flags, about[2] = (Word)f->fptr;
    return say(to, room, f->name);
}
/* Whose module it is now. */
void vm_nif_adopt(Word library, Word module) { ((struct Library *)library)->module = module; }

/* Nobody needs the library any more, except perhaps its own resources and threads. */
void library_done(struct Library *l)
{
    lock_registry();
    if (__atomic_sub_fetch(&l->users, 1, __ATOMIC_ACQ_REL) > 0) {
        unlock_registry();
        return;
    }
    for (struct Library **at = &libraries; *at; at = &(*at)->next)
        if (*at == l) {
            *at = l->next;
            break;
        }
    unlock_registry();
    if (l->begun) {
        if (l->on_unload_thread) l->on_unload_thread(l->data);
        struct enif_environment_t *env = callback_environment(l);
        if (l->entry->unload) l->entry->unload(env, l->data);
        enif_free_env(env);
    }
    if (l->handle) dlclose(l->handle);
    free(l);
}
void vm_nif_pin(Word library) { library_keep((struct Library *)library); }
void vm_nif_close(Word library) { library_done((struct Library *)library); }

/* The next library after `library`, from 0 on, that wants to be told when everything ends. */
Word vm_nif_last_words(Word library)
{
    lock_registry();
    struct Library *l = library ? ((struct Library *)library)->next : libraries;
    while (l && (!l->begun || !l->on_halt)) l = l->next;
    if (l) library_keep(l); /* The entire batch owns this pin until DO_UNPIN. */
    unlock_registry();
    return (Word)l;
}
