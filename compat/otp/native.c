/* A native library that calls the functions of `erl_nif` as native.erl tells it to: `run(Steps, Terms)` goes through a list of
 * `{What, A, B, C}` over sixteen terms, notes what the functions answer, and gives back the notes and the terms. The same file, compiled
 * against OTP's own header, runs on OTP and on this project's VM.
 *
 * Only what the documentation defines is asked for. Where the answer may differ from run to run, a step notes something that may not. */
#include <erl_nif.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define TERMS 16
typedef struct { int number; ErlNifMonitor monitor; ErlNifPid tell; int fd; } Thing;
static ErlNifResourceType *things, *others;
static ErlNifMutex *lock;
static int alive, loads;

struct Run { ErlNifEnv *env; ERL_NIF_TERM r[TERMS], notes; int over; ERL_NIF_TERM last; };
static void note(struct Run *x, long long n) { x->notes = enif_make_list_cell(x->env, enif_make_int64(x->env, n), x->notes); }
static void note_term(struct Run *x, ERL_NIF_TERM t) { x->notes = enif_make_list_cell(x->env, t, x->notes); }
static ERL_NIF_TERM bytes(ErlNifEnv *env, const void *at, size_t n)
{
    ERL_NIF_TERM t;
    memcpy(enif_make_new_binary(env, n, &t), at, n);
    return t;
}

static void count_alive(int by)
{
    enif_mutex_lock(lock);
    alive += by;
    enif_mutex_unlock(lock);
}
static void thing_ends(ErlNifEnv *env, void *at) { (void)env, (void)at, count_alive(-1); }
static void thing_told(ErlNifEnv *env, void *at, ErlNifPid *pid, ErlNifMonitor *m)
{
    Thing *t = at;
    ErlNifEnv *own = enif_alloc_env();
    enif_send(env, &t->tell, own, enif_make_tuple5(own, enif_make_atom(own, "down"), enif_make_int(own, t->number), enif_make_pid(own, pid), enif_make_int(own, enif_compare_monitors(m, &t->monitor)), enif_make_monitor_term(own, m)));
    enif_free_env(own);
}
static void thing_stops(ErlNifEnv *env, void *at, ErlNifEvent fd, int direct)
{
    (void)env, (void)at, (void)direct;
    close(fd);
}
static void thing_called(ErlNifEnv *env, void *at, void *data) { (void)env; *(int *)data += ((Thing *)at)->number; }
static Thing *new_thing(int number, size_t more)
{
    Thing *t = enif_alloc_resource(things, sizeof *t + more);
    t->number = number, t->fd = -1;
    memset(t + 1, 'a' + number % 26, more);
    count_alive(1);
    return t;
}

static const long long numbers[] = {0, 1, -1, 255, 65536, 2147483647, -2147483648LL, 2147483648LL, -2147483649LL, 4294967295LL, 4294967296LL, 576460752303423487LL, 576460752303423488LL,
    -576460752303423488LL, -576460752303423489LL, 9223372036854775807LL, -9223372036854775807LL - 1, 1152921504606846976LL};
#define A x->r[a & 15]
#define B x->r[b & 15]
#define TO x->r[c & 15]

static ERL_NIF_TERM run(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]);

