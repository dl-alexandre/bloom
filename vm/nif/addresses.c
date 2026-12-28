#include "addresses.h"
#include <arpa/inet.h>
#include <string.h>
#include <sys/un.h>
#ifdef __APPLE__
#include <net/if_dl.h>
#include <net/if_types.h>
#endif

ERL_NIF_TERM problem(ErlNifEnv *env, int code) { return pair(env, name(env, "error"), name(env, erl_errno_id(code))); }
ERL_NIF_TERM make_map(ErlNifEnv *env, const char *const keys[], ERL_NIF_TERM values[], size_t n)
{
    ERL_NIF_TERM all[40], map;
    for (size_t i = 0; i < n; i++) all[i] = name(env, keys[i]);
    enif_make_map_from_arrays(env, all, values, n, &map);
    return map;
}
ERL_NIF_TERM make_bytes(ErlNifEnv *env, const void *at, size_t size)
{
    ERL_NIF_TERM t;
    unsigned char *to = enif_make_new_binary(env, size, &t);
    if (size) memcpy(to, at, size);
    return t;
}

/* ---- families */

static const struct { const char *name; int number; } families[] = {
    {"unspec", AF_UNSPEC}, {"inet", AF_INET}, {"inet6", AF_INET6}, {"local", AF_LOCAL},
#ifdef AF_LINK
    {"link", AF_LINK},
#endif
};
enum { FAMILIES = sizeof families / sizeof *families, NAMED_IN_CALLS = 4 };

bool read_family(ErlNifEnv *env, ERL_NIF_TERM t, int *to)
{
    for (int i = 0; i < NAMED_IN_CALLS; i++)
        if (t == name(env, families[i].name)) return *to = families[i].number, true;
    return enif_get_int(env, t, to);
}
ERL_NIF_TERM write_family(ErlNifEnv *env, int family)
{
    for (int i = 0; i < FAMILIES; i++) if (family == families[i].number) return name(env, families[i].name);
    return enif_make_int(env, family);
}

static const struct { const char *name; int number; } types[] = {{"stream", SOCK_STREAM}, {"dgram", SOCK_DGRAM}, {"raw", SOCK_RAW}, {"seqpacket", SOCK_SEQPACKET}};
bool read_type(ErlNifEnv *env, ERL_NIF_TERM t, int *to)
{
    for (size_t i = 0; i < sizeof types / sizeof *types; i++) if (t == name(env, types[i].name)) return *to = types[i].number, true;
    return enif_get_int(env, t, to);
}
ERL_NIF_TERM write_type(ErlNifEnv *env, int type)
{
    for (size_t i = 0; i < sizeof types / sizeof *types; i++) if (types[i].number == type) return name(env, types[i].name);
    return enif_make_int(env, type);
}

/* ---- reading */

static bool numbers(ErlNifEnv *env, ERL_NIF_TERM t, int n, int most, int to[])
{
    int size;
    const ERL_NIF_TERM *all;
    if (!enif_get_tuple(env, t, &size, &all) || size != n) return false;
    for (int i = 0; i < n; i++) if (!enif_get_int(env, all[i], &to[i]) || to[i] < 0 || to[i] > most) return false;
    return true;
}
bool read_v4(ErlNifEnv *env, ERL_NIF_TERM t, struct in_addr *to)
{
    int n[4];
    if (t == name(env, "any")) return to->s_addr = htonl(INADDR_ANY), true;
    if (t == name(env, "loopback")) return to->s_addr = htonl(INADDR_LOOPBACK), true;
    if (t == name(env, "broadcast")) return to->s_addr = htonl(INADDR_BROADCAST), true;
    if (!numbers(env, t, 4, 255, n)) return false;
    to->s_addr = htonl((uint32_t)n[0] << 24 | (uint32_t)n[1] << 16 | (uint32_t)n[2] << 8 | (uint32_t)n[3]);
    return true;
}
static bool read_v6(ErlNifEnv *env, ERL_NIF_TERM t, struct in6_addr *to)
{
    int n[8];
    if (t == name(env, "any")) return *to = in6addr_any, true;
    if (t == name(env, "loopback")) return *to = in6addr_loopback, true;
    if (!numbers(env, t, 8, 0xffff, n)) return false;
    for (int i = 0; i < 8; i++) to->s6_addr[2 * i] = (uint8_t)(n[i] >> 8), to->s6_addr[2 * i + 1] = (uint8_t)n[i];
    return true;
}
static bool field(ErlNifEnv *env, ERL_NIF_TERM map, const char *key, ERL_NIF_TERM *to) { return enif_get_map_value(env, map, name(env, key), to); }

