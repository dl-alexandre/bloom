/* Environments, and terms in them: what reads and makes terms without knowing more than how they are laid out. */
#include "library.h"
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* ---- environments, by their numbers */

#define PAGE 4096
static struct enif_environment_t **_Atomic pages[PAGE];
static pthread_mutex_t environments_lock = PTHREAD_MUTEX_INITIALIZER;
/* Those that nobody uses. `next` leads on. */
static struct enif_environment_t **unused;
static size_t unused_count, unused_room;
static uint32_t environments;
/* And a few that this thread was the last to use, for the next time. */
enum { SPARE = 16 };
static _Thread_local struct enif_environment_t *spare[SPARE];
static _Thread_local int spare_count;

struct enif_environment_t *environment_at(Word number) { return pages[number / PAGE][number % PAGE]; }
struct enif_environment_t *home(ERL_NIF_TERM t) { return environment_at(shown(t) >> (OFFSET_BITS + 4)); }

struct enif_environment_t *new_environment(void)
{
    if (spare_count) return spare[--spare_count];
    struct enif_environment_t *env = NULL;
    pthread_mutex_lock(&environments_lock);
    if (unused_count) env = unused[--unused_count];
    else {
        env = calloc(1, sizeof *env);
        if (!env || environments / PAGE >= PAGE) abort();
        env->number = environments++;
        if (!pages[env->number / PAGE]) {
            struct enif_environment_t **page = calloc(PAGE, sizeof *page);
            if (!page) abort();
            pages[env->number / PAGE] = page;
        }
        pages[env->number / PAGE][env->number % PAGE] = env;
    }
    pthread_mutex_unlock(&environments_lock);
    return env;
}

/* Frees what goes with the environment, and forgets its terms. One block is kept for the next time. */
void drop_memory(struct enif_environment_t *env)
{
    while (env->later) {
        struct Later *l = env->later;
        env->later = l->next;
        free(l->at);
        /* The entry itself is in a block. */
    }
    while (env->pieces && (env->pieces->next || env->pieces->size > PAGE)) {
        struct Piece *p = env->pieces;
        env->pieces = p->next;
        free(p);
    }
    if (env->pieces) env->pieces->used = 0;
    env->fresh_used = env->lent_used = 0;
    env->used = env->bytes_used = 0;
}

static void forget(struct enif_environment_t *env)
{
    drop_memory(env);
    if (env->known) ask4(env, ASK_CLEAR, 0, 0, 0, 0);
    env->words = NULL, env->bytes = NULL, env->base = env->byte_base = 0;
    env->known = env->raised = false;
}

static void *grown(void *old, size_t size)
{
    void *new = realloc(old, size);
    if (!new) abort();
    return new;
}

void *piece(struct enif_environment_t *env, size_t size)
{
    size = (size + 15) & ~(size_t)15;
    struct Piece *p = env->pieces;
    if (!p || p->size - p->used < size) {
        size_t room = size > PAGE ? size : PAGE;
        struct Piece *new = malloc(sizeof *new + room);
        if (!new) abort();
        new->size = room, new->used = 0;
        /* A block of its own does not end the use of the one before. */
        if (p && size > PAGE) new->next = p->next, p->next = new; else new->next = p, env->pieces = new;
        p = new;
    }
    void *at = p->bytes + p->used;
    p->used += size;
    return at;
}

Word *add_words(struct enif_environment_t *env, Word n, Word *offset)
{
    if (env->used + n > env->room) {
        env->room = (env->used + n) * 2 + 64;
        env->more = grown(env->more, env->room * sizeof(Word));
    }
    *offset = env->base + env->used;
    Word *at = env->more + env->used;
    env->used += n;
    return at;
}
static unsigned char *add_bytes(struct enif_environment_t *env, Word n, Word *offset)
{
    if (env->bytes_used + n > env->bytes_room) {
        env->bytes_room = (env->bytes_used + n) * 2 + 256;
        env->more_bytes = grown(env->more_bytes, env->bytes_room);
    }
    *offset = env->byte_base + env->bytes_used;
    unsigned char *at = env->more_bytes + env->bytes_used;
    env->bytes_used += n;
    return at;
}
/* Has the engine take over what was added. */
static void settle(struct enif_environment_t *env)
{
    if (env->used || env->bytes_used || !env->known) ask4(env, ASK_SIZE, NIL, 0, 0, 0);
}

EXPORT ErlNifEnv *enif_alloc_env(void) { return new_environment(); }
EXPORT void enif_clear_env(ErlNifEnv *env) { forget(env); }
EXPORT void enif_free_env(ErlNifEnv *env)
{
    forget(env);
    put_away(env);
}
void put_away(struct enif_environment_t *env)
{
    drop_memory(env);
    env->words = NULL, env->bytes = NULL, env->base = env->byte_base = 0;
    env->known = env->raised = false;
    env->library = NULL;
    if (spare_count < SPARE) {
        spare[spare_count++] = env;
        return;
    }
    pthread_mutex_lock(&environments_lock);
    if (unused_count == unused_room) {
        unused_room = unused_room * 2 + 64;
        unused = grown(unused, unused_room * sizeof *unused);
    }
    unused[unused_count++] = env;
    pthread_mutex_unlock(&environments_lock);
}
EXPORT void *enif_priv_data(ErlNifEnv *env) { return env->in_call ? env->call_data : env->library ? library_data(env->library) : NULL; }

/* ---- words */

const Word *object(ERL_NIF_TERM t)
{
    Word w = shown(t), offset = (w & ~ENVIRONMENT_MASK) >> 4;
    if (w & LITERAL) return literal_words + offset;
    struct enif_environment_t *env = home(t);
    return offset < env->base ? env->words + offset : env->more + (offset - env->base);
}
ERL_NIF_TERM beside(ERL_NIF_TERM t, Word w) { return (is_own(w) ? w | (shown(t) & ENVIRONMENT_MASK) : w) ^ FACE; }

Word address_in(ERL_NIF_TERM t)
{
    Word w = shown(t), n = w >> 4;
    return (n >> 28) << 32 | (n & 0xfffffff) | ((w & 15) == PORT_ADDRESS ? PORT_BIT : 0);
}
ERL_NIF_TERM addressed(Word address)
{
    return (((address >> 32) << 28 | (address & 0xfffffff)) << 4 | (address & PORT_BIT ? PORT_ADDRESS : PID_ADDRESS)) ^ FACE;
}
bool is_address(ERL_NIF_TERM t) { return (shown(t) & 15) == PID_ADDRESS || (shown(t) & 15) == PORT_ADDRESS; }

Word inner_object(struct enif_environment_t *env, Word w)
{
    ERL_NIF_TERM t = w ^ FACE;
    if (is_own(w)) {
        /* Not allowed, but the BEAM often lets it pass. */
        if (home(t) != env) w = shown(enif_make_copy(env, t));
        return w & ~ENVIRONMENT_MASK;
    }
    if (is_address(t)) {
        Word offset, *at = add_words(env, 2, &offset);
        at[0] = header((w & 15) == PORT_ADDRESS ? PORT : PID, 1);
        at[1] = address_in(t);
        return offset << 4 | BOXED;
    }
    return w;
}