static void look(struct Run *x, ERL_NIF_TERM t)
{
    ErlNifEnv *env = x->env;
    note(x, enif_is_atom(env, t) | enif_is_binary(env, t) << 1 | enif_is_ref(env, t) << 2 | enif_is_fun(env, t) << 3 | enif_is_pid(env, t) << 4 | enif_is_port(env, t) << 5
        | enif_is_empty_list(env, t) << 6 | enif_is_list(env, t) << 7 | enif_is_tuple(env, t) << 8 | enif_is_map(env, t) << 9 | enif_is_number(env, t) << 10 | enif_is_exception(env, t) << 11
        | (int)enif_term_type(env, t) << 12);
}
static void read_numbers(struct Run *x, ERL_NIF_TERM t, int c)
{
    ErlNifEnv *env = x->env;
    int i = 7;
    unsigned u = 7;
    long l = 7;
    unsigned long ul = 7;
    ErlNifSInt64 i64 = 7;
    ErlNifUInt64 u64 = 7;
    double d = 7;
    /* What is left there by a function that answers 0 is not defined. */
    int is[7] = {enif_get_int(env, t, &i) || (i = 7, 0), enif_get_uint(env, t, &u) || (u = 7, 0), enif_get_long(env, t, &l) || (l = 7, 0), enif_get_ulong(env, t, &ul) || (ul = 7, 0),
        enif_get_int64(env, t, &i64) || (i64 = 7, 0), enif_get_uint64(env, t, &u64) || (u64 = 7, 0), enif_get_double(env, t, &d) || (d = 7, 0)};
    for (int k = 0; k < 7; k++) note(x, is[k]);
    TO = enif_make_tuple7(env, enif_make_int(env, i), enif_make_uint(env, u), enif_make_long(env, l), enif_make_ulong(env, ul), enif_make_int64(env, i64), enif_make_uint64(env, u64), enif_make_double(env, d));
}
static void read_atom(struct Run *x, ERL_NIF_TERM t, int b)
{
    char text[1100];
    unsigned n = 77;
    ErlNifCharEncoding way = b & 1 ? ERL_NIF_LATIN1 : ERL_NIF_UTF8;
    memset(text, 0, sizeof text);
    note(x, enif_get_atom_length(x->env, t, &n, way)), note(x, n);
    int got = enif_get_atom(x->env, t, text, b & 2 ? sizeof text : (unsigned)(b % 24), way);
    note(x, got);
    if (got > 0) note_term(x, bytes(x->env, text, (size_t)got));
}
static int text_of(struct Run *x, ERL_NIF_TERM t, char *to, unsigned room, unsigned *n)
{
    ErlNifBinary b;
    if (enif_inspect_iolist_as_binary(x->env, t, &b) && b.size < room) return memcpy(to, b.data, b.size), to[b.size] = 0, *n = (unsigned)b.size, 1;
    if (enif_get_atom(x->env, t, to, room, ERL_NIF_UTF8)) return *n = (unsigned)strlen(to), 1;
    return 0;
}
static void write_atom(struct Run *x, ERL_NIF_TERM t, int b, int c)
{
    char text[1100];
    unsigned n;
    ERL_NIF_TERM made = TO;
    int well = 1;
    if (!text_of(x, t, text, sizeof text, &n)) return note(x, -1);
    /* Which atoms there are depends on what else is loaded. So it is one made before, or one that nobody makes. */
    if (b % 8 < 3 && b & 8) enif_make_new_atom(x->env, text, &made, b % 8 == 1 ? ERL_NIF_UTF8 : ERL_NIF_LATIN1);
    else if (b % 8 < 3) {
        n = n < 1000 ? n : 1000;
        memmove(text + 8, text, n), text[n += 8] = 0;
        memcpy(text, "nobody: ", 8);
    }
    switch (b % 8) {
    case 0: well = enif_make_existing_atom(x->env, text, &made, ERL_NIF_LATIN1); break;
    case 1: well = enif_make_existing_atom(x->env, text, &made, ERL_NIF_UTF8); break;
    case 2: well = enif_make_existing_atom_len(x->env, text, n, &made, ERL_NIF_LATIN1); break;
    case 3: well = enif_make_new_atom(x->env, text, &made, ERL_NIF_LATIN1); break;
    case 4: well = enif_make_new_atom_len(x->env, text, n, &made, ERL_NIF_UTF8); break;
    case 5: well = enif_make_new_atom(x->env, text, &made, ERL_NIF_UTF8); break;
    case 6: made = enif_make_atom_len(x->env, text, n); break;
    case 7: made = enif_make_atom(x->env, text); break;
    }
    note(x, well);
    if (well) TO = made;
}
static void write_string(struct Run *x, ERL_NIF_TERM t, int b, int c)
{
    char text[1100];
    unsigned n;
    if (!text_of(x, t, text, sizeof text, &n)) return note(x, -1);
    TO = b & 1 ? enif_make_string_len(x->env, text, n, b & 2 ? ERL_NIF_LATIN1 : ERL_NIF_UTF8) : enif_make_string(x->env, text, b & 2 ? ERL_NIF_LATIN1 : ERL_NIF_UTF8);
}
static void read_string(struct Run *x, ERL_NIF_TERM t, int b)
{
    char text[1100];
    unsigned n = 77;
    ErlNifCharEncoding way = b & 1 ? ERL_NIF_LATIN1 : ERL_NIF_UTF8;
    int well = enif_get_string_length(x->env, t, &n, way);
    note(x, well);
    if (well) note(x, n);
    int got = enif_get_string(x->env, t, text, b & 2 ? sizeof text : (unsigned)(b % 24), way);
    note(x, got);
    if (got > 0) note_term(x, bytes(x->env, text, (size_t)got));
}
static void turn_around(struct Run *x, ERL_NIF_TERM t, int c)
{
    ErlNifBinary b;
    if (!enif_inspect_binary(x->env, t, &b)) return note(x, -1);
    note(x, (long long)b.size);
    ERL_NIF_TERM made;
    unsigned char *to = enif_make_new_binary(x->env, b.size, &made);
    for (size_t i = 0; i < b.size; i++) to[i] = b.data[b.size - 1 - i];
    /* It must be in the term although it was written after that was used. */
    ERL_NIF_TERM pair = enif_make_tuple2(x->env, made, t);
    if (b.size) to[0] ^= 1;
    TO = pair;
}
static void own_binary(struct Run *x, ERL_NIF_TERM t, int b, int c)
{
    ErlNifBinary from, own;
    if (!enif_inspect_iolist_as_binary(x->env, t, &from)) return note(x, -1);
    note(x, (long long)from.size);
    enif_alloc_binary(from.size, &own);
    memcpy(own.data, from.data, from.size);
    size_t size = b & 1 ? from.size : (size_t)b * 37 % 700;
    if (size != from.size) {
        enif_realloc_binary(&own, size);
        if (size > from.size) memset(own.data + from.size, 'z', size - from.size);
    }
    if (b & 2) return enif_release_binary(&own);
    TO = enif_make_binary(x->env, &own);
    /* Until the call is over it may still be read, and made into terms again. */
    if (b & 4 && size) TO = enif_make_tuple3(x->env, TO, enif_make_int(x->env, own.data[size - 1]), enif_make_binary(x->env, &own));
}
static void lists(struct Run *x, ERL_NIF_TERM t, int c)
{
    ERL_NIF_TERM all[1000], first, rest = t;
    unsigned n = 0, length = 77;
    while (n < 1000 && enif_get_list_cell(x->env, rest, &first, &rest)) all[n++] = first;
    note(x, n), note(x, enif_get_list_length(x->env, t, &length)), note(x, length);
    for (unsigned i = 0; i < n / 2; i++) first = all[i], all[i] = all[n - 1 - i], all[n - 1 - i] = first;
    TO = enif_make_tuple2(x->env, enif_make_list_from_array(x->env, all, n), rest);
}
static void tuples(struct Run *x, ERL_NIF_TERM t, int c)
{
    const ERL_NIF_TERM *at;
    int n = 77;
    note(x, enif_get_tuple(x->env, t, &n, &at)), note(x, n);
    if (n == 77) return;
    ERL_NIF_TERM all[300];
    if (n > 300) return;
    for (int i = 0; i < n; i++) all[i] = at[n - 1 - i];
    TO = n == 3 ? enif_make_tuple3(x->env, at[2], at[1], at[0]) : enif_make_tuple_from_array(x->env, all, (unsigned)n);
}
static void walk_map(struct Run *x, ERL_NIF_TERM t, int b, int c)
{
    ErlNifMapIterator i;
    ERL_NIF_TERM keys[400], values[400], made = TO;
    size_t n = 0, size = 77;
    if (!enif_get_map_size(x->env, t, &size) || size > 400) return note(x, -1);
    note(x, (long long)size);
    note(x, enif_map_iterator_create(x->env, t, &i, b & 1 ? ERL_NIF_MAP_ITERATOR_LAST : ERL_NIF_MAP_ITERATOR_FIRST));
    note(x, enif_map_iterator_is_head(x->env, &i) | enif_map_iterator_is_tail(x->env, &i) << 1);
    while (enif_map_iterator_get_pair(x->env, &i, &keys[n], &values[n])) {
        n++;
        if (b & 1) enif_map_iterator_prev(x->env, &i); else enif_map_iterator_next(x->env, &i);
        if (n == 400) break;
    }
    note(x, (long long)n), note(x, enif_map_iterator_is_head(x->env, &i) | enif_map_iterator_is_tail(x->env, &i) << 1);
    /* And back by one. */
    ERL_NIF_TERM key, value;
    note(x, b & 1 ? enif_map_iterator_next(x->env, &i) : enif_map_iterator_prev(x->env, &i));
    if (n && enif_map_iterator_get_pair(x->env, &i, &key, &value)) note(x, enif_is_identical(key, keys[n - 1]) | enif_is_identical(value, values[n - 1]) << 1);
    enif_map_iterator_destroy(x->env, &i);
    if (b & 2 && n) keys[n - 1] = keys[0];
    int well = enif_make_map_from_arrays(x->env, keys, b & 4 ? keys : values, n, &made);
    note(x, well);
    if (well) TO = made;
}
static void change_map(struct Run *x, int what, int a, int b, int c)
{
    ERL_NIF_TERM made = TO;
    int well = what == 0 ? enif_get_map_value(x->env, A, B, &made) : what == 1 ? enif_make_map_put(x->env, A, B, TO, &made) : what == 2 ? enif_make_map_update(x->env, A, B, TO, &made)
        : enif_make_map_remove(x->env, A, B, &made);
    note(x, well);
    if (well) TO = made;
}
static void external(struct Run *x, ERL_NIF_TERM t, int b, int c)
{
    ErlNifBinary bin;
    ERL_NIF_TERM made;
    note(x, enif_term_to_binary(x->env, t, &bin));
    ErlNifEnv *own = b & 4 ? enif_alloc_env() : x->env;
    size_t used = enif_binary_to_term(own, bin.data, b & 1 ? bin.size : bin.size * 3 / 4, &made, b & 2 ? ERL_NIF_BIN2TERM_SAFE : 0);
    note(x, used == bin.size ? -1 : (long long)used);
    if (used) TO = enif_make_copy(x->env, made);
    if (b & 4) enif_free_env(own);
    if (b & 8) TO = enif_make_binary(x->env, &bin); else enif_release_binary(&bin);
}
static void decode(struct Run *x, ERL_NIF_TERM t, int c)
{
    ErlNifBinary bin;
    ERL_NIF_TERM made;
    if (!enif_inspect_binary(x->env, t, &bin)) return note(x, -1);
    size_t used = enif_binary_to_term(x->env, bin.data, bin.size, &made, 0);
    note(x, (long long)used);
    if (used) TO = made;
}
static void other_places(struct Run *x, ERL_NIF_TERM t, int b, int c)
{
    ErlNifEnv *one = enif_alloc_env(), *two = enif_alloc_env();
    ERL_NIF_TERM there = enif_make_copy(one, t), more = enif_make_list2(one, there, enif_make_tuple2(one, there, enif_make_int(one, b)));
    note(x, enif_is_identical(there, t) | (enif_compare(there, t) == 0) << 1);
    ERL_NIF_TERM second = enif_make_copy(two, more);
    enif_clear_env(one);
    if (b & 1) second = enif_make_tuple2(two, second, enif_make_copy(two, enif_make_string(one, "another", ERL_NIF_LATIN1)));
    enif_free_env(one);
    TO = enif_make_copy(x->env, second);
    enif_free_env(two);
}
static void send(struct Run *x, ERL_NIF_TERM t, int b)
{
    ErlNifPid me;
    enif_self(x->env, &me);
    if (b & 1) {
        ErlNifEnv *own = enif_alloc_env();
        for (int i = 0; i < b % 3 + 1; i++) {
            note(x, enif_send(x->env, &me, own, enif_make_tuple2(own, enif_make_int(own, i), enif_make_copy(own, t))));
            enif_clear_env(own);
        }
        enif_free_env(own);
    } else note(x, enif_send(x->env, &me, NULL, t));
}
static void processes(struct Run *x, ERL_NIF_TERM t, int c)
{
    ErlNifPid me, pid;
    ErlNifPort port;
    note(x, enif_self(x->env, &me) == &me), note(x, enif_is_current_process_alive(x->env)), note(x, enif_is_process_alive(x->env, &me));
    int is = enif_get_local_pid(x->env, t, &pid);
    note(x, is);
    if (is) note(x, enif_is_process_alive(x->env, &pid)), TO = enif_make_tuple2(x->env, enif_make_int(x->env, enif_compare_pids(&me, &pid) == 0), enif_make_pid(x->env, &pid));
    is = enif_get_local_port(x->env, t, &port);
    note(x, is);
    if (is) note(x, enif_is_port_alive(x->env, &port));
    is = enif_whereis_pid(x->env, t, &pid);
    note(x, is);
    if (is) note(x, enif_compare_pids(&me, &pid) == 0), note(x, enif_is_process_alive(x->env, &pid));
    note(x, enif_whereis_port(x->env, t, &port));
    enif_set_pid_undefined(&pid);
    note(x, enif_is_pid_undefined(&pid) | enif_is_pid_undefined(&me) << 1 | enif_is_process_alive(x->env, &pid) << 2);
    note_term(x, enif_make_pid(x->env, &pid));
}
static void resources(struct Run *x, int a, int b, int c)
{
    void *at = NULL;
    if (enif_get_resource(x->env, A, others, &at)) note(x, -5);
    if (enif_get_resource(x->env, A, things, &at)) {
        Thing *t = at;
        size_t more = enif_sizeof_resource(t) - sizeof *t;
        note(x, t->number), note(x, (long long)more);
        if (b & 1) TO = enif_make_resource(x->env, t);
        else TO = enif_make_resource_binary(x->env, t, t + 1, more);
        if (!(b & 1)) TO = enif_make_sub_binary(x->env, TO, more / 3, more / 3);
        return note(x, enif_is_identical(enif_make_resource(x->env, t), A));
    }
    note(x, -1);
    Thing *t = new_thing(b, (size_t)(b * 53 % 900));
    if (b & 2) enif_keep_resource(t), enif_release_resource(t);
    TO = b & 4 ? enif_make_resource_binary(x->env, t, t + 1, (size_t)(b * 53 % 900)) : enif_make_resource(x->env, t);
    if (b & 8) TO = enif_make_list2(x->env, TO, enif_make_resource(x->env, t));
    enif_release_resource(t);
    int sum = 1;
    note(x, enif_dynamic_resource_call(x->env, enif_make_atom(x->env, "native"), enif_make_atom(x->env, "thing"), TO, &sum)), note(x, sum);
    note(x, enif_dynamic_resource_call(x->env, enif_make_atom(x->env, "native"), enif_make_atom(x->env, "nothing"), TO, &sum)), note(x, sum);
}
static void queue(struct Run *x, int a, int b, int c)
{
    ErlNifIOQueue *q = enif_ioq_create(ERL_NIF_IOQ_NORMAL);
    ErlNifIOVec first, *vec = &first;
    ERL_NIF_TERM tail = TO, head;
    int well = enif_inspect_iovec(b & 8 ? NULL : x->env, (size_t)(b % 5 == 4 ? 1000 : b % 5), A, &tail, &vec);
    note(x, well);
    if (well) {
        note(x, vec->iovcnt), note(x, (long long)vec->size), note_term(x, tail);
        note(x, enif_ioq_enqv(q, vec, vec->size / 3));
        if (b & 8) enif_free_iovec(vec);
    }
    ErlNifBinary bin, own;
    if (enif_inspect_binary(x->env, B, &bin)) {
        enif_alloc_binary(bin.size, &own);
        memcpy(own.data, bin.data, bin.size);
        note(x, enif_ioq_enq_binary(q, &own, bin.size / 2));
    }
    size_t size = enif_ioq_size(q), left = 77;
    note(x, (long long)size);
    note(x, enif_ioq_deq(q, size + 1, &left)), note(x, enif_ioq_deq(q, size / 4, &left)), note(x, (long long)left);
    int is = enif_ioq_peek_head(x->env, q, &size, &head);
    note(x, is);
    if (is) note(x, (long long)size), note_term(x, head);
    int n = 77;
    SysIOVec *all = enif_ioq_peek(q, &n);
    note(x, n);
    ERL_NIF_TERM list = enif_make_list(x->env, 0);
    for (int i = n; i-- > 0;) list = enif_make_list_cell(x->env, bytes(x->env, all[i].iov_base, all[i].iov_len), list);
    TO = list;
    enif_ioq_destroy(q);
}
static void times(struct Run *x, int a, int b)
{
    static const ErlNifTimeUnit units[] = {ERL_NIF_SEC, ERL_NIF_MSEC, ERL_NIF_USEC, ERL_NIF_NSEC, (ErlNifTimeUnit)9};
    ErlNifTime t = numbers[(unsigned)a % 11];
    note(x, enif_convert_time_unit(t, units[b % 5], units[b / 5 % 5]));
    note(x, enif_convert_time_unit(-1234567 * t, units[b % 4], units[b / 4 % 4]));
    ErlNifTime one = enif_monotonic_time(units[b % 5]), two = enif_monotonic_time(units[b % 5]);
    note(x, one <= two && two - one < 1000000000), note(x, enif_time_offset(units[b % 5]) == ERL_NIF_TIME_ERROR);
    look(x, enif_now_time(x->env));
}
static void many(struct Run *x, int a, int b, int c)
{
    ERL_NIF_TERM all[2000];
    unsigned n = (unsigned)b * 61 % 2000;
    for (unsigned i = 0; i < n; i++) all[i] = i % 7 ? A : enif_make_uint(x->env, i);
    ERL_NIF_TERM list = enif_make_list_from_array(x->env, all, n), tuple = enif_make_tuple_from_array(x->env, all, n), back;
    note(x, enif_make_reverse_list(x->env, list, &back));
    TO = enif_make_tuple3(x->env, enif_make_uint(x->env, n), b & 1 ? back : list, b & 2 ? tuple : enif_make_atom(x->env, "none"));
}
static void print(struct Run *x, ERL_NIF_TERM t, int b, int c)
{
    char text[3000];
    size_t room = b & 1 ? sizeof text : (size_t)(b % 40 + 1);
    memset(text, 0, sizeof text);
    int n = enif_snprintf(text, room, b & 2 ? "%T" : "<%5d|%-4s|%T|%c|%%|%lu|%.3f>", b & 2 ? t : (ERL_NIF_TERM)b, "ab", t, 'q', 123456789012UL, 1.5);
    if (b & 2) TO = bytes(x->env, text, strlen(text));
    /* How long it would have been is only told if it fits. */
    note(x, strlen(text) + 1 < room ? n : -1);
}
static void print_all(struct Run *x, ERL_NIF_TERM t, int b, int c)
{
    char text[3000];
    memset(text, 0, sizeof text);
    int n = enif_snprintf(text, sizeof text, "<%5d|%-4s|%T|%c|%%|%lu|%.3f>", b, "ab", t, 'q', 123456789012UL, 1.5);
    note(x, strlen(text) + 1 < sizeof text ? n : -1);
    TO = bytes(x->env, text, strlen(text));
}

