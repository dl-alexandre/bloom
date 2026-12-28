/* What drivers hold in their hands: binaries with a count, queues of bytes, the lock of a port, and terms that they describe word by
 * word. The answers for wrong use are OTP's. */
#include "driver.h"
#include <dlfcn.h>
#include <errno.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* ---- memory and binaries */

EXPORT void *driver_alloc(size_t size) { return malloc(size ? size : 1); }
EXPORT void *driver_realloc(void *at, size_t size) { return realloc(at, size ? size : 1); }
EXPORT void driver_free(void *at) { free(at); }

struct Counted { _Atomic long count; ErlDrvBinary binary; };
static struct Counted *counted(ErlDrvBinary *b) { return (struct Counted *)((char *)b - offsetof(struct Counted, binary)); }
#define COUNTED_SIZE(size) (offsetof(struct Counted, binary) + offsetof(ErlDrvBinary, orig_bytes) + (size) + 1)

EXPORT ErlDrvBinary *driver_alloc_binary(size_t size)
{
    struct Counted *c = size > SIZE_MAX / 2 ? NULL : malloc(COUNTED_SIZE(size));
    if (!c) return NULL;
    c->count = 1, c->binary.orig_size = (long)size;
    return &c->binary;
}
EXPORT ErlDrvBinary *driver_realloc_binary(ErlDrvBinary *b, size_t size)
{
    if (!b) return driver_alloc_binary(size);
    struct Counted *c = size > SIZE_MAX / 2 ? NULL : realloc(counted(b), COUNTED_SIZE(size));
    if (!c) return NULL;
    c->binary.orig_size = (long)size;
    return &c->binary;
}
EXPORT void driver_free_binary(ErlDrvBinary *b) { if (b && --counted(b)->count == 0) free(counted(b)); }
EXPORT long driver_binary_get_refc(ErlDrvBinary *b) { return counted(b)->count; }
EXPORT long driver_binary_inc_refc(ErlDrvBinary *b) { return ++counted(b)->count; }
EXPORT long driver_binary_dec_refc(ErlDrvBinary *b) { return --counted(b)->count; }

EXPORT size_t driver_vec_to_buf(ErlIOVec *v, char *to, size_t room)
{
    size_t done = 0;
    for (int i = 0; i < v->vsize && done < room; i++) {
        size_t n = v->iov[i].iov_len < room - done ? v->iov[i].iov_len : room - done;
        if (n) memcpy(to + done, v->iov[i].iov_base, n);
        done += n;
    }
    return done;
}

/* ---- the queue of a port */

void clear_queue(struct Door *d)
{
    for (size_t i = d->first; i < d->used; i++) driver_free_binary(d->of[i]);
    free(d->iov), free(d->of);
    d->iov = NULL, d->of = NULL;
    d->first = d->used = d->room = d->size = 0;
}

/* Makes room for `n` more pieces, at the end or in front. */
static void make_places(struct Door *d, size_t n, bool in_front)
{
    size_t there = d->used - d->first;
    if (in_front ? d->first >= n : d->room - d->used >= n) return;
    size_t room = d->room >= 2 * (there + n) ? d->room : 2 * (there + n) + 4;
    if (room != d->room) {
        d->iov = realloc(d->iov, room * sizeof *d->iov);
        d->of = realloc(d->of, room * sizeof *d->of);
        if (!d->iov || !d->of) abort();
        d->room = room;
    }
    size_t to = in_front ? room - there : 0;
    memmove(d->iov + to, d->iov + d->first, there * sizeof *d->iov);
    memmove(d->of + to, d->of + d->first, there * sizeof *d->of);
    d->first = to, d->used = to + there;
}

/* Leaves out the first `skip` bytes of a vector. As in OTP, that changes the piece in which they end. */
static int without(ErlIOVec *v, size_t skip, SysIOVec **iov, ErlDrvBinary ***of)
{
    SysIOVec *at = v->iov;
    int i = 0;
    while (i < v->vsize && at[i].iov_len <= skip) skip -= at[i++].iov_len;
    if (i < v->vsize && skip) at[i].iov_base = (char *)at[i].iov_base + skip, at[i].iov_len -= skip;
    *iov = at + i, *of = v->binv ? v->binv + i : NULL;
    return v->vsize - i;
}