bool read_address(ErlNifEnv *env, ERL_NIF_TERM t, struct Address *to)
{
    ERL_NIF_TERM family, x;
    int kind, port;
    memset(to, 0, sizeof *to);
    if (!enif_is_map(env, t) || !field(env, t, "family", &family)) return false;
    bool named = enif_is_atom(env, family);
    if (!read_family(env, family, &kind)) return false;
    if (named && (kind == AF_INET || kind == AF_INET6)) {
        /* The port may be any number. Only its lowest 16 bits count. */
        if (!field(env, t, "port", &x) || !enif_get_int(env, x, &port) || !field(env, t, "addr", &x)) return false;
        if (kind == AF_INET) {
            to->at.v4.sin_port = htons((uint16_t)port);
            to->size = sizeof to->at.v4;
            if (!read_v4(env, x, &to->at.v4.sin_addr)) return false;
        } else {
            to->at.v6.sin6_port = htons((uint16_t)port);
            to->size = sizeof to->at.v6;
            unsigned flow, scope;
            if (!read_v6(env, x, &to->at.v6.sin6_addr)) return false;
            if (!field(env, t, "flowinfo", &x) || !enif_get_uint(env, x, &flow) || !field(env, t, "scope_id", &x) || !enif_get_uint(env, x, &scope)) return false;
            to->at.v6.sin6_flowinfo = flow, to->at.v6.sin6_scope_id = scope;
        }
    } else if (named && kind == AF_LOCAL) {
        struct sockaddr_un *u = (struct sockaddr_un *)&to->at;
        ErlNifBinary path;
        if (!field(env, t, "path", &x) || !enif_inspect_binary(env, x, &path) || path.size >= sizeof u->sun_path) return false;
        if (path.size) memcpy(u->sun_path, path.data, path.size);
        to->size = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + path.size);
#ifndef __APPLE__
        /* The end belongs to a path, but not to a name that begins with a 0. */
        if (path.size && path.data[0]) to->size++;
#endif
    } else {
        ErlNifBinary bytes;
        size_t before = offsetof(struct sockaddr, sa_data);
        if (!field(env, t, "addr", &x) || !enif_inspect_binary(env, x, &bytes) || bytes.size > sizeof to->at - before) return false;
        if (bytes.size) memcpy((char *)&to->at + before, bytes.data, bytes.size);
        to->size = (socklen_t)(before + bytes.size);
    }
    to->at.any.sa_family = (sa_family_t)kind;
#ifdef __APPLE__
    to->at.any.sa_len = (uint8_t)to->size;
#endif
    return true;
}

/* ---- writing */

ERL_NIF_TERM write_v4(ErlNifEnv *env, const struct in_addr *a)
{
    const unsigned char *b = (const unsigned char *)a;
    ERL_NIF_TERM all[4];
    for (int i = 0; i < 4; i++) all[i] = enif_make_uint(env, b[i]);
    return enif_make_tuple_from_array(env, all, 4);
}
static ERL_NIF_TERM write_v6(ErlNifEnv *env, const struct in6_addr *a)
{
    ERL_NIF_TERM all[8];
    for (int i = 0; i < 8; i++) all[i] = enif_make_uint(env, (unsigned)a->s6_addr[2 * i] << 8 | a->s6_addr[2 * i + 1]);
    return enif_make_tuple_from_array(env, all, 8);
}

#ifdef AF_LINK
static ERL_NIF_TERM link_type(ErlNifEnv *env, unsigned type)
{
    static const struct { unsigned number; const char *name; } types[] = {
        {IFT_OTHER, "other"}, {IFT_1822, "hdh1822"}, {IFT_X25, "x25"}, {IFT_ETHER, "ether"}, {IFT_PPP, "ppp"}, {IFT_LOOP, "loop"},
        {IFT_L2VLAN, "l2vlan"}, {IFT_GIF, "gif"}, {IFT_FAITH, "faith"}, {IFT_STF, "stf"}, {IFT_BRIDGE, "bridge"},
    };
    for (size_t i = 0; i < sizeof types / sizeof *types; i++) if (types[i].number == type) return name(env, types[i].name);
    return enif_make_uint(env, type);
}
#endif

