/* What the parts of this half share. gate.blood is the other side of it, and ADR 14 says why there is a half in C.
 *
 * A library sees a term as one word that is never 0. For an object in memory that word holds the number of the environment,
 * the offset in it and the tag, so a function that gets no environment still finds the object. */
#ifndef VM_NIF_LIBRARY_H
#define VM_NIF_LIBRARY_H

#include "interface.h"
#include <pthread.h>
#include <stdbool.h>

#define EXPORT __attribute__((visibility("default"), used))

/* ---- terms: the same words as in vm/term.blood. Seen from a library, the lowest four bits differ by FACE:
 * no term may be 0 there, and in an atom the lowest bit has to be 1, for OTP's own `crypto` counts on that. */

typedef uint64_t Word;
#define FACE 14
enum { SMALL = 0, ATOM = 1, NIL = 2, CONS = 3, BOXED = 4, HEADER = 15, LITERAL = 8 };
/* Only seen from a library: the address of a process or a port, as a library may keep it without an environment. */
enum { PID_ADDRESS = 5, PORT_ADDRESS = 6 };
enum { TUPLE = 0, MAP = 1, FUN = 2, BITS = 3, MATCH = 4, RAW = 8, PID = 8, POSITIVE = 9, NEGATIVE = 10, FLOAT = 11, EXPORT_FUN = 12, REFERENCE = 13, CHUNK = 14, PORT = 15 };
#define OUTSIDE 0x8000000000000000u
#define PORT_BIT 0x80000000u
#define SMALL_MAX 576460752303423487
/* Binaries from this size on live outside the heaps. */
#define BLOB 256
#define OFFSET_BITS 36

#define header(kind, size) ((Word)(size) << 8 | (Word)(kind) << 4 | HEADER)
#define is_pointer(w) (((w) & 7) == CONS || ((w) & 7) == BOXED)
#define is_own(w) (((w) & 15) == CONS || ((w) & 15) == BOXED)
#define small(n) ((Word)(n) << 4)

/* ---- environments */

/* Memory that a library was given and that goes with the environment: a block, of which `used` bytes are. */
struct Piece { struct Piece *next; size_t used, size; _Alignas(16) unsigned char bytes[]; };
/* Something of `malloc` that goes with it as well. */
struct Later { struct Later *next; void *at; };
/* A short binary that the library may still write to. */
struct Fresh { unsigned char *at; Word offset; uint32_t size; };
/* The address of a long binary, by its number. */
struct Lent { Word number; unsigned char *at; };

struct enif_environment_t {
    uint32_t number;
    /* Whether it belongs to a call, and not to the library. */
    bool of_call;
    /* The engine's part. It does not move or change while the library runs. */
    const Word *words;
    Word base;
    unsigned char *bytes;
    Word byte_base;
    /* What was added to it since the engine looked last. */
    Word *more;
    Word used, room;
    unsigned char *more_bytes;
    Word bytes_used, bytes_room;

    struct Piece *pieces;
    struct Later *later;
    struct Fresh *fresh;
    uint32_t fresh_used, fresh_room;
    struct Lent *lent;
    uint32_t lent_used, lent_room;
    /* Whether the engine keeps anything for it. */
    bool known;

    bool raised;
    ERL_NIF_TERM reason;
    struct Library *library;
    void *call_data;
    bool in_call;
    ERL_NIF_TERM self;
    int spent;
    /* What enif_schedule_nif wants to run next. */
    ERL_NIF_TERM (*next)(ErlNifEnv *, int, const ERL_NIF_TERM[]);
    int next_flags, next_count;
    char *next_name;
};

struct Library {
    void *handle;
    ErlNifEntry *entry;
    void *data;
    Word module;
    /* Modules, resource types and threads that still need the code. */
    int users;
    void (*on_halt)(void *);
    void (*on_unload_thread)(void *);
    bool delay_halt;
    /* While it is loaded, which is when it may set options. */
    bool begins;
    /* It has begun, so it has to be told when it ends. */
    bool begun;
    /* The types it opens meanwhile. They count once that has worked. */
    struct Opened *opened;
    struct Library *next;
};

struct enif_environment_t *new_environment(void);
void drop_memory(struct enif_environment_t *env);
/* The engine keeps nothing for it any more. Somebody else may get it now. */
void put_away(struct enif_environment_t *env);
struct enif_environment_t *environment_at(Word number);
void *piece(struct enif_environment_t *env, size_t size);