bool address_of(ERL_NIF_TERM t, int kind, Word *to)
{
    if ((shown(t) & 15) == (kind == PORT ? PORT_ADDRESS : PID_ADDRESS)) {
        *to = address_in(t);
        return true;
    }
    if (!is_kind(t, kind) || object(t)[0] != header(kind, 1)) return false;
    *to = object(t)[1];
    return true;
}

EXPORT ERL_NIF_TERM enif_make_copy(ErlNifEnv *env, ERL_NIF_TERM t)
{
    Word w = shown(t);
    if (!is_pointer(w)) return t;
    if (w & LITERAL) {
        if (env->of_call) return t;
        Word out = ask4(env, ASK_COPY, 0, w, 1, 0);
        return outer(env, out);
    }
    struct enif_environment_t *from = home(t);
    if (from == env) return t;
    settle(from);
    return outer(env, ask4(env, ASK_COPY, from->number, w & ~ENVIRONMENT_MASK, 0, from->of_call));
}

/* ---- exceptions */

static Word badarg_atom;
ERL_NIF_TERM badarg(struct enif_environment_t *env)
{
    if (!badarg_atom) badarg_atom = ask4(NULL, ASK_ATOM, (Word) "badarg", 6, 1, 0) - 1;
    return enif_raise_exception(env, atom(badarg_atom));
}
EXPORT ERL_NIF_TERM enif_make_badarg(ErlNifEnv *env) { return badarg(env); }
EXPORT ERL_NIF_TERM enif_raise_exception(ErlNifEnv *env, ERL_NIF_TERM reason)
{
    env->raised = true;
    env->reason = reason;
    return NOTHING;
}
EXPORT int enif_is_exception(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, t == NOTHING; }
EXPORT int enif_has_pending_exception(ErlNifEnv *env, ERL_NIF_TERM *reason)
{
    if (env->raised && reason) *reason = env->reason;
    return env->raised;
}

/* ---- which type it is */

EXPORT int enif_is_atom(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, (shown(t) & 15) == ATOM; }
EXPORT int enif_is_binary(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, is_kind(t, BITS) && (object(t)[3] >> 4) % 8 == 0; }
EXPORT int enif_is_ref(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, is_kind(t, REFERENCE); }
EXPORT int enif_is_fun(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, is_kind(t, FUN) || is_kind(t, EXPORT_FUN); }
EXPORT int enif_is_pid(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, (shown(t) & 15) == PID_ADDRESS || is_kind(t, PID); }
EXPORT int enif_is_port(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, (shown(t) & 15) == PORT_ADDRESS || is_kind(t, PORT); }
EXPORT int enif_is_empty_list(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, shown(t) == NIL; }
EXPORT int enif_is_list(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, shown(t) == NIL || (shown(t) & 7) == CONS; }
EXPORT int enif_is_tuple(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, is_kind(t, TUPLE); }
EXPORT int enif_is_map(ErlNifEnv *env, ERL_NIF_TERM t) { return (void)env, is_kind(t, MAP); }
EXPORT int enif_is_number(ErlNifEnv *env, ERL_NIF_TERM t)
{
    return (void)env, (shown(t) & 15) == SMALL || is_kind(t, POSITIVE) || is_kind(t, NEGATIVE) || is_kind(t, FLOAT);
}
EXPORT ErlNifTermType enif_term_type(ErlNifEnv *env, ERL_NIF_TERM t)
{
    (void)env;
    switch (shown(t) & 7) {
    case SMALL: return ERL_NIF_TERM_TYPE_INTEGER;
    case ATOM: return ERL_NIF_TERM_TYPE_ATOM;
    case NIL: case CONS: return ERL_NIF_TERM_TYPE_LIST;
    case PID_ADDRESS: return ERL_NIF_TERM_TYPE_PID;
    case PORT_ADDRESS: return ERL_NIF_TERM_TYPE_PORT;
    }
    switch (object(t)[0] >> 4 & 15) {
    case TUPLE: return ERL_NIF_TERM_TYPE_TUPLE;
    case MAP: return ERL_NIF_TERM_TYPE_MAP;
    case FUN: case EXPORT_FUN: return ERL_NIF_TERM_TYPE_FUN;
    case PID: return ERL_NIF_TERM_TYPE_PID;
    case PORT: return ERL_NIF_TERM_TYPE_PORT;
    case REFERENCE: return ERL_NIF_TERM_TYPE_REFERENCE;
    case FLOAT: return ERL_NIF_TERM_TYPE_FLOAT;
    case POSITIVE: case NEGATIVE: return ERL_NIF_TERM_TYPE_INTEGER;
    }
    return ERL_NIF_TERM_TYPE_BITSTRING;
}

/* ---- numbers */

EXPORT int enif_get_int64(ErlNifEnv *env, ERL_NIF_TERM t, int64_t *to)
{
    (void)env;
    Word w = shown(t);
    if ((w & 15) == SMALL) return *to = (int64_t)w >> 4, 1;
    if ((w & 7) != BOXED) return 0;
    const Word *o = object(t);
    if (o[0] == header(POSITIVE, 1) && o[1] <= INT64_MAX) return *to = (int64_t)o[1], 1;
    if (o[0] == header(NEGATIVE, 1) && o[1] <= (Word)INT64_MAX + 1) return *to = (int64_t)(0 - o[1]), 1;
    return 0;
}
EXPORT int enif_get_uint64(ErlNifEnv *env, ERL_NIF_TERM t, uint64_t *to)
{
    (void)env;
    Word w = shown(t);
    if ((w & 15) == SMALL) return (int64_t)w >= 0 ? (*to = w >> 4, 1) : 0;
    if ((w & 7) != BOXED || object(t)[0] != header(POSITIVE, 1)) return 0;
    *to = object(t)[1];
    return 1;
}
EXPORT int enif_get_long(ErlNifEnv *env, ERL_NIF_TERM t, long *to)
{
    int64_t n;
    return enif_get_int64(env, t, &n) && n >= LONG_MIN && n <= LONG_MAX ? (*to = (long)n, 1) : 0;
}
EXPORT int enif_get_ulong(ErlNifEnv *env, ERL_NIF_TERM t, unsigned long *to)
{
    uint64_t n;
    return enif_get_uint64(env, t, &n) && n <= ULONG_MAX ? (*to = (unsigned long)n, 1) : 0;
}
EXPORT int enif_get_int(ErlNifEnv *env, ERL_NIF_TERM t, int *to)
{
    int64_t n;
    return enif_get_int64(env, t, &n) && n >= INT_MIN && n <= INT_MAX ? (*to = (int)n, 1) : 0;
}
EXPORT int enif_get_uint(ErlNifEnv *env, ERL_NIF_TERM t, unsigned *to)
{
    uint64_t n;
    return enif_get_uint64(env, t, &n) && n <= UINT_MAX ? (*to = (unsigned)n, 1) : 0;
}
EXPORT int enif_get_double(ErlNifEnv *env, ERL_NIF_TERM t, double *to)
{
    (void)env;
    if (!is_kind(t, FLOAT)) return 0;
    memcpy(to, object(t) + 1, sizeof *to);
    return 1;
}