static void step(struct Run *x, int what, int a, int b, int c)
{
    ErlNifEnv *env = x->env;
    ErlNifBinary bin;
    ERL_NIF_TERM t = 0;
    switch (what) {
    case 0: return look(x, A);
    case 1: return read_numbers(x, A, c);
    case 2:
        t = enif_make_int64(env, numbers[(unsigned)b % 18]);
        TO = enif_make_tuple6(env, t, enif_make_uint64(env, (ErlNifUInt64)numbers[(unsigned)b % 18]), enif_make_int(env, (int)numbers[(unsigned)b % 18]), enif_make_uint(env, (unsigned)numbers[(unsigned)b % 18]),
            enif_make_long(env, (long)numbers[(unsigned)b % 18]), enif_make_ulong(env, (unsigned long)numbers[(unsigned)b % 18]));
        return;
    case 3: return read_atom(x, A, b);
    case 4: return write_atom(x, A, b, c);
    case 5: return turn_around(x, A, c);
    case 6: {
        if (!enif_inspect_binary(env, A, &bin)) return note(x, -1);
        size_t from = bin.size ? (size_t)b % bin.size : 0;
        TO = enif_make_sub_binary(env, A, from, (bin.size - from) / 2);
        return;
    }
    case 7:
        if (!enif_inspect_iolist_as_binary(env, A, &bin)) return note(x, -1);
        note(x, (long long)bin.size);
        TO = bytes(env, bin.data, bin.size);
        return;
    case 8: return own_binary(x, A, b, c);
    case 9: return tuples(x, A, c);
    case 10: return lists(x, A, c);
    case 11: TO = enif_make_list_cell(env, A, B); return;
    case 12:
        note(x, enif_make_reverse_list(env, A, &t));
        if (enif_get_list_length(env, A, &(unsigned){0})) TO = t;
        return;
    case 13: TO = enif_make_list3(env, enif_make_tuple2(env, A, B), B, enif_make_tuple1(env, A)); return;
    case 14: return read_string(x, A, b);
    case 15: return write_string(x, A, b, c);
    case 16: case 17: case 18: case 19: return change_map(x, what - 16, a, b, c);
    case 20: return walk_map(x, A, b, c);
    case 21: TO = enif_make_new_map(env); return;
    case 22: {
        int order = enif_compare(A, B);
        return note(x, (order > 0) - (order < 0)), note(x, enif_is_identical(A, B));
    }
    case 23:
        note(x, (long long)enif_hash(ERL_NIF_PHASH2, A, 0));
        return note(x, enif_hash(ERL_NIF_INTERNAL_HASH, A, 5) == enif_hash(ERL_NIF_INTERNAL_HASH, B, 5));
    case 24: return external(x, A, b, c);
    case 25: return decode(x, A, c);
    case 26: return other_places(x, A, b, c);
    case 27: return send(x, A, b);
    case 28: return processes(x, A, c);
    case 29:
        TO = enif_make_ref(env);
        note(x, enif_is_ref(env, TO) | enif_is_identical(TO, enif_make_ref(env)) << 1);
        t = enif_make_unique_integer(env, b & 1 ? ERL_NIF_UNIQUE_POSITIVE : ERL_NIF_UNIQUE_MONOTONIC);
        return note(x, enif_is_number(env, t)), note(x, enif_compare(enif_make_unique_integer(env, ERL_NIF_UNIQUE_MONOTONIC), enif_make_unique_integer(env, ERL_NIF_UNIQUE_MONOTONIC)) < 0);
    case 30: case 31: return resources(x, a, b, c);
    case 32:
        x->last = b % 3 == 0 ? enif_make_badarg(env) : b % 3 == 1 ? enif_raise_exception(env, A) : enif_make_double(env, b & 4 ? NAN : INFINITY);
        note(x, enif_is_exception(env, x->last) | enif_has_pending_exception(env, NULL) << 1);
        x->over = 1;
        return;
    case 33: x->over = 2, x->last = enif_make_int(env, b); return;
    case 34: return print(x, A, b, c);
    case 35: return print_all(x, A, b, c);
    case 36: return queue(x, a, b, c);
    case 37: return times(x, a, b);
    case 38: return many(x, a, b, c);
    case 39:
        if (!enif_inspect_binary(env, A, &bin)) return note(x, -1);
        note(x, enif_realloc_binary(&bin, bin.size + (size_t)b % 300));
        memset(bin.data + bin.size - (size_t)b % 300, 'y', (size_t)b % 300);
        TO = enif_make_binary(env, &bin);
        return;
    case 40: TO = enif_make_double(env, (double)numbers[(unsigned)b % 18] / 3); return;
#if ERL_NIF_MAJOR_VERSION > 2 || ERL_NIF_MINOR_VERSION >= 18
    case 41: {
        /* Which number an atom has there is not told, only what the highest is. */
        unsigned index = 0, same = 1;
        note(x, enif_get_atom_cache_index(env, A, &index)), note(x, index <= enif_max_atom_cache_index());
        note(x, !enif_get_atom_cache_index(env, A, &same) || index == same);
        return note(x, (long long)enif_term_size(A));
    }
#endif
    }
}