static int add_to_queue(ErlDrvPort p, ErlIOVec *v, size_t skip, bool in_front)
{
    struct Door *d = door_of(p);
    if (!d) return -1;
    if (v->size <= skip) return 0;
    SysIOVec *iov;
    ErlDrvBinary **of;
    int n = without(v, skip, &iov, &of);
    if (n < 0) return -1;
    make_places(d, (size_t)n, in_front);
    for (int k = 0; k < n; k++) {
        int i = in_front ? n - 1 - k : k;
        SysIOVec piece = iov[i];
        if (!piece.iov_len) continue;
        ErlDrvBinary *b = of ? of[i] : NULL;
        if (b) driver_binary_inc_refc(b);
        else {
            b = driver_alloc_binary(piece.iov_len);
            if (!b) return -1;
            memcpy(b->orig_bytes, piece.iov_base, piece.iov_len);
            piece.iov_base = b->orig_bytes;
        }
        size_t at = in_front ? --d->first : d->used++;
        d->iov[at] = piece, d->of[at] = b;
    }
    d->size += v->size - skip;
    return 0;
}
EXPORT int driver_enqv(ErlDrvPort p, ErlIOVec *v, size_t skip) { return add_to_queue(p, v, skip, false); }
EXPORT int driver_pushqv(ErlDrvPort p, ErlIOVec *v, size_t skip) { return add_to_queue(p, v, skip, true); }

static int add_piece(ErlDrvPort p, ErlDrvBinary *b, size_t from, size_t size, bool in_front)
{
    if (!size) return 0;
    SysIOVec piece = {b->orig_bytes + from, size};
    ErlIOVec v = {1, size, &piece, &b};
    return add_to_queue(p, &v, 0, in_front);
}
EXPORT int driver_enq_bin(ErlDrvPort p, ErlDrvBinary *b, size_t from, size_t size) { return add_piece(p, b, from, size, false); }
EXPORT int driver_pushq_bin(ErlDrvPort p, ErlDrvBinary *b, size_t from, size_t size) { return add_piece(p, b, from, size, true); }
static int add_copy(ErlDrvPort p, const char *from, size_t size, bool in_front)
{
    if (!size) return 0;
    ErlDrvBinary *b = driver_alloc_binary(size);
    if (!b) return -1;
    memcpy(b->orig_bytes, from, size);
    int code = add_piece(p, b, 0, size, in_front);
    driver_free_binary(b);
    return code;
}
EXPORT int driver_enq(ErlDrvPort p, char *from, size_t size) { return add_copy(p, from, size, false); }
EXPORT int driver_pushq(ErlDrvPort p, char *from, size_t size) { return add_copy(p, from, size, true); }

EXPORT size_t driver_sizeq(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    return d ? d->size : (size_t)-1;
}
EXPORT size_t driver_deq(ErlDrvPort p, size_t size)
{
    struct Door *d = door_of(p);
    if (!d || size > d->size) return (size_t)-1;
    d->size -= size;
    while (size) {
        SysIOVec *v = &d->iov[d->first];
        if (v->iov_len > size) {
            v->iov_base = (char *)v->iov_base + size, v->iov_len -= size;
            break;
        }
        size -= v->iov_len;
        driver_free_binary(d->of[d->first++]);
    }
    if (d->first == d->used) d->first = d->used = 0;
    return d->size;
}
EXPORT SysIOVec *driver_peekq(ErlDrvPort p, int *n)
{
    struct Door *d = door_of(p);
    *n = d ? (int)(d->used - d->first) : -1;
    return *n > 0 ? d->iov + d->first : NULL;
}
EXPORT size_t driver_peekqv(ErlDrvPort p, ErlIOVec *v)
{
    struct Door *d = door_of(p);
    if (!d) return (size_t)-1;
    v->vsize = (int)(d->used - d->first);
    v->size = v->vsize ? d->size : 0;
    v->iov = v->vsize ? d->iov + d->first : NULL;
    v->binv = v->vsize ? d->of + d->first : NULL;
    return d->size;
}

/* ---- the lock of a port, for drivers whose own threads use its queue */

struct erl_drv_port_data_lock { ErlNifMutex *lock; _Atomic long count; struct Door *door; };