static ERL_NIF_TERM boxed(struct enif_environment_t *env, int kind, Word word)
{
    Word offset, *at = add_words(env, 2, &offset);
    at[0] = header(kind, 1), at[1] = word;
    return outer(env, offset << 4 | BOXED);
}
EXPORT ERL_NIF_TERM enif_make_int64(ErlNifEnv *env, int64_t n)
{
    if (n >= -SMALL_MAX - 1 && n <= SMALL_MAX) return small(n) ^ FACE;
    return n < 0 ? boxed(env, NEGATIVE, 0 - (Word)n) : boxed(env, POSITIVE, (Word)n);
}
EXPORT ERL_NIF_TERM enif_make_uint64(ErlNifEnv *env, uint64_t n) { return n <= SMALL_MAX ? small(n) ^ FACE : boxed(env, POSITIVE, n); }
EXPORT ERL_NIF_TERM enif_make_int(ErlNifEnv *env, int n) { return (void)env, small((int64_t)n) ^ FACE; }
EXPORT ERL_NIF_TERM enif_make_uint(ErlNifEnv *env, unsigned n) { return (void)env, small(n) ^ FACE; }
EXPORT ERL_NIF_TERM enif_make_long(ErlNifEnv *env, long n) { return enif_make_int64(env, n); }
EXPORT ERL_NIF_TERM enif_make_ulong(ErlNifEnv *env, unsigned long n) { return enif_make_uint64(env, n); }
EXPORT ERL_NIF_TERM enif_make_double(ErlNifEnv *env, double d)
{
    if (!isfinite(d)) return badarg(env);
    Word w;
    memcpy(&w, &d, sizeof w);
    return boxed(env, FLOAT, w);
}

/* ---- atoms. Their names never change, so each is fetched once. */

struct Name { uint32_t size; char text[]; };
static struct Name *_Atomic *_Atomic names[PAGE];
static pthread_mutex_t names_lock = PTHREAD_MUTEX_INITIALIZER;

/* The name in UTF-8. */
static const struct Name *name_of(Word index)
{
    struct Name *_Atomic *page = names[index / PAGE];
    if (page && page[index % PAGE]) return page[index % PAGE];
    struct Question q = {.what = ASK_NAME, .a = {index}};
    ask(&q);
    struct Name *n = malloc(sizeof *n + q.a[1] + 1);
    if (!n) abort();
    n->size = (uint32_t)q.a[1];
    memcpy(n->text, (char *)q.a[0], q.a[1] + 1);
    free((void *)q.a[0]);
    pthread_mutex_lock(&names_lock);
    page = names[index / PAGE];
    if (!page) {
        page = calloc(PAGE, sizeof *page);
        if (!page) abort();
        names[index / PAGE] = page;
    }
    if (page[index % PAGE]) {
        free(n);
        n = page[index % PAGE];
    } else page[index % PAGE] = n;
    pthread_mutex_unlock(&names_lock);
    return n;
}

/* The next character of valid UTF-8. */
static uint32_t character(const char **at)
{
    const unsigned char *s = (const unsigned char *)*at;
    if (s[0] < 0x80) return *at += 1, s[0];
    if (s[0] < 0xe0) return *at += 2, (s[0] & 31u) << 6 | (s[1] & 63u);
    if (s[0] < 0xf0) return *at += 3, (s[0] & 15u) << 12 | (s[1] & 63u) << 6 | (s[2] & 63u);
    return *at += 4, (s[0] & 7u) << 18 | (s[1] & 63u) << 12 | (s[2] & 63u) << 6 | (s[3] & 63u);
}
static int encoded(uint32_t c, char *to)
{
    if (c < 0x80) return to[0] = (char)c, 1;
    if (c < 0x800) return to[0] = (char)(0xc0 | c >> 6), to[1] = (char)(0x80 | (c & 63)), 2;
    if (c < 0x10000) return to[0] = (char)(0xe0 | c >> 12), to[1] = (char)(0x80 | (c >> 6 & 63)), to[2] = (char)(0x80 | (c & 63)), 3;
    return to[0] = (char)(0xf0 | c >> 18), to[1] = (char)(0x80 | (c >> 12 & 63)), to[2] = (char)(0x80 | (c >> 6 & 63)), to[3] = (char)(0x80 | (c & 63)), 4;
}
/* How many bytes the name takes in Latin-1, or -1. */
static int latin_size(const struct Name *n)
{
    int size = 0;
    for (const char *at = n->text; at < n->text + n->size; size++) if (character(&at) > 255) return -1;
    return size;
}

EXPORT int enif_get_atom_length(ErlNifEnv *env, ERL_NIF_TERM t, unsigned *size, int encoding)
{
    if (!enif_is_atom(env, t)) return 0;
    const struct Name *n = name_of(shown(t) >> 4);
    if (encoding == ERL_NIF_UTF8) return *size = n->size, 1;
    int latin = encoding == ERL_NIF_LATIN1 ? latin_size(n) : -1;
    return latin < 0 ? 0 : (*size = (unsigned)latin, 1);
}
EXPORT int enif_get_atom(ErlNifEnv *env, ERL_NIF_TERM t, char *to, unsigned room, int encoding)
{
    unsigned size;
    if (!enif_get_atom_length(env, t, &size, encoding) || size >= room) return 0;
    const struct Name *n = name_of(shown(t) >> 4);
    if (encoding == ERL_NIF_UTF8) memcpy(to, n->text, size);
    else for (const char *at = n->text; at < n->text + n->size;) *to++ = (char)character(&at);
    if (encoding != ERL_NIF_UTF8) to -= size;
    to[size] = 0;
    return (int)size + 1;
}
static int find_atom(const char *name, size_t size, ERL_NIF_TERM *to, int encoding, bool make)
{
    if (encoding != ERL_NIF_LATIN1 && encoding != ERL_NIF_UTF8) return 0;
    Word found = ask4(NULL, ASK_ATOM, (Word)name, size, make, encoding == ERL_NIF_UTF8);
    if (!found) return 0;
    *to = atom(found - 1);
    return 1;
}
EXPORT int enif_make_new_atom_len(ErlNifEnv *env, const char *name, size_t size, ERL_NIF_TERM *to, int encoding) { return (void)env, find_atom(name, size, to, encoding, true); }
EXPORT int enif_make_new_atom(ErlNifEnv *env, const char *name, ERL_NIF_TERM *to, int encoding) { return (void)env, find_atom(name, strlen(name), to, encoding, true); }
EXPORT int enif_make_existing_atom_len(ErlNifEnv *env, const char *name, size_t size, ERL_NIF_TERM *to, int encoding) { return (void)env, find_atom(name, size, to, encoding, false); }
EXPORT int enif_make_existing_atom(ErlNifEnv *env, const char *name, ERL_NIF_TERM *to, int encoding) { return (void)env, find_atom(name, strlen(name), to, encoding, false); }
EXPORT ERL_NIF_TERM enif_make_atom_len(ErlNifEnv *env, const char *name, size_t size)
{
    ERL_NIF_TERM t;
    return find_atom(name, size, &t, ERL_NIF_LATIN1, true) ? t : badarg(env);
}
EXPORT ERL_NIF_TERM enif_make_atom(ErlNifEnv *env, const char *name) { return enif_make_atom_len(env, name, strlen(name)); }