/* Goes on where another call has stopped: what is left to do, the terms, the notes. */
static ERL_NIF_TERM go_on(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    struct Run x = {.env = env, .notes = argc > 2 ? argv[2] : enif_make_list(env, 0)};
    const ERL_NIF_TERM *all;
    ERL_NIF_TERM rest = argv[0], first;
    int n;
    if (!enif_get_tuple(env, argv[1], &n, &all) || n != TERMS) return enif_make_badarg(env);
    memcpy(x.r, all, sizeof x.r);
    while (enif_get_list_cell(env, rest, &first, &rest)) {
        int s[4];
        if (!enif_get_tuple(env, first, &n, &all) || n != 4) return enif_make_badarg(env);
        for (int i = 0; i < 4; i++) if (!enif_get_int(env, all[i], &s[i])) return enif_make_badarg(env);
        step(&x, s[0], s[1], s[2], s[3]);
        if (enif_has_pending_exception(env, NULL)) return enif_make_atom(env, "ignored");
        if (x.over == 2) {
            static const int flags[] = {0, ERL_NIF_DIRTY_JOB_CPU_BOUND, ERL_NIF_DIRTY_JOB_IO_BOUND};
            ERL_NIF_TERM next[3] = {rest, enif_make_tuple_from_array(env, x.r, TERMS), x.notes};
            return enif_schedule_nif(env, "go_on", flags[s[2] % 3], go_on, 3, next);
        }
    }
    return enif_make_tuple2(env, x.notes, enif_make_tuple_from_array(env, x.r, TERMS));
}
static ERL_NIF_TERM run(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) { return go_on(env, argc, argv); }