EXPORT ErlDrvPDL driver_pdl_create(ErlDrvPort p)
{
    struct Door *d = door_of(p);
    if (!d || d->lock) return NULL;
    ErlDrvPDL l = malloc(sizeof *l);
    if (!l) abort();
    l->lock = enif_mutex_create("port_data_lock"), l->count = 1, l->door = d;
    d->count++;
    d->lock = l;
    return l;
}
static long pdl_less(ErlDrvPDL l)
{
    long left = --l->count;
    if (left == 0) {
        l->door->lock = NULL;
        door_done(l->door);
        enif_mutex_destroy(l->lock);
        free(l);
    }
    return left;
}
EXPORT void driver_pdl_lock(ErlDrvPDL l) { l->count++, enif_mutex_lock(l->lock); }
EXPORT void driver_pdl_unlock(ErlDrvPDL l) { enif_mutex_unlock(l->lock), pdl_less(l); }
EXPORT long driver_pdl_get_refc(ErlDrvPDL l) { return l->count; }
EXPORT long driver_pdl_inc_refc(ErlDrvPDL l) { return ++l->count; }
EXPORT long driver_pdl_dec_refc(ErlDrvPDL l) { return pdl_less(l); }

/* ---- terms, described word by word */

EXPORT const ErlDrvTermData driver_term_nil = NIL ^ FACE;
EXPORT ErlDrvTermData driver_mk_term_nil(void) { return driver_term_nil; }
EXPORT ErlDrvTermData driver_mk_atom(char *name) { return enif_make_atom(NULL, name); }

/* How many words follow each kind. */
static const int follow[] = {
    [ERL_DRV_NIL] = 0, [ERL_DRV_ATOM] = 1, [ERL_DRV_INT] = 1, [ERL_DRV_PORT] = 1, [ERL_DRV_BINARY] = 3, [ERL_DRV_STRING] = 2, [ERL_DRV_TUPLE] = 1,
    [ERL_DRV_LIST] = 1, [ERL_DRV_STRING_CONS] = 2, [ERL_DRV_PID] = 1, [ERL_DRV_FLOAT] = 1, [ERL_DRV_EXT2TERM] = 2, [ERL_DRV_UINT] = 1,
    [ERL_DRV_BUF2BINARY] = 2, [ERL_DRV_INT64] = 1, [ERL_DRV_UINT64] = 1, [ERL_DRV_MAP] = 1};

/* Whether the words describe one term. What only shows when it is made is not looked at: bytes that are no term in the external
 * format, a key that comes twice. Answers how many terms are needed at once at most, or 0. */
static size_t check_words(const ErlDrvTermData *w, int n)
{
    int64_t depth = 0, most = 0;
    int i = 0;
    while (i < n) {
        ErlDrvTermData kind = w[i++];
        if (kind < ERL_DRV_NIL || kind > ERL_DRV_MAP || i + follow[kind] > n) return 0;
        const ErlDrvTermData *a = w + i;
        i += follow[kind];
        switch (kind) {
        case ERL_DRV_ATOM: if ((shown(a[0]) & 15) != ATOM) return 0; break;
        case ERL_DRV_PORT: if ((shown(a[0]) & 15) != PORT_ADDRESS) return 0; break;
        case ERL_DRV_PID: if ((shown(a[0]) & 15) != PID_ADDRESS) return 0; break;
        case ERL_DRV_BINARY: if (!a[0] || a[1] + a[2] > (uint64_t)((ErlDrvBinary *)a[0])->orig_size) return 0; break;
        case ERL_DRV_BUF2BINARY: if (!a[0] && a[1]) return 0; break;
        case ERL_DRV_STRING: if (!a[0] || (int)a[1] < 0) return 0; break;
        case ERL_DRV_STRING_CONS:
            if (!a[0] || (int)a[1] < 0 || depth < 1) return 0;
            continue;
        case ERL_DRV_EXT2TERM: if (!a[0] || (int64_t)a[1] <= 0) return 0; break;
        case ERL_DRV_LIST:
            if ((int)a[0] <= 0) return 0;
            depth -= (int64_t)a[0];
            break;
        case ERL_DRV_TUPLE: case ERL_DRV_MAP:
            if ((int)a[0] < 0) return 0;
            depth -= (int64_t)a[0] * (kind == ERL_DRV_MAP ? 2 : 1);
            break;
        }
        if (depth < 0) return 0;
        if (++depth > most) most = depth;
    }
    return depth == 1 ? (size_t)most : 0;
}