ERL_NIF_TERM write_address(ErlNifEnv *env, const struct sockaddr *a, size_t size)
{
    size_t before = offsetof(struct sockaddr, sa_data);
    if (size < before) return MAP(env, ((const char *const[]){"family", "addr"}), ((ERL_NIF_TERM[]){name(env, "unspec"), make_bytes(env, "", 0)}));
    ERL_NIF_TERM family = write_family(env, a->sa_family);
    if (a->sa_family == AF_INET && size >= sizeof(struct sockaddr_in)) {
        const struct sockaddr_in *v4 = (const struct sockaddr_in *)a;
        return MAP(env, ((const char *const[]){"family", "port", "addr"}), ((ERL_NIF_TERM[]){family, enif_make_uint(env, ntohs(v4->sin_port)), write_v4(env, &v4->sin_addr)}));
    }
    if (a->sa_family == AF_INET6 && size >= sizeof(struct sockaddr_in6)) {
        const struct sockaddr_in6 *v6 = (const struct sockaddr_in6 *)a;
        ERL_NIF_TERM values[] = {family, enif_make_uint(env, ntohs(v6->sin6_port)), write_v6(env, &v6->sin6_addr), enif_make_uint(env, v6->sin6_flowinfo), enif_make_uint(env, v6->sin6_scope_id)};
        return MAP(env, ((const char *const[]){"family", "port", "addr", "flowinfo", "scope_id"}), values);
    }
    if (a->sa_family == AF_LOCAL) {
        const char *path = ((const struct sockaddr_un *)a)->sun_path;
        size_t from = offsetof(struct sockaddr_un, sun_path), n = size > from ? size - from : 0;
        /* A name in the abstract space begins with a 0. All others end with the first one. */
        if (n && path[0]) n = strnlen(path, n);
#ifdef __APPLE__
        else n = 0;
#endif
        return MAP(env, ((const char *const[]){"family", "path"}), ((ERL_NIF_TERM[]){family, make_bytes(env, path, n)}));
    }
#ifdef AF_LINK
    if (a->sa_family == AF_LINK && size >= offsetof(struct sockaddr_dl, sdl_data)) {
        const struct sockaddr_dl *l = (const struct sockaddr_dl *)a;
        ERL_NIF_TERM values[] = {
            family, enif_make_uint(env, l->sdl_index), link_type(env, l->sdl_type), enif_make_uint(env, l->sdl_nlen), enif_make_uint(env, l->sdl_alen),
            enif_make_uint(env, l->sdl_slen), make_bytes(env, l->sdl_data, size - offsetof(struct sockaddr_dl, sdl_data)),
        };
        return MAP(env, ((const char *const[]){"family", "index", "type", "nlen", "alen", "slen", "data"}), values);
    }
#endif
    return MAP(env, ((const char *const[]){"family", "addr"}), ((ERL_NIF_TERM[]){family, make_bytes(env, a->sa_data, size - before)}));
}

/* ---- flags */

#ifndef __APPLE__
#define IFF_OACTIVE 0
#define IFF_LINK0 0
#define IFF_LINK1 0
#define IFF_LINK2 0
#endif
const struct Flag interface_flags[] = {
    {"up", IFF_UP}, {"broadcast", IFF_BROADCAST}, {"debug", IFF_DEBUG}, {"loopback", IFF_LOOPBACK}, {"pointopoint", IFF_POINTOPOINT},
    {"notrailers", IFF_NOTRAILERS}, {"knowsepoch", 0}, {"running", IFF_RUNNING}, {"noarp", IFF_NOARP}, {"promisc", IFF_PROMISC}, {"allmulti", IFF_ALLMULTI},
    {"lower_up", 0}, {"dormant", 0}, {"echo", 0}, {"oactive", IFF_OACTIVE}, {"simplex", IFF_SIMPLEX}, {"link0", IFF_LINK0}, {"link1", IFF_LINK1},
    {"link2", IFF_LINK2}, {"multicast", IFF_MULTICAST}, {"master", 0}, {"slave", 0}, {"portsel", 0}, {"automedia", 0}, {"dynamic", 0}, {"monitor", 0},
    {"staticarp", 0}, {"dying", 0}, {"renaming", 0}, {"nogroup", 0}, {"private", 0}, {"dhcprunning", 0}, {"ppromisc", 0}, {"cantconfig", 0},
};
const size_t interface_flag_count = sizeof interface_flags / sizeof *interface_flags;

ERL_NIF_TERM write_flags(ErlNifEnv *env, const struct Flag *all, size_t n, int64_t set, bool rest)
{
    ERL_NIF_TERM list = enif_make_list_from_array(env, NULL, 0);
    int64_t known = 0;
    for (size_t i = 0; i < n; i++) known |= all[i].number;
    if (rest && set & ~known) list = enif_make_list_cell(env, enif_make_int64(env, set & ~known), list);
    for (size_t i = n; i-- > 0;) if (set & all[i].number) list = enif_make_list_cell(env, name(env, all[i].name), list);
    return list;
}

void make_atoms(ErlNifEnv *env, const char *names)
{
    for (size_t n; (n = strcspn(names, " ")); names += n, names += *names == ' ') {
        size_t mark = *names == '<' || *names == '>';
        if (!mark || (*names == '<') == (interface_minor() < 18)) enif_make_atom_len(env, names + mark, n - mark);
    }
}