/* ---- tuples and lists */

EXPORT int enif_get_tuple(ErlNifEnv *env, ERL_NIF_TERM t, int *arity, const ERL_NIF_TERM **elements)
{
    if (!is_kind(t, TUPLE)) return 0;
    const Word *o = object(t);
    Word n = o[0] >> 8;
    ERL_NIF_TERM *all = piece(env, (n ? n : 1) * sizeof *all);
    for (Word i = 0; i < n; i++) all[i] = beside(t, o[1 + i]);
    *arity = (int)n;
    *elements = all;
    return 1;
}
/* `terms` as words of `env`. They are all there before the next object begins. */
static Word *inner_all(struct enif_environment_t *env, const ERL_NIF_TERM terms[], unsigned n, Word *few)
{
    Word *all = n <= 16 ? few : piece(env, n * sizeof *all);
    for (unsigned i = 0; i < n; i++) all[i] = inner(env, terms[i]);
    return all;
}
EXPORT ERL_NIF_TERM enif_make_tuple_from_array(ErlNifEnv *env, const ERL_NIF_TERM terms[], unsigned n)
{
    Word few[16], *all = inner_all(env, terms, n, few), offset;
    Word *at = add_words(env, 1 + (Word)n, &offset);
    at[0] = header(TUPLE, n);
    memcpy(at + 1, all, n * sizeof(Word));
    return outer(env, offset << 4 | BOXED);
}
EXPORT ERL_NIF_TERM enif_make_list_from_array(ErlNifEnv *env, const ERL_NIF_TERM terms[], unsigned n)
{
    if (!n) return NIL ^ FACE;
    Word few[16], *all = inner_all(env, terms, n, few), offset;
    Word *at = add_words(env, 2 * (Word)n, &offset);
    for (Word i = 0; i < n; i++) at[2 * i] = all[i], at[2 * i + 1] = i + 1 < n ? (offset + 2 * i + 2) << 4 | CONS : NIL;
    return outer(env, offset << 4 | CONS);
}
#define GATHER(n)                                                                    \
    ERL_NIF_TERM few[16], *all = n <= 16 ? few : piece(env, n * sizeof *all);        \
    va_list args;                                                                    \
    va_start(args, n);                                                               \
    for (unsigned i = 0; i < n; i++) all[i] = va_arg(args, ERL_NIF_TERM);            \
    va_end(args);
EXPORT ERL_NIF_TERM enif_make_tuple(ErlNifEnv *env, unsigned n, ...)
{
    GATHER(n)
    return enif_make_tuple_from_array(env, all, n);
}
EXPORT ERL_NIF_TERM enif_make_list(ErlNifEnv *env, unsigned n, ...)
{
    GATHER(n)
    return enif_make_list_from_array(env, all, n);
}
EXPORT ERL_NIF_TERM enif_make_list_cell(ErlNifEnv *env, ERL_NIF_TERM first, ERL_NIF_TERM rest)
{
    Word a = inner(env, first), b = inner(env, rest), offset, *at = add_words(env, 2, &offset);
    at[0] = a, at[1] = b;
    return outer(env, offset << 4 | CONS);
}
EXPORT int enif_get_list_cell(ErlNifEnv *env, ERL_NIF_TERM t, ERL_NIF_TERM *first, ERL_NIF_TERM *rest)
{
    (void)env;
    if ((shown(t) & 7) != CONS) return 0;
    const Word *o = object(t);
    *first = beside(t, o[0]);
    *rest = beside(t, o[1]);
    return 1;
}
EXPORT int enif_get_list_length(ErlNifEnv *env, ERL_NIF_TERM t, unsigned *length)
{
    (void)env;
    unsigned n = 0;
    for (; (shown(t) & 7) == CONS; n++) t = beside(t, object(t)[1]);
    if (shown(t) != NIL) return 0;
    *length = n;
    return 1;
}
EXPORT int enif_make_reverse_list(ErlNifEnv *env, ERL_NIF_TERM t, ERL_NIF_TERM *to)
{
    ERL_NIF_TERM all = NIL ^ FACE;
    for (; (shown(t) & 7) == CONS; t = beside(t, object(t)[1])) all = enif_make_list_cell(env, beside(t, object(t)[0]), all);
    if (shown(t) != NIL) return 0;
    *to = all;
    return 1;
}

/* ---- strings */

EXPORT ERL_NIF_TERM enif_make_string_len(ErlNifEnv *env, const char *text, size_t size, int encoding)
{
    if (encoding != ERL_NIF_LATIN1 && encoding != ERL_NIF_UTF8) return badarg(env);
    uint32_t *all = piece(env, (size + 1) * sizeof *all);
    size_t n = 0;
    for (size_t i = 0; i < size; n++) {
        unsigned char c = (unsigned char)text[i];
        if (encoding == ERL_NIF_LATIN1 || c < 0x80) {
            all[n] = c, i++;
            continue;
        }
        int more = c >= 0xc2 && c < 0xe0 ? 1 : c >= 0xe0 && c < 0xf0 ? 2 : c >= 0xf0 && c < 0xf5 ? 3 : 0;
        if (!more || i + (size_t)more >= size) return badarg(env);
        for (int k = 1; k <= more; k++) if (((unsigned char)text[i + (size_t)k] & 0xc0) != 0x80) return badarg(env);
        const char *at = text + i;
        all[n] = character(&at);
        if ((more == 2 && (all[n] < 0x800 || (all[n] >= 0xd800 && all[n] < 0xe000))) || (more == 3 && (all[n] < 0x10000 || all[n] > 0x10ffff))) return badarg(env);
        i += (size_t)more + 1;
    }
    if (!n) return NIL ^ FACE;
    Word offset, *at = add_words(env, 2 * n, &offset);
    for (Word i = 0; i < n; i++) at[2 * i] = small(all[i]), at[2 * i + 1] = i + 1 < n ? (offset + 2 * i + 2) << 4 | CONS : NIL;
    return outer(env, offset << 4 | CONS);
}
EXPORT ERL_NIF_TERM enif_make_string(ErlNifEnv *env, const char *text, int encoding) { return enif_make_string_len(env, text, strlen(text), encoding); }