/* ---- what needs more than one call */

static ERL_NIF_TERM count(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) { return (void)argc, (void)argv, enif_make_int(env, alive); }

/* A resource that tells the caller when this process ends. */
static ERL_NIF_TERM watch(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    ErlNifPid pid;
    Thing *t = new_thing(5, 0);
    enif_self(env, &t->tell);
    int said = enif_get_local_pid(env, argv[0], &pid) ? enif_monitor_process(env, t, &pid, &t->monitor) : 9;
    ERL_NIF_TERM made = enif_make_tuple2(env, enif_make_int(env, said), enif_make_resource(env, t));
    enif_release_resource(t);
    return made;
}
static ERL_NIF_TERM unwatch(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    Thing *t;
    if (!enif_get_resource(env, argv[0], things, (void **)&t)) return enif_make_badarg(env);
    return enif_make_int(env, enif_demonitor_process(env, t, &t->monitor));
}

/* A pipe and a resource for it: `select` waits for something to read from it, `fill` writes to it, `drain` reads. */
static ERL_NIF_TERM make_pipe(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc, (void)argv;
    int fd[2];
    if (pipe(fd)) return enif_make_badarg(env);
    fcntl(fd[0], F_SETFL, O_NONBLOCK), fcntl(fd[1], F_SETFL, O_NONBLOCK);
    Thing *a = new_thing(1, 0), *b = new_thing(2, 0);
    a->fd = fd[0], b->fd = fd[1];
    ERL_NIF_TERM t = enif_make_tuple2(env, enif_make_resource(env, a), enif_make_resource(env, b));
    enif_release_resource(a), enif_release_resource(b);
    return t;
}
static ERL_NIF_TERM choose(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    Thing *t;
    int flags;
    if (!enif_get_resource(env, argv[0], things, (void **)&t) || !enif_get_int(env, argv[1], &flags)) return enif_make_badarg(env);
    if (!(flags & ERL_NIF_SELECT_CUSTOM_MSG)) return enif_make_int(env, enif_select(env, t->fd, (enum ErlNifSelectFlags)flags, t, NULL, argv[2]));
    ErlNifEnv *own = enif_alloc_env();
    ERL_NIF_TERM m = enif_make_tuple2(own, enif_make_atom(own, "own"), enif_make_copy(own, argv[2]));
    int said = enif_select_x(env, t->fd, (enum ErlNifSelectFlags)flags, t, NULL, m, own);
    enif_free_env(own);
    return enif_make_int(env, said);
}
static ERL_NIF_TERM fill(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    Thing *t;
    ErlNifBinary b;
    if (!enif_get_resource(env, argv[0], things, (void **)&t) || !enif_inspect_binary(env, argv[1], &b)) return enif_make_badarg(env);
    return enif_make_int(env, (int)write(t->fd, b.data, b.size));
}
static ERL_NIF_TERM drain(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    Thing *t;
    char some[100];
    if (!enif_get_resource(env, argv[0], things, (void **)&t)) return enif_make_badarg(env);
    ssize_t n = read(t->fd, some, sizeof some);
    return n < 0 ? enif_make_atom(env, "nothing") : bytes(env, some, (size_t)n);
}