static ERL_NIF_TERM bytes_term(struct enif_environment_t *env, const char *from, size_t size)
{
    ERL_NIF_TERM t;
    unsigned char *to = enif_make_new_binary(env, size, &t);
    if (size) memcpy(to, from, size);
    return t;
}

static bool build(struct enif_environment_t *env, const ErlDrvTermData *w, int n, ERL_NIF_TERM *stack)
{
    size_t top = 0;
    for (int i = 0; i < n;) {
        ErlDrvTermData kind = w[i++];
        const ErlDrvTermData *a = w + i;
        i += follow[kind];
        ERL_NIF_TERM t = NIL ^ FACE;
        switch (kind) {
        case ERL_DRV_ATOM: case ERL_DRV_PORT: case ERL_DRV_PID: t = a[0]; break;
        case ERL_DRV_INT: t = enif_make_int64(env, (int64_t)a[0]); break;
        case ERL_DRV_UINT: t = enif_make_uint64(env, a[0]); break;
        case ERL_DRV_INT64: t = enif_make_int64(env, *(int64_t *)a[0]); break;
        case ERL_DRV_UINT64: t = enif_make_uint64(env, *(uint64_t *)a[0]); break;
        case ERL_DRV_FLOAT:
            if (!isfinite(*(double *)a[0])) return false;
            t = enif_make_double(env, *(double *)a[0]);
            break;
        case ERL_DRV_BINARY: t = bytes_term(env, ((ErlDrvBinary *)a[0])->orig_bytes + a[2], a[1]); break;
        case ERL_DRV_BUF2BINARY: t = bytes_term(env, (const char *)a[0], a[1]); break;
        case ERL_DRV_STRING: t = enif_make_string_len(env, (const char *)a[0], a[1], ERL_NIF_LATIN1); break;
        case ERL_DRV_STRING_CONS:
            for (size_t k = a[1]; k--;) stack[top - 1] = enif_make_list_cell(env, small(((const unsigned char *)a[0])[k]) ^ FACE, stack[top - 1]);
            continue;
        case ERL_DRV_EXT2TERM: if (!read_term(env, (const void *)a[0], a[1], &t, false, true)) return false; break;
        case ERL_DRV_TUPLE:
            top -= a[0];
            t = enif_make_tuple_from_array(env, stack + top, (unsigned)a[0]);
            break;
        case ERL_DRV_LIST:
            /* The last one is the end of the list. */
            t = stack[top - 1];
            for (size_t k = 2; k <= a[0]; k++) t = enif_make_list_cell(env, stack[top - k], t);
            top -= a[0];
            break;
        case ERL_DRV_MAP: {
            size_t size = a[0];
            top -= 2 * size;
            ERL_NIF_TERM *all = malloc(2 * size * sizeof *all + 1);
            if (!all) abort();
            for (size_t k = 0; k < size; k++) all[k] = stack[top + 2 * k], all[size + k] = stack[top + 2 * k + 1];
            bool well = enif_make_map_from_arrays(env, all, all + size, size, &t);
            free(all);
            if (!well) return false;
        }
        }
        stack[top++] = t;
    }
    return true;
}

/* -1 if this is no term, 0 if nobody is there to get it, 1 if it was sent. */
static int send_words(ErlDrvTermData to, const ErlDrvTermData *w, int n)
{
    size_t most = check_words(w, n);
    if (!most) return -1;
    ERL_NIF_TERM few[32], *stack = most <= 32 ? few : malloc(most * sizeof *stack);
    if (!stack) abort();
    struct enif_environment_t *env = enif_alloc_env();
    ErlNifPid pid = {to};
    int code = build(env, w, n, stack) ? enif_send(NULL, &pid, env, stack[0]) : -1;
    enif_free_env(env);
    if (stack != few) free(stack);
    return code;
}