/* The bytes of a list of characters. With `to` at most `room` of them. -1 if it is none in this encoding. */
static int64_t string_bytes(ERL_NIF_TERM t, int encoding, char *to, size_t room)
{
    int64_t size = 0;
    if (encoding != ERL_NIF_LATIN1 && encoding != ERL_NIF_UTF8) return -1;
    for (; (shown(t) & 7) == CONS; t = beside(t, object(t)[1])) {
        Word c = object(t)[0];
        if ((c & 15) != SMALL || c >> 4 > (encoding == ERL_NIF_LATIN1 ? 255 : 0x10ffff) || (c >> 4 >= 0xd800 && c >> 4 < 0xe000)) return -1;
        char bytes[4];
        int n = 1;
        if (encoding == ERL_NIF_LATIN1) bytes[0] = (char)(c >> 4); else n = encoded((uint32_t)(c >> 4), bytes);
        if (to && (size_t)(size + n) > room) return -2 - size;
        if (to) memcpy(to + size, bytes, (size_t)n);
        size += n;
    }
    return shown(t) == NIL ? size : -1;
}
EXPORT int enif_get_string_length(ErlNifEnv *env, ERL_NIF_TERM t, unsigned *size, int encoding)
{
    (void)env;
    int64_t n = string_bytes(t, encoding, NULL, 0);
    return n < 0 ? 0 : (*size = (unsigned)n, 1);
}
EXPORT int enif_get_string(ErlNifEnv *env, ERL_NIF_TERM t, char *to, unsigned room, int encoding)
{
    (void)env;
    if (room < 1) return 0;
    int64_t n = string_bytes(t, encoding, to, room - 1);
    if (n == -1) return to[0] = 0, 0;
    if (n < -1) return to[-2 - n] = 0, (int)(n + 1);
    to[n] = 0;
    return (int)n + 1;
}

/* ---- binaries. One of a library's own is preceded by nothing: `ref_bin` says that it has to be freed. */

static ERL_NIF_TERM view(struct enif_environment_t *env, Word chunk, Word first, Word bits)
{
    Word offset, *at = add_words(env, 4, &offset);
    at[0] = header(BITS, 3), at[1] = chunk, at[2] = small(first), at[3] = small(bits);
    return outer(env, offset << 4 | BOXED);
}
static ERL_NIF_TERM short_binary(struct enif_environment_t *env, const unsigned char *from, size_t size, unsigned char **writable)
{
    Word start, chunk;
    unsigned char *to = add_bytes(env, size, &start);
    if (from && size) memcpy(to, from, size);
    Word *at = add_words(env, 4, &chunk);
    at[0] = header(CHUNK, 3), at[1] = start, at[2] = at[3] = size;
    if (writable) {
        if (env->fresh_used == env->fresh_room) {
            env->fresh_room = env->fresh_room * 2 + 8;
            env->fresh = grown(env->fresh, env->fresh_room * sizeof *env->fresh);
        }
        *writable = piece(env, size ? size : 1);
        env->fresh[env->fresh_used++] = (struct Fresh){*writable, start, (uint32_t)size};
    }
    return view(env, chunk << 4 | BOXED, 0, 8 * size);
}
/* One that lives outside the heaps. Without `from` it holds nothing in particular. */
static ERL_NIF_TERM long_binary(struct enif_environment_t *env, const unsigned char *from, size_t size, unsigned char **writable)
{
    struct Question q = {.what = ASK_NEW_BLOB, .env = env, .a = {(Word)from, size}};
    ask(&q);
    if (writable) *writable = (unsigned char *)q.a[1];
    return outer(env, q.a[0]);
}

EXPORT unsigned char *enif_make_new_binary(ErlNifEnv *env, size_t size, ERL_NIF_TERM *to)
{
    unsigned char *at;
    *to = size < BLOB ? short_binary(env, NULL, size, &at) : long_binary(env, NULL, size, &at);
    return at;
}
EXPORT int enif_alloc_binary(size_t size, ErlNifBinary *b)
{
    b->data = malloc(size ? size : 1);
    b->size = b->data ? size : 0;
    b->ref_bin = b->data;
    b->spare[0] = b->spare[1] = NULL;
    return b->data != NULL;
}
EXPORT int enif_realloc_binary(ErlNifBinary *b, size_t size)
{
    if (!b->ref_bin) {
        /* It belongs to a term. From now on it is a copy. */
        unsigned char *old = b->data;
        size_t before = b->size;
        if (!enif_alloc_binary(size, b)) return 0;
        if (before && size) memcpy(b->data, old, before < size ? before : size);
        return 1;
    }
    unsigned char *new = realloc(b->ref_bin, size ? size : 1);
    if (!new) return 0;
    b->data = b->ref_bin = new;
    b->size = size;
    return 1;
}
EXPORT void enif_release_binary(ErlNifBinary *b)
{
    free(b->ref_bin);
    b->ref_bin = NULL, b->data = NULL, b->size = 0;
}
EXPORT ERL_NIF_TERM enif_make_binary(ErlNifEnv *env, ErlNifBinary *b)
{
    ERL_NIF_TERM t = b->size < BLOB ? short_binary(env, b->data, b->size, NULL) : long_binary(env, b->data, b->size, NULL);
    if (b->ref_bin) {
        /* The library may still read it until the call is over. */
        struct Later *l = piece(env, sizeof *l);
        l->at = b->ref_bin, l->next = env->later;
        env->later = l;
        b->ref_bin = NULL;
    }
    return t;
}
EXPORT ERL_NIF_TERM enif_make_sub_binary(ErlNifEnv *env, ERL_NIF_TERM t, size_t from, size_t size)
{
    const Word *o = object(t);
    Word chunk = o[1], first = (o[2] >> 4) + 8 * from;
    if (!(shown(t) & LITERAL) && home(t) != env) return enif_make_sub_binary(env, enif_make_copy(env, t), from, size);
    if (size <= 64 && object(beside(t, chunk))[1] & OUTSIDE) {
        /* As in OTP a short part is a copy, and does not lead to the resource whose memory it was in. */
        unsigned char *at;
        size_t all;
        ERL_NIF_TERM made;
        bytes_of(env, t, &at, &all, false);
        memcpy(enif_make_new_binary(env, size, &made), at + from, size);
        return made;
    }
    return view(env, chunk, first, 8 * size);
}