/* Watches the file of another resource. */
static ERL_NIF_TERM grab(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    Thing *t, *of;
    int flags;
    if (!enif_get_resource(env, argv[0], things, (void **)&t) || !enif_get_resource(env, argv[1], things, (void **)&of) || !enif_get_int(env, argv[2], &flags)) return enif_make_badarg(env);
    return enif_make_int(env, enif_select(env, of->fd, (enum ErlNifSelectFlags)flags, t, NULL, argv[3]));
}
/* Another thread does it, and the message is for the process that called. */
struct Order { Thing *thing; int flags, said; ErlNifPid to; ErlNifEnv *env; ERL_NIF_TERM reference; };
static void *ordered(void *at)
{
    struct Order *o = at;
    o->said = enif_select(o->env, o->thing->fd, (enum ErlNifSelectFlags)o->flags, o->thing, &o->to, o->reference);
    return NULL;
}
static ERL_NIF_TERM aside(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    struct Order o = {0};
    ErlNifTid id;
    if (!enif_get_resource(env, argv[0], things, (void **)&o.thing) || !enif_get_int(env, argv[1], &o.flags)) return enif_make_badarg(env);
    enif_self(env, &o.to);
    o.env = enif_alloc_env();
    o.reference = enif_make_copy(o.env, argv[2]);
    if (enif_thread_create("aside", &id, ordered, &o, NULL)) return enif_make_badarg(env);
    enif_thread_join(id, NULL);
    enif_free_env(o.env);
    return enif_make_int(env, o.said);
}
/* A command for a port, with a term of the caller or with one of its own environment. */
static ERL_NIF_TERM tell_port(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    ErlNifPort port;
    int own;
    if (!enif_get_local_port(env, argv[0], &port) || !enif_get_int(env, argv[2], &own)) return enif_make_badarg(env);
    if (!own) return enif_make_int(env, enif_port_command(env, &port, NULL, argv[1]));
    ErlNifEnv *of = enif_alloc_env();
    int said = enif_port_command(env, &port, of, enif_make_copy(of, argv[1]));
    enif_free_env(of);
    return enif_make_tuple2(env, enif_make_int(env, said), enif_make_int(env, enif_is_port_alive(env, &port)));
}