#define likely(c) __builtin_expect(!!(c), 1)
#define unlikely(c) __builtin_expect(!!(c), 0)
#define ENVIRONMENT_MASK (~(Word)0 << (OFFSET_BITS + 4))
/* The word as it is in memory. An address becomes an object of `env`. */
Word inner_object(struct enif_environment_t *env, Word w);
static inline Word inner(struct enif_environment_t *env, ERL_NIF_TERM t)
{
    Word w = t ^ FACE;
    return (w & 15) < CONS || (w & 15) > PORT_ADDRESS ? w : inner_object(env, w);
}
/* The word as the library sees it. */
static inline ERL_NIF_TERM outer(struct enif_environment_t *env, Word w) { return (is_own(w) ? w | (Word)env->number << (OFFSET_BITS + 4) : w) ^ FACE; }
const Word *object(ERL_NIF_TERM t);
/* A word in memory near `t`, as the library sees it. */
ERL_NIF_TERM beside(ERL_NIF_TERM t, Word w);
struct enif_environment_t *home(ERL_NIF_TERM t);
/* Room for `n` words, and the offset of the first one. */
Word *add_words(struct enif_environment_t *env, Word n, Word *offset);
static inline Word shown(ERL_NIF_TERM t) { return t ^ FACE; }
static inline bool is_kind(ERL_NIF_TERM t, int kind) { return (shown(t) & 7) == BOXED && (object(t)[0] & 0xff) == (header(kind, 0) & 0xff); }
static inline ERL_NIF_TERM atom(Word index) { return (index << 4 | ATOM) ^ FACE; }
#define NOTHING ((ERL_NIF_TERM)0)
ERL_NIF_TERM badarg(struct enif_environment_t *env);
bool bytes_of(struct enif_environment_t *env, ERL_NIF_TERM t, unsigned char **at, size_t *size, bool whole);
bool address_of(ERL_NIF_TERM t, int kind, Word *address);

extern const Word *_Atomic literal_words;
extern unsigned char *_Atomic literal_bytes;

/* ---- questions for the engine: vm/libraries.blood answers them */

enum {
    /* How a job ends. */
    DONE = 1, RAISED, LATER,
    /* Questions. */
    ASK_ATOM = 10, ASK_NAME, ASK_BLOB, ASK_NEW_BLOB, ASK_EQUAL, ASK_COMPARE, ASK_HASH, ASK_GET, ASK_PUT, ASK_UPDATE, ASK_REMOVE, ASK_MAP, ASK_PAIRS,
    ASK_ENCODE, ASK_DECODE, ASK_COPY, ASK_SEND, ASK_ALIVE, ASK_WHEREIS, ASK_REFERENCE, ASK_UNIQUE, ASK_NOW, ASK_CPU_TIME, ASK_RESOURCE, ASK_MONITOR,
    ASK_DEMONITOR, ASK_TEXT, ASK_CLEAR, ASK_STRANGERS, ASK_COMMAND, ASK_SIZE, ASK_VARIABLE,
    /* Of drivers. */
    ASK_NOW_NUMBER, ASK_WAKE, ASK_NEW_PORT, ASK_LOG, ASK_SET_VARIABLE, ASK_LOCK_DRIVER, ASK_ADD_DRIVER, ASK_REMOVE_DRIVER, ASK_PACKET,
    /* Of our own libraries. */
    ASK_FILE,
};
/* What the engine wants done. */
enum { DO_CALL = 1, DO_LOAD, DO_UPGRADE, DO_UNLOAD, DO_RELEASE, DO_DOWN, DO_HALT, DO_DRIVE, DO_PINNED };

#define QUESTION 8
struct Question {
    int what;
    struct enif_environment_t *env;
    Word a[QUESTION];
    /* Only of a thread that is none of the engine's. Each waits for itself, for the others have nothing to do with its answer. */
    bool answered;
    pthread_cond_t came;
    struct Question *next;
    /* Nobody waits for the answer. The environment goes with it. */
    bool left;
    /* A message to this process, or 0. */
    Word to;
};
void ask(struct Question *q);
/* Leaves a question that nobody waits for in the queue, and says whether that worked: there must not be too many, and `to` must be alive.
 * Only for threads that are none of the engine's. */