/* These two may be called by any thread, also when the port is gone. */
static int may_send(ErlDrvTermData port, ErlDrvTermData *connected)
{
    if ((shown(port) & 15) != PORT_ADDRESS) return -1;
    struct Door *d = door_at(address_in(port));
    if (!d) return -1;
    bool closing = d->closing;
    if (connected) *connected = d->connected;
    door_done(d);
    return !closing;
}
EXPORT int erl_drv_output_term(ErlDrvTermData port, ErlDrvTermData *w, int n)
{
    ErlDrvTermData to;
    int code = may_send(port, &to);
    return code > 0 ? send_words(to, w, n) : code;
}
EXPORT int erl_drv_send_term(ErlDrvTermData port, ErlDrvTermData to, ErlDrvTermData *w, int n)
{
    int code = may_send(port, NULL);
    return code > 0 ? send_words(to, w, n) : code;
}
/* The older two get the port as only its own callbacks have it. */
EXPORT int driver_output_term(ErlDrvPort p, ErlDrvTermData *w, int n)
{
    struct Door *d = door_of(p);
    return !d ? -1 : d->closing ? 0 : send_words(d->connected, w, n);
}
EXPORT int driver_send_term(ErlDrvPort p, ErlDrvTermData to, ErlDrvTermData *w, int n)
{
    if (on_seat()) {
        struct Door *d = door_of(p);
        if (!d || d->closing) return d ? 0 : -1;
    }
    return send_words(to, w, n);
}

/* ---- what a port has read */

/* `{data, What}`, where the header is a list in front of what the options of the port make of the rest. */
static void tell_data(struct Door *d, const char *head, size_t head_size, const char *from, size_t size, int line)
{
    struct enif_environment_t *env = enif_alloc_env();
    ERL_NIF_TERM t = NIL ^ FACE;
    if (!(d->flags & PORT_FLAG_BINARY)) t = enif_make_string_len(env, from, size, ERL_NIF_LATIN1);
    else if (from) t = bytes_term(env, from, size);
    while (head_size) t = enif_make_list_cell(env, small((unsigned char)head[--head_size]) ^ FACE, t);
    if (line >= 0) {
        ERL_NIF_TERM two[2] = {enif_make_atom(env, line ? "eol" : "noeol"), t};
        t = enif_make_tuple_from_array(env, two, 2);
    }
    ERL_NIF_TERM two[2] = {enif_make_atom(env, "data"), t};
    tell_connected(d, env, enif_make_tuple_from_array(env, two, 2));
}

static void add_to_line(struct Door *d, char c)
{
    if (d->line_used % 256 == 0) {
        d->line = realloc(d->line, d->line_used + 256);
        if (!d->line) abort();
    }
    d->line[d->line_used++] = c;
}
static void tell_line(struct Door *d, const char *head, size_t head_size, bool whole)
{
    size_t size = d->line_used;
    d->line_used = 0;
    /* An empty one still has an address. */
    tell_data(d, head, head_size, d->line ? d->line : "", size, whole);
}
/* Cuts what comes into lines, which end with LF or with CR LF. One that is too long comes in parts. */
static void take_lines(struct Door *d, const char *head, size_t head_size, const char *from, size_t size)
{
    while (size) {
        if (*from == '\n') {
            d->line_state = WITHIN;
            from++, size--;
            tell_line(d, head, head_size, true);
            continue;
        }
        switch (d->line_state) {
        case WITHIN:
            if (d->line_used == d->line_most) d->line_state = FULL;
            else {
                if (*from == '\r') d->line_state = CR_INSIDE; else add_to_line(d, *from);
                from++, size--;
            }
            break;
        case FULL:
            if (*from == '\r') {
                from++, size--;
                d->line_state = CR_AFTER;
            } else {
                d->line_state = WITHIN;
                tell_line(d, head, head_size, false);
            }
            break;
        case CR_INSIDE:
            add_to_line(d, '\r');
            d->line_state = WITHIN;
            break;
        case CR_AFTER:
            d->line_state = CR_INSIDE;
            tell_line(d, head, head_size, false);
            break;
        }
    }
}
/* What is left of the last line. */
void end_lines(struct Door *d)
{
    if (!(d->flags & PORT_FLAG_LINE)) return;
    if (d->line_state == CR_AFTER) {
        if (d->line_used) tell_line(d, NULL, 0, false);
        d->line_state = CR_INSIDE;
    }
    if (d->line_state == CR_INSIDE) add_to_line(d, '\r');
    d->line_state = WITHIN;
    if (d->line_used) tell_line(d, NULL, 0, false);
}