/* Threads of the library's own send messages, wait for each other and use what the interface has for that. */
struct Team { ErlNifPid to; ErlNifMutex *mutex; ErlNifCond *moved; ErlNifRWLock *shared; ErlNifTSDKey key; int turn, size, sum; ErlNifEnv *env; ERL_NIF_TERM term; };
struct Member { struct Team *team; int number; };
static void *member(void *at)
{
    struct Member *m = at;
    struct Team *t = m->team;
    enif_tsd_set(t->key, m);
    enif_mutex_lock(t->mutex);
    while (t->turn != m->number) enif_cond_wait(t->moved, t->mutex);
    ErlNifEnv *env = enif_alloc_env();
    char name[40];
    enif_snprintf(name, sizeof name, "member_%d", ((struct Member *)enif_tsd_get(t->key))->number);
    ERL_NIF_TERM own[3] = {enif_make_atom(env, name), enif_make_string(env, enif_thread_name(enif_thread_self()), ERL_NIF_LATIN1), enif_make_copy(env, t->term)};
    enif_send(NULL, &t->to, env, enif_make_tuple_from_array(env, own, 3));
    enif_clear_env(env);
    if (m->number % 2) {
        ERL_NIF_TERM big;
        memset(enif_make_new_binary(env, 1000, &big), m->number, 1000);
        enif_send(NULL, &t->to, env, big);
    }
    enif_free_env(env);
    enif_rwlock_rwlock(t->shared);
    t->sum += m->number;
    enif_rwlock_rwunlock(t->shared);
    t->turn++;
    enif_cond_broadcast(t->moved);
    enif_mutex_unlock(t->mutex);
    if (m->number == 1) enif_thread_exit(m);
    return m;
}
static ERL_NIF_TERM threads(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    struct Team t = {.size = 4};
    struct Member all[4];
    ErlNifTid tid[4];
    enif_self(env, &t.to);
    t.env = enif_alloc_env();
    t.term = enif_make_copy(t.env, argv[0]);
    t.mutex = enif_mutex_create("team"), t.moved = enif_cond_create("moved"), t.shared = enif_rwlock_create("shared");
    enif_tsd_key_create("key", &t.key);
    ErlNifThreadOpts *o = enif_thread_opts_create("options");
    o->suggested_stack_size = 128;
    int well = strcmp(enif_mutex_name(t.mutex), "team") == 0 && strcmp(enif_cond_name(t.moved), "moved") == 0 && strcmp(enif_rwlock_name(t.shared), "shared") == 0;
    for (int i = 0; i < 4; i++) {
        all[i] = (struct Member){&t, i};
        well = well && enif_thread_create("worker", &tid[i], member, &all[i], i % 2 ? o : NULL) == 0;
    }
    well = well && !enif_equal_tids(tid[0], enif_thread_self()) && enif_equal_tids(enif_thread_self(), enif_thread_self());
    for (int i = 0; i < 4; i++) {
        void *said = NULL;
        well = well && enif_thread_join(tid[i], &said) == 0 && said == &all[i];
    }
    well = well && enif_mutex_trylock(t.mutex) == 0 && enif_rwlock_tryrlock(t.shared) == 0;
    enif_mutex_unlock(t.mutex), enif_rwlock_runlock(t.shared);
    well = well && enif_rwlock_tryrwlock(t.shared) == 0;
    enif_rwlock_rwunlock(t.shared);
    enif_rwlock_rlock(t.shared);
    int sum = t.sum;
    enif_rwlock_runlock(t.shared);
    enif_thread_opts_destroy(o), enif_tsd_key_destroy(t.key), enif_rwlock_destroy(t.shared), enif_cond_destroy(t.moved), enif_mutex_destroy(t.mutex);
    enif_free_env(t.env);
    return enif_make_tuple2(env, enif_make_int(env, well), enif_make_int(env, sum));
}
/* This one goes on after the call. */
static void *straggler(void *at)
{
    struct Team *t = at;
    usleep(20000);
    enif_send(NULL, &t->to, t->env, t->term);
    enif_free_env(t->env);
    enif_free(t);
    return NULL;
}
static ErlNifTid behind;
static ERL_NIF_TERM later(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    struct Team *t = enif_alloc(sizeof *t);
    enif_self(env, &t->to);
    t->env = enif_alloc_env();
    t->term = enif_make_tuple2(t->env, enif_make_atom(t->env, "late"), enif_make_copy(t->env, argv[0]));
    if (behind) enif_thread_join(behind, NULL);
    return enif_make_int(env, enif_thread_create("straggler", &behind, straggler, t, NULL));
}

