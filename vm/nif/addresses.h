/* Addresses of sockets as the modules `prim_socket` and `prim_net` of OTP write them: as maps. */
#ifndef VM_NIF_ADDRESSES_H
#define VM_NIF_ADDRESSES_H

#include "functions.h"
#include <net/if.h>
#include <netinet/in.h>
#include <sys/socket.h>

/* Both the flag table and prim_net's interface mask use this BSD flag. */
#ifndef IFF_SIMPLEX
#define IFF_SIMPLEX 0
#endif

struct Address { union { struct sockaddr any; struct sockaddr_in v4; struct sockaddr_in6 v6; struct sockaddr_storage room; } at; socklen_t size; };

/* Reads an address in which `prim_socket` has already filled in what was left out. */
bool read_address(ErlNifEnv *env, ERL_NIF_TERM t, struct Address *to);
bool read_v4(ErlNifEnv *env, ERL_NIF_TERM t, struct in_addr *to);
ERL_NIF_TERM write_address(ErlNifEnv *env, const struct sockaddr *a, size_t size);
ERL_NIF_TERM write_v4(ErlNifEnv *env, const struct in_addr *a);
/* The family is an atom, if it is one that OTP has a name for. */
bool read_family(ErlNifEnv *env, ERL_NIF_TERM t, int *to);
ERL_NIF_TERM write_family(ErlNifEnv *env, int family);
/* Of `SOCK_STREAM` and the others. */
bool read_type(ErlNifEnv *env, ERL_NIF_TERM t, int *to);
ERL_NIF_TERM write_type(ErlNifEnv *env, int type);
/* The name of a problem as in `errno.h`, but in small letters. */
char *erl_errno_id(int code);
/* `{error, Name}` with such a name. */
ERL_NIF_TERM problem(ErlNifEnv *env, int code);
ERL_NIF_TERM make_map(ErlNifEnv *env, const char *const keys[], ERL_NIF_TERM values[], size_t n);
#define MAP(env, keys, values) make_map(env, keys, values, sizeof(values) / sizeof *(values))
ERL_NIF_TERM make_bytes(ErlNifEnv *env, const void *at, size_t size);

/* What an interface can be, with the numbers of <net/if.h>, in the order of OTP's lists. 0 is a flag that this system does not have. */
struct Flag { const char *name; int64_t number; };
extern const struct Flag interface_flags[];
extern const size_t interface_flag_count;
/* The names of those that are set. What has none follows as a number, if somebody wants that. */
ERL_NIF_TERM write_flags(ErlNifEnv *env, const struct Flag *all, size_t n, int64_t set, bool rest);

/* Makes atoms, in this order, for small maps keep them in the order in which they were made. `<` is before those that only OTP 28 has,
 * and `>` before those that only OTP 29 has. */
void make_atoms(ErlNifEnv *env, const char *names);

#endif