EXPORT int driver_output2(ErlDrvPort p, char *head, size_t head_size, char *from, size_t size)
{
    struct Door *d = door_of(p);
    if (!d || d->closing) return d ? 0 : -1;
    d->bytes_in += head_size + size;
    if (d->flags & PORT_FLAG_LINE) take_lines(d, head, head_size, from, size);
    else tell_data(d, head, head_size, from, size, -1);
    return 0;
}
EXPORT int driver_output(ErlDrvPort p, char *from, size_t size) { return driver_output2(p, NULL, 0, from, size); }

/* These two do not look for lines. */
EXPORT int driver_output_binary(ErlDrvPort p, char *head, size_t head_size, ErlDrvBinary *b, size_t from, size_t size)
{
    struct Door *d = door_of(p);
    if (!d || d->closing) return d ? 0 : -1;
    d->bytes_in += head_size + size;
    tell_data(d, head, head_size, b->orig_bytes + from, size, -1);
    return 0;
}
EXPORT int driver_outputv(ErlDrvPort p, char *head, size_t head_size, ErlIOVec *v, size_t skip)
{
    if (v->size <= skip) return driver_output2(p, head, head_size, NULL, 0);
    struct Door *d = door_of(p);
    if (!d || d->closing) return d ? 0 : -1;
    d->bytes_in += head_size + v->size - skip;
    SysIOVec *iov;
    ErlDrvBinary **of;
    int n = without(v, skip, &iov, &of);
    struct enif_environment_t *env = enif_alloc_env();
    ERL_NIF_TERM t = NIL ^ FACE;
    for (int i = n; i--;) {
        if (d->flags & PORT_FLAG_BINARY) {
            /* The last piece is the end of the list and not in one. */
            ERL_NIF_TERM one = bytes_term(env, iov[i].iov_base, iov[i].iov_len);
            t = shown(t) == NIL ? one : enif_make_list_cell(env, one, t);
        } else for (size_t k = iov[i].iov_len; k--;) t = enif_make_list_cell(env, small(((unsigned char *)iov[i].iov_base)[k]) ^ FACE, t);
    }
    while (head_size) t = enif_make_list_cell(env, small((unsigned char)head[--head_size]) ^ FACE, t);
    ERL_NIF_TERM two[2] = {enif_make_atom(env, "data"), t};
    tell_connected(d, env, enif_make_tuple_from_array(env, two, 2));
    return 0;
}

/* ---- monitors */

EXPORT int driver_compare_monitors(const ErlDrvMonitor *a, const ErlDrvMonitor *b) { return memcmp(a, b, sizeof *a); }

/* ---- the system */

EXPORT int null_func(void) { return 0; }
EXPORT int driver_get_now(ErlDrvNowData *to)
{
    if (!to) return -1;
    /* The answer is three small numbers in one: the engine never says the same time twice. */
    Word us = ask4(NULL, ASK_NOW_NUMBER, 0, 0, 0, 0);
    to->megasecs = (unsigned long)(us / 1000000000000), to->secs = (unsigned long)(us / 1000000 % 1000000), to->microsecs = (unsigned long)(us % 1000000);
    return 0;
}
/* Libraries of libraries: the path is one without its ending. */
static _Thread_local char *dl_failure;
static void note_failure(void)
{
    const char *e = dlerror();
    free(dl_failure);
    dl_failure = strdup(e ? e : "Unspecified error");
}
EXPORT void *driver_dl_open(char *path)
{
    char *whole = malloc(strlen(path) + 4);
    if (!whole) abort();
    void *handle = open_file_of(strcat(strcpy(whole, path), ".so"));
    free(whole);
    if (!handle) note_failure();
    return handle;
}
EXPORT void *driver_dl_sym(void *handle, char *name)
{
    void *at = dlsym(handle, name);
    if (!at) note_failure();
    return at;
}
EXPORT int driver_dl_close(void *handle)
{
    int code = dlclose(handle);
    if (code) note_failure();
    return code;
}
EXPORT char *driver_dl_error(void) { return dl_failure ? dl_failure : "Unspecified error"; }