static ERL_NIF_TERM about(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc, (void)argv;
    ErlNifSysInfo i;
    char value[100];
    size_t small = 3, size = sizeof value;
    memset(&i, 0, sizeof i);
    enif_system_info(&i, sizeof i);
    void *again = enif_realloc(enif_alloc(10), 1000);
    enif_free(again);
    int unset = enif_getenv("NO_SUCH_VARIABLE", value, &size), tight = enif_getenv("NATIVE_VARIABLE", value, &small), set = enif_getenv("NATIVE_VARIABLE", value, &size);
    char path[2000] = "";
    size_t length = sizeof path;
    enif_getenv("NATIVE", path, &length);
    void *self = enif_dlopen(path, NULL, NULL);
    ERL_NIF_TERM all[] = {
        enif_make_string(env, i.erts_version, ERL_NIF_LATIN1), enif_make_string(env, i.otp_release, ERL_NIF_LATIN1), enif_make_int(env, i.nif_major_version), enif_make_int(env, i.nif_minor_version),
        enif_make_int(env, i.smp_support), enif_make_int(env, i.thread_support), enif_make_int(env, i.dirty_scheduler_support), enif_make_int(env, unset), enif_make_int(env, tight), enif_make_uint(env, (unsigned)small),
        enif_make_int(env, set), enif_make_string_len(env, value, size, ERL_NIF_LATIN1), enif_make_int(env, self && enif_dlsym(self, "nif_init", NULL, NULL)), enif_make_int(env, self && enif_dlsym(self, "no_such_function", NULL, NULL)),
        enif_make_int(env, enif_thread_type() != ERL_NIF_THR_UNDEFINED), enif_make_int(env, *(int *)enif_priv_data(env)), enif_make_int64(env, enif_monotonic_time(ERL_NIF_NSEC)),
        enif_make_int64(env, enif_time_offset(ERL_NIF_NSEC)), enif_make_int(env, enif_consume_timeslice(env, 1) >= 0)};
    return enif_make_tuple_from_array(env, all, sizeof all / sizeof *all);
}
/* Not every system can tell this. */
static ERL_NIF_TERM used(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc, (void)argv;
    ERL_NIF_TERM t = enif_cpu_time(env);
    return enif_is_exception(env, t) ? t : enif_make_int(env, enif_is_tuple(env, t));
}
/* As small as a call can be. */
static ERL_NIF_TERM add(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    long a, b;
    if (!enif_get_long(env, argv[0], &a) || !enif_get_long(env, argv[1], &b)) return enif_make_badarg(env);
    return enif_make_long(env, a + b);
}

/* The first observation acknowledges entry. The second releases the call. */
#include <stdatomic.h>
static atomic_int stage;
static ERL_NIF_TERM pause_native(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    atomic_store(&stage, 1);
    if (argc == 1) {
        ErlNifPid target;
        if (!enif_get_local_pid(env, argv[0], &target) || !enif_send(env, &target, NULL, enif_make_atom(env, "entered")))
            return enif_make_badarg(env);
    }
    for (int i = 0; i < 6000 && atomic_load(&stage) != 3; ++i) usleep(1000);
    atomic_store(&stage, 4);
    return enif_make_atom(env, "finished");
}
static ERL_NIF_TERM release_native(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    int now = atomic_load(&stage);
    if (now == 1 || now == 2) atomic_store(&stage, now + 1);
    return enif_make_atom(env, now == 0 ? "starting" : now == 1 ? "entered" : now == 2 ? "waiting" : "finished");
}
static ErlNifFunc functions[] = {{"pause_native", 0, pause_native, ERL_NIF_DIRTY_JOB_IO_BOUND}, {"pause_native", 1, pause_native, ERL_NIF_DIRTY_JOB_IO_BOUND}, {"release_native", 0, release_native, 0},
    {"run", 2, run, 0}, {"run_apart", 2, run, ERL_NIF_DIRTY_JOB_CPU_BOUND}, {"count", 0, count, 0}, {"watch", 1, watch, 0}, {"unwatch", 1, unwatch, 0}, {"make_pipe", 0, make_pipe, 0},
    {"choose", 3, choose, 0}, {"fill", 2, fill, 0}, {"drain", 1, drain, 0}, {"grab", 4, grab, 0}, {"aside", 3, aside, 0}, {"tell_port", 3, tell_port, 0}, {"threads", 1, threads, 0}, {"later", 1, later, 0}, {"about", 0, about, 0}, {"used", 0, used, 0}, {"add", 2, add, 0}};

static int types(ErlNifEnv *env)
{
    ErlNifResourceTypeInit does = {.dtor = thing_ends, .stop = thing_stops, .down = thing_told, .members = 4, .dyncall = thing_called};
    ErlNifResourceFlags tried;
    /* A missing type cannot be taken over. The attempted operation still
     * has to be reported to a library that checks its load contract. */
    if (enif_open_resource_type(env, NULL, "absent", NULL, ERL_NIF_RT_TAKEOVER, &tried) ||
        tried != ERL_NIF_RT_TAKEOVER) return 1;
    things = enif_init_resource_type(env, "thing", &does, ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, &tried);
    others = enif_open_resource_type(env, NULL, "other", NULL, ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, &tried);
    return !things || !others;
}
static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM info)
{
    int code;
    if (enif_get_int(env, info, &code)) return code;
    if (!lock) lock = enif_mutex_create("native");
    loads++;
    *data = &loads;
    return types(env);
}
static int upgrade(ErlNifEnv *env, void **data, void **old, ERL_NIF_TERM info)
{
    int code;
    if (enif_get_int(env, info, &code)) return code;
    if (!lock) lock = enif_mutex_create("native");
    loads += 100;
    *data = &loads;
    (void)old;
    return types(env);
}
static void unload(ErlNifEnv *env, void *data) { (void)env, (void)data, loads += 1000; }
ERL_NIF_INIT(native, functions, load, NULL, upgrade, unload)