bool bytes_of(struct enif_environment_t *env, ERL_NIF_TERM t, unsigned char **at, size_t *size, bool whole)
{
    if (!is_kind(t, BITS)) return false;
    const Word *o = object(t);
    Word first = o[2] >> 4, bits = o[3] >> 4;
    if (whole && bits % 8) return false;
    /* A term of a heap can be a part of a literal. */
    ERL_NIF_TERM chunk = beside(t, o[1]);
    Word start = object(chunk)[1];
    size_t n = (bits + 7) / 8;
    unsigned char *from = NULL;
    struct enif_environment_t *of = shown(t) & LITERAL ? env : home(t);
    bool lasting = true;
    if (start & OUTSIDE) {
        for (uint32_t i = of->lent_used; i-- > 0 && !from;) if (of->lent[i].number == start) from = of->lent[i].at;
        if (!from) {
            from = (unsigned char *)ask4(of, ASK_BLOB, start & ~OUTSIDE, 0, 0, 0);
            if (of->lent_used == of->lent_room) {
                of->lent_room = of->lent_room * 2 + 8;
                of->lent = grown(of->lent, of->lent_room * sizeof *of->lent);
            }
            of->lent[of->lent_used++] = (struct Lent){start, from};
        }
    } else if (shown(chunk) & LITERAL) from = literal_bytes + start;
    else {
        for (uint32_t i = of->fresh_used; i-- > 0 && !from;) if (start == of->fresh[i].offset && of->fresh[i].size) from = of->fresh[i].at;
        if (!from) from = start < of->byte_base ? of->bytes + start : of->more_bytes + (start - of->byte_base), lasting = false;
    }
    from += first / 8;
    *size = n;
    if (first % 8 == 0) {
        *at = from;
        if (!lasting) {
            *at = piece(env, n ? n : 1);
            if (n) memcpy(*at, from, n);
        }
        return true;
    }
    unsigned char *to = piece(env, n ? n : 1);
    unsigned shift = first % 8;
    for (size_t i = 0; i < n; i++) {
        to[i] = (unsigned char)(from[i] << shift);
        /* The last byte may end before the next one begins. */
        if (8 * i + 8 - shift < bits) to[i] |= (unsigned char)(from[i + 1] >> (8 - shift));
    }
    *at = to;
    return true;
}
EXPORT int enif_inspect_binary(ErlNifEnv *env, ERL_NIF_TERM t, ErlNifBinary *b)
{
    unsigned char *at;
    size_t size;
    if (!bytes_of(env, t, &at, &size, true)) return 0;
    *b = (ErlNifBinary){size, at, NULL, {NULL, NULL}};
    return 1;
}

/* Goes through nested lists of bytes and binaries. Without `to` it only counts, and answers false if there is something else. */
static bool flatten(struct enif_environment_t *env, ERL_NIF_TERM t, unsigned char *to, size_t *total)
{
    size_t depth = 0, room = 0, size = 0;
    ERL_NIF_TERM *todo = NULL;
    bool well = true;
    for (;;) {
        Word w = shown(t);
        if ((w & 7) == CONS) {
            ERL_NIF_TERM first = beside(t, object(t)[0]), rest = beside(t, object(t)[1]);
            if ((shown(first) & 15) == SMALL && shown(first) >> 4 < 256) {
                if (to) to[size] = (unsigned char)(shown(first) >> 4);
                size++;
                t = rest;
                /* The end of a list may be a binary, but not a byte. */
                if ((shown(t) & 15) == SMALL) { well = false; break; }
                continue;
            }
            if ((shown(first) & 15) == SMALL || (shown(rest) & 15) == SMALL) { well = false; break; }
            if (depth == room) todo = grown(todo, (room = room * 2 + 32) * sizeof *todo);
            todo[depth++] = rest;
            t = first;
            continue;
        }
        if (w != NIL) {
            unsigned char *at;
            size_t n;
            if (!is_kind(t, BITS) || (object(t)[3] >> 4) % 8) { well = false; break; }
            n = object(t)[3] >> 7;
            if (to && bytes_of(env, t, &at, &n, true) && n) memcpy(to + size, at, n);
            size += n;
        }
        if (!depth) break;
        t = todo[--depth];
    }
    free(todo);
    *total = size;
    return well;
}
EXPORT int enif_inspect_iolist_as_binary(ErlNifEnv *env, ERL_NIF_TERM t, ErlNifBinary *b)
{
    if (is_kind(t, BITS)) return enif_inspect_binary(env, t, b);
    size_t size;
    if (!enif_is_list(env, t) || !flatten(env, t, NULL, &size)) return 0;
    unsigned char *to = piece(env, size ? size : 1);
    flatten(env, t, to, &size);
    *b = (ErlNifBinary){size, to, NULL, {NULL, NULL}};
    return 1;
}

/* ---- maps. Small ones are read here, everything else is the engine's. */

static bool is_flat(ERL_NIF_TERM map) { return (object(map)[1] & 15) != SMALL; }
EXPORT int enif_get_map_size(ErlNifEnv *env, ERL_NIF_TERM t, size_t *size)
{
    if (!enif_is_map(env, t)) return 0;
    *size = is_flat(t) ? (object(t)[0] >> 8) - 1 : object(t)[1] >> 4;
    return 1;
}
EXPORT ERL_NIF_TERM enif_make_new_map(ErlNifEnv *env)
{
    Word offset, *at = add_words(env, 3, &offset);
    at[0] = header(TUPLE, 0), at[1] = header(MAP, 1), at[2] = offset << 4 | BOXED;
    return outer(env, (offset + 1) << 4 | BOXED);
}
EXPORT int enif_get_map_value(ErlNifEnv *env, ERL_NIF_TERM map, ERL_NIF_TERM key, ERL_NIF_TERM *value)
{
    if (!enif_is_map(env, map)) return 0;
    Word k = shown(key);
    if (is_flat(map) && ((k & 15) == SMALL || (k & 15) == ATOM || k == NIL)) {
        const Word *o = object(map), *keys = object(beside(map, o[1]));
        for (Word i = 1; i <= keys[0] >> 8; i++) if (keys[i] == k) return *value = beside(map, o[1 + i]), 1;
        return 0;
    }
    struct Question q = {.what = ASK_GET, .env = env};
    q.a[0] = inner(env, map), q.a[1] = inner(env, key);
    ask(&q);
    if (q.a[0]) *value = outer(env, q.a[1]);
    return (int)q.a[0];
}
static int change_map(struct enif_environment_t *env, int what, ERL_NIF_TERM map, ERL_NIF_TERM key, ERL_NIF_TERM value, ERL_NIF_TERM *to)
{
    if (!enif_is_map(env, map)) return 0;
    struct Question q = {.what = what, .env = env};
    q.a[0] = inner(env, map), q.a[1] = inner(env, key), q.a[2] = inner(env, value);
    ask(&q);
    if (q.a[0]) *to = outer(env, q.a[1]);
    return (int)q.a[0];
}
EXPORT int enif_make_map_put(ErlNifEnv *env, ERL_NIF_TERM map, ERL_NIF_TERM key, ERL_NIF_TERM value, ERL_NIF_TERM *to) { return change_map(env, ASK_PUT, map, key, value, to); }
EXPORT int enif_make_map_update(ErlNifEnv *env, ERL_NIF_TERM map, ERL_NIF_TERM key, ERL_NIF_TERM value, ERL_NIF_TERM *to) { return change_map(env, ASK_UPDATE, map, key, value, to); }
EXPORT int enif_make_map_remove(ErlNifEnv *env, ERL_NIF_TERM map, ERL_NIF_TERM key, ERL_NIF_TERM *to) { return change_map(env, ASK_REMOVE, map, key, NIL ^ FACE, to); }
EXPORT int enif_make_map_from_arrays(ErlNifEnv *env, ERL_NIF_TERM keys[], ERL_NIF_TERM values[], size_t n, ERL_NIF_TERM *to)
{
    ERL_NIF_TERM a = enif_make_tuple_from_array(env, keys, (unsigned)n), b = enif_make_tuple_from_array(env, values, (unsigned)n);
    struct Question q = {.what = ASK_MAP, .env = env};
    q.a[0] = inner(env, a), q.a[1] = inner(env, b);
    ask(&q);
    if (q.a[0]) *to = outer(env, q.a[1]);
    return (int)q.a[0];
}