bool leave(const struct Question *q);
/* The same with up to four arguments. The answer is the first word of it. */
Word ask4(struct enif_environment_t *env, int what, Word a, Word b, Word c, Word d);
/* Whether this thread is one of the engine's and a library runs on it. */
bool on_seat(void);
void wake_from_outside(void);
bool signal_came(void);
bool program_child(int pid);
/* Lets the engine serve other threads while a library on this one waits for them. */
bool serve_strangers(void);
bool leave_woken(Word address);
bool wake_for_port(void);
int wait_read(uint32_t bed, uint64_t ns, int fd);
uint32_t vm_nif_sleep(uint32_t bed, uint64_t ns);
bool vm_nif_incoming(void);
uint32_t vm_nif_poll_sleep(uint32_t bed, uint64_t ns);
extern _Thread_local bool taking_read;

/* Those functions of the interface that other parts use. */
ERL_NIF_TERM enif_make_copy(ErlNifEnv *, ERL_NIF_TERM);
ERL_NIF_TERM enif_raise_exception(ErlNifEnv *, ERL_NIF_TERM);
ERL_NIF_TERM enif_make_tuple_from_array(ErlNifEnv *, const ERL_NIF_TERM[], unsigned);
ERL_NIF_TERM enif_make_atom(ErlNifEnv *, const char *);
ERL_NIF_TERM enif_make_resource(ErlNifEnv *, void *);
ERL_NIF_TERM enif_make_list_cell(ErlNifEnv *, ERL_NIF_TERM, ERL_NIF_TERM);
ErlNifEnv *enif_alloc_env(void);
void enif_clear_env(ErlNifEnv *);
void enif_free_env(ErlNifEnv *);
int enif_send(ErlNifEnv *, const ErlNifPid *, ErlNifEnv *, ERL_NIF_TERM);
int enif_is_ref(ErlNifEnv *, ERL_NIF_TERM);
int enif_is_atom(ErlNifEnv *, ERL_NIF_TERM);
int enif_is_pid_undefined(const ErlNifPid *);
ErlNifPid *enif_self(ErlNifEnv *, ErlNifPid *);
/* The number of a process or a port that a library sees as one word, and back. */
Word address_in(ERL_NIF_TERM t);
ERL_NIF_TERM addressed(Word address);
bool is_address(ERL_NIF_TERM t);
ERL_NIF_TERM enif_make_sub_binary(ErlNifEnv *, ERL_NIF_TERM, size_t, size_t);
ERL_NIF_TERM enif_make_binary(ErlNifEnv *, ErlNifBinary *);
unsigned char *enif_make_new_binary(ErlNifEnv *, size_t, ERL_NIF_TERM *);

/* ---- resources */

struct enif_resource_type_t {
    struct enif_resource_type_t *next;
    struct Library *library;
    Word module;
    char *name;
    ErlNifResourceTypeInit does;
    int users;
    /* Whether it has functions, which need the code of the library. */
    bool holds;
    bool retired;
};
struct Resource {
    struct enif_resource_type_t *type;
    _Atomic Word count;
    /* Read and written only by the engine under Common, even on the first request. */
    Word reference;
    size_t size;
    struct Watch *watches;
    _Atomic bool watched;
    pthread_mutex_t lock;
    bool ending;
    _Alignas(16) unsigned char bytes[];
};
static inline struct Resource *resource_of(void *at) { return (struct Resource *)((char *)at - offsetof(struct Resource, bytes)); }
void release(struct Resource *r);
void watch_ended(Word number, ERL_NIF_TERM pid);
bool can_stop(struct Resource *r);
bool stop_object(struct Resource *r, int fd, bool direct);
/* The file watcher can release the last resource even with one scheduler. */
void lock_registry(void);
void unlock_registry(void);
static inline void *library_data(struct Library *l) { return __atomic_load_n(&l->data, __ATOMIC_ACQUIRE); }
static inline void library_keep(struct Library *l) { __atomic_add_fetch(&l->users, 1, __ATOMIC_RELAXED); }
void library_done(struct Library *l);
/* The module of the library is gone. Its types end with their last resource. */
void end_types(struct Library *l);
void settle_types(struct Library *l, bool worked);
/* 17 for OTP 28, 18 for OTP 29. */
int interface_minor(void);
/* `dlopen` with the flags of this release: a failure tells them. */
void *open_file_of(const char *path);
/* The environment of a function that nobody has called from Erlang. */
struct enif_environment_t *callback_environment(struct Library *l);

#endif