/* An iterator has all keys, and behind them all values. `idx` counts from 1; 0 is before the first one. */
EXPORT int enif_map_iterator_create(ErlNifEnv *env, ERL_NIF_TERM map, ErlNifMapIterator *i, int entry)
{
    size_t n;
    if (!enif_get_map_size(env, map, &n) || (entry != ERL_NIF_MAP_ITERATOR_FIRST && entry != ERL_NIF_MAP_ITERATOR_LAST)) return 0;
    ERL_NIF_TERM *all = malloc((2 * n + 1) * sizeof *all);
    if (!all) abort();
    if (is_flat(map)) {
        const Word *o = object(map), *keys = object(beside(map, o[1]));
        for (size_t k = 0; k < n; k++) all[k] = beside(map, keys[1 + k]), all[n + k] = beside(map, o[2 + k]);
    } else {
        ERL_NIF_TERM pairs = outer(env, ask4(env, ASK_PAIRS, inner(env, map), 0, 0, 0));
        const Word *o = object(pairs) + 1;
        for (size_t k = 0; k < n; k++) all[k] = beside(pairs, o[2 * k]), all[n + k] = beside(pairs, o[2 * k + 1]);
    }
    i->map = map;
    i->size = n;
    i->idx = entry == ERL_NIF_MAP_ITERATOR_FIRST ? 1 : n;
    i->u.flat.ks = all;
    i->u.flat.vs = all + n;
    return 1;
}
EXPORT void enif_map_iterator_destroy(ErlNifEnv *env, ErlNifMapIterator *i)
{
    (void)env;
    free(i->u.flat.ks);
    i->u.flat.ks = i->u.flat.vs = NULL;
}
EXPORT int enif_map_iterator_is_tail(ErlNifEnv *env, ErlNifMapIterator *i) { return (void)env, i->size == 0 || i->idx > i->size; }
EXPORT int enif_map_iterator_is_head(ErlNifEnv *env, ErlNifMapIterator *i) { return (void)env, i->size == 0 || i->idx == 0; }
EXPORT int enif_map_iterator_next(ErlNifEnv *env, ErlNifMapIterator *i)
{
    (void)env;
    if (i->idx <= i->size) i->idx++;
    return i->idx <= i->size;
}
EXPORT int enif_map_iterator_prev(ErlNifEnv *env, ErlNifMapIterator *i)
{
    (void)env;
    if (i->idx > 0) i->idx--;
    return i->idx > 0;
}
EXPORT int enif_map_iterator_get_pair(ErlNifEnv *env, ErlNifMapIterator *i, ERL_NIF_TERM *key, ERL_NIF_TERM *value)
{
    (void)env;
    if (i->idx == 0 || i->idx > i->size) return 0;
    *key = i->u.flat.ks[i->idx - 1];
    *value = i->u.flat.vs[i->idx - 1];
    return 1;
}

/* ---- comparing */

static int two(int what, ERL_NIF_TERM a, ERL_NIF_TERM b)
{
    struct enif_environment_t *env = is_own(shown(a)) ? home(a) : is_own(shown(b)) ? home(b) : new_environment();
    bool mine = !is_own(shown(a)) && !is_own(shown(b));
    struct Question q = {.what = what, .env = env};
    q.a[0] = inner(env, a), q.a[1] = inner(env, b);
    ask(&q);
    if (mine) enif_free_env(env);
    return (int)(int64_t)q.a[0];
}
EXPORT int enif_is_identical(ERL_NIF_TERM a, ERL_NIF_TERM b)
{
    if (a == b) return 1;
    if (!is_pointer(shown(a)) && !is_pointer(shown(b))) return 0;
    if (!is_pointer(shown(a)) && !is_address(a)) return 0;
    if (!is_pointer(shown(b)) && !is_address(b)) return 0;
    return two(ASK_EQUAL, a, b);
}
EXPORT int enif_compare(ERL_NIF_TERM a, ERL_NIF_TERM b)
{
    if (a == b) return 0;
    if ((shown(a) & 15) == SMALL && (shown(b) & 15) == SMALL) return (int64_t)shown(a) < (int64_t)shown(b) ? -1 : 1;
    return two(ASK_COMPARE, a, b);
}
EXPORT uint64_t enif_hash(int type, ERL_NIF_TERM t, uint64_t salt)
{
    struct enif_environment_t *env = is_own(shown(t)) ? home(t) : new_environment();
    struct Question q = {.what = ASK_HASH, .env = env};
    q.a[0] = (Word)type, q.a[1] = inner(env, t), q.a[2] = salt;
    ask(&q);
    if (!is_own(shown(t))) enif_free_env(env);
    return q.a[0];
}

/* ---- the external format */

EXPORT int enif_term_to_binary(ErlNifEnv *env, ERL_NIF_TERM t, ErlNifBinary *b)
{
    struct Question q = {.what = ASK_ENCODE, .env = env};
    q.a[0] = inner(env, t);
    ask(&q);
    *b = (ErlNifBinary){q.a[1], (unsigned char *)q.a[0], (void *)q.a[0], {NULL, NULL}};
    return 1;
}
/* Drivers may write compressed ones, libraries may not. */
size_t read_term(ErlNifEnv *env, const void *bytes, size_t size, ERL_NIF_TERM *to, bool safe, bool compressed)
{
    struct Question q = {.what = ASK_DECODE, .env = env, .a = {(Word)bytes, size, safe, compressed}};
    ask(&q);
    if (q.a[0]) *to = outer(env, q.a[1]);
    return q.a[0];
}
EXPORT size_t enif_binary_to_term(ErlNifEnv *env, const unsigned char *bytes, size_t size, ERL_NIF_TERM *to, unsigned options)
{
    return options & ~(unsigned)ERL_NIF_BIN2TERM_SAFE ? 0 : read_term(env, bytes, size, to, options, false);
}
EXPORT size_t enif_term_size(ERL_NIF_TERM t)
{
    if ((shown(t) & 7) != CONS && (shown(t) & 7) != BOXED) return 0;
    return sizeof(Word) * (shown(t) & LITERAL ? ask4(NULL, ASK_SIZE, shown(t), 0, 0, 0) : ask4(home(t), ASK_SIZE, shown(t) & ~ENVIRONMENT_MASK, 0, 0, 0));
}

/* ---- processes and ports */

EXPORT ErlNifPid *enif_self(ErlNifEnv *env, ErlNifPid *to)
{
    if (!env->self) return NULL;
    to->pid = addressed(env->self);
    return to;
}
EXPORT int enif_get_local_pid(ErlNifEnv *env, ERL_NIF_TERM t, ErlNifPid *to)
{
    (void)env;
    Word a;
    return address_of(t, PID, &a) ? (to->pid = addressed(a), 1) : 0;
}
EXPORT int enif_get_local_port(ErlNifEnv *env, ERL_NIF_TERM t, ErlNifPort *to)
{
    (void)env;
    Word a;
    return address_of(t, PORT, &a) ? (to->port_id = addressed(a), 1) : 0;
}
static ERL_NIF_TERM undefined(void)
{
    static _Atomic Word index;
    if (!index) index = ask4(NULL, ASK_ATOM, (Word) "undefined", 9, 1, 0) - 1;
    return atom(index);
}
EXPORT void enif_set_pid_undefined(ErlNifPid *pid) { pid->pid = undefined(); }
EXPORT int enif_is_pid_undefined(const ErlNifPid *pid) { return pid->pid == undefined(); }

static int find_name(ERL_NIF_TERM name, bool port, ERL_NIF_TERM *to)
{
    if (!enif_is_atom(NULL, name)) return 0;
    Word a = ask4(NULL, ASK_WHEREIS, shown(name) >> 4, port, 0, 0);
    return a ? (*to = addressed(a), 1) : 0;
}
EXPORT int enif_whereis_pid(ErlNifEnv *env, ERL_NIF_TERM name, ErlNifPid *to) { return (void)env, find_name(name, false, &to->pid); }
EXPORT int enif_whereis_port(ErlNifEnv *env, ERL_NIF_TERM name, ErlNifPort *to) { return (void)env, find_name(name, true, &to->port_id); }
static int is_alive(ERL_NIF_TERM t) { return is_address(t) && ask4(NULL, ASK_ALIVE, address_in(t), 0, 0, 0) != 0; }
EXPORT int enif_is_process_alive(ErlNifEnv *env, ErlNifPid *pid) { return (void)env, is_alive(pid->pid); }
EXPORT int enif_is_port_alive(ErlNifEnv *env, ErlNifPort *port) { return (void)env, is_alive(port->port_id); }
EXPORT int enif_is_current_process_alive(ErlNifEnv *env) { return env->self && is_alive(addressed(env->self)); }

/* The two change places, except for their names. */
static void trade(struct enif_environment_t *a, struct enif_environment_t *b)
{
    struct enif_environment_t c = *a;
    *a = *b, *b = c;
    b->number = a->number, a->number = c.number;
}
/* A message from a thread that is none of the engine's. It need not wait, if the engine has not seen its environment yet. */
static bool send_and_go(Word to, struct enif_environment_t *of, ERL_NIF_TERM message)
{
    if (of && of->known) return false;
    struct enif_environment_t *own = new_environment();
    struct Question q = {.what = ASK_SEND, .env = own, .to = to};
    q.a[0] = to, q.a[1] = of ? inner(of, message) : shown(message), q.a[2] = 2;
    if (of) trade(of, own);
    if (leave(&q)) return true;
    if (of) trade(of, own);
    put_away(own);
    return false;
}

static int deliver(int what, struct enif_environment_t *env, ERL_NIF_TERM to, struct enif_environment_t *of, ERL_NIF_TERM message)
{
    if (!is_address(to)) return 0;
    if (what == ASK_SEND && !env && !on_seat() && send_and_go(address_in(to), of, message)) return 1;
    struct enif_environment_t *from = of ? of : env ? env : new_environment();
    struct Question q = {.what = what, .env = from};
    q.a[0] = address_in(to), q.a[1] = inner(from, message), q.a[2] = of != NULL, q.a[3] = env ? env->self : 0;
    /* The next message of a thread to this process can do without an answer. */
    if (what == ASK_SEND && !on_seat()) q.to = q.a[0], q.a[4] = 1;
    ask(&q);
    if (of && q.a[0]) {
        /* The message was all there was in it. */
        drop_memory(of);
        of->words = NULL, of->bytes = NULL, of->base = of->byte_base = 0, of->known = false;
    }
    if (!of && !env) enif_free_env(from);
    return (int)q.a[0];
}
EXPORT int enif_send(ErlNifEnv *env, const ErlNifPid *to, ErlNifEnv *of, ERL_NIF_TERM message) { return deliver(ASK_SEND, env, to->pid, of, message); }
EXPORT int enif_port_command(ErlNifEnv *env, const ErlNifPort *to, ErlNifEnv *of, ERL_NIF_TERM message) { return deliver(ASK_COMMAND, env, to->port_id, of, message); }

/* ---- what else the engine makes */

EXPORT ERL_NIF_TERM enif_make_ref(ErlNifEnv *env) { return outer(env, ask4(env, ASK_REFERENCE, 0, 0, 0, 0)); }
EXPORT ERL_NIF_TERM enif_make_unique_integer(ErlNifEnv *env, int how) { return outer(env, ask4(env, ASK_UNIQUE, (Word)how, 0, 0, 0)); }
EXPORT ERL_NIF_TERM enif_now_time(ErlNifEnv *env) { return outer(env, ask4(env, ASK_NOW, 0, 0, 0, 0)); }
/* OTP cannot tell this on macOS. */
#ifdef __APPLE__
EXPORT ERL_NIF_TERM enif_cpu_time(ErlNifEnv *env) { return badarg(env); }
#else
EXPORT ERL_NIF_TERM enif_cpu_time(ErlNifEnv *env) { return outer(env, ask4(env, ASK_CPU_TIME, 0, 0, 0, 0)); }
#endif

EXPORT int enif_consume_timeslice(ErlNifEnv *env, int percent)
{
    env->spent += percent < 1 ? 1 : percent > 100 ? 100 : percent;
    return env->spent >= 100;
}
EXPORT ERL_NIF_TERM enif_schedule_nif(ErlNifEnv *env, const char *name, int flags, ERL_NIF_TERM (*run)(ErlNifEnv *, int, const ERL_NIF_TERM[]), int n, const ERL_NIF_TERM arguments[])
{
    ERL_NIF_TERM as;
    if (n > 255 || n < 0 || !find_atom(name, strlen(name), &as, ERL_NIF_LATIN1, true)) return badarg(env);
    env->next = run;
    env->next_flags = flags;
    env->next_count = (int)n;
    env->next_name = memcpy(piece(env, strlen(name) + 1), name, strlen(name) + 1);
    env->reason = enif_make_tuple_from_array(env, arguments, (unsigned)n);
    return atom(0);
}
