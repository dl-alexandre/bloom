/* The native half of OTP's module `prim_net`: names of hosts and services, and the interfaces of this computer. */
#include "addresses.h"
#include <errno.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { MAY_WAIT = 2 };

static ERL_NIF_TERM ok(ErlNifEnv *env, ERL_NIF_TERM t) { return pair(env, name(env, "ok"), t); }
static ERL_NIF_TERM error(ErlNifEnv *env, const char *why) { return pair(env, name(env, "error"), name(env, why)); }
static ERL_NIF_TERM string(ErlNifEnv *env, const char *text) { return enif_make_string(env, text, ERL_NIF_LATIN1); }
/* A list of characters, or the atom `other` for none at all. */
static bool read_string(ErlNifEnv *env, ERL_NIF_TERM t, const char *other, char **to)
{
    unsigned size;
    *to = NULL;
    if (other && t == name(env, other)) return true;
    if (!enif_get_string_length(env, t, &size, ERL_NIF_LATIN1) || !(*to = malloc(size + 1))) return false;
    if (size && !enif_get_string(env, t, *to, size + 1, ERL_NIF_LATIN1)) return free(*to), *to = NULL, false;
    (*to)[size] = 0;
    return true;
}
/* A short one, or none that anybody has. */
static bool read_short(ErlNifEnv *env, ERL_NIF_TERM t, char *to, unsigned size) { return enif_get_string(env, t, to, size, ERL_NIF_LATIN1) > 0; }

ENTRY(info)
{
    (void)count, (void)a;
    ERL_NIF_TERM no = name(env, "false"), values[] = {no, no};
    return MAP(env, ((const char *const[]){"debug", "netns"}), values);
}
ENTRY(command)
{
    (void)count;
    ERL_NIF_TERM what, data;
    if (!enif_is_map(env, a[0]) || !enif_get_map_value(env, a[0], name(env, "command"), &what) || !enif_get_map_value(env, a[0], name(env, "data"), &data)) return badarg(env);
    bool is_known = what == name(env, "debug");
    /* There is nothing that it would print here. */
    if (is_known && (data == name(env, "true") || data == name(env, "false"))) return name(env, "ok");
    return enif_raise_exception(env, pair(env, name(env, "invalid"), pair(env, name(env, is_known ? "data" : "command"), is_known ? data : what)));
}
ENTRY(host_name)
{
    (void)count, (void)a;
    char text[256];
    if (gethostname(text, sizeof text)) return problem(env, errno);
    text[sizeof text - 1] = 0;
    return ok(env, string(env, text));
}

/* What getaddrinfo and getnameinfo say. */
static ERL_NIF_TERM not_found(ErlNifEnv *env, int code)
{
    switch (code) {
    case EAI_AGAIN: return error(env, "eagain");
    case EAI_BADFLAGS: return error(env, "ebadflags");
    case EAI_FAIL: return error(env, "efail");
    case EAI_FAMILY: return error(env, "efamily");
    case EAI_MEMORY: return error(env, "emem");
    case EAI_NONAME: return error(env, "enoname");
    case EAI_SERVICE: return error(env, "eservice");
    case EAI_SOCKTYPE: return error(env, "esocktype");
    case EAI_SYSTEM: return error(env, "esystem");
#ifdef EAI_ADDRFAMILY
    case EAI_ADDRFAMILY: return error(env, "eaddrfamily");
#endif
#if defined EAI_NODATA && EAI_NODATA != EAI_NONAME
    case EAI_NODATA: return error(env, "enodata");
#endif
    default: return pair(env, name(env, "error"), pair(env, name(env, "unknown"), enif_make_int(env, code)));
    }
}
ENTRY(name_of_address)
{
    static const struct Flag names[] = {{"namereqd", NI_NAMEREQD}, {"dgram", NI_DGRAM}, {"nofqdn", NI_NOFQDN}, {"numerichost", NI_NUMERICHOST}, {"numericserv", NI_NUMERICSERV}};
    struct Address at;
    ERL_NIF_TERM list = a[1], first;
    int flags = 0;
    (void)count;
    char host[NI_MAXHOST], service[NI_MAXSERV];
    if (list != name(env, "undefined")) {
        /* How the list ends does not matter. */
        if (!enif_is_list(env, list)) return badarg(env);
        while (enif_get_list_cell(env, list, &first, &list)) {
            size_t i = 0;
            while (i < sizeof names / sizeof *names && first != name(env, names[i].name)) i++;
            if (i == sizeof names / sizeof *names) return badarg(env);
            flags |= (int)names[i].number;
        }
    }
    if (!read_address(env, a[0], &at)) return error(env, "einval");
    int code = getnameinfo(&at.at.any, at.size, host, sizeof host, service, sizeof service, flags);
    if (code) return not_found(env, code);
    return ok(env, MAP(env, ((const char *const[]){"host", "service"}), ((ERL_NIF_TERM[]){string(env, host), string(env, service)})));
}
static ERL_NIF_TERM in_order(ErlNifEnv *env, ERL_NIF_TERM back)
{
    ERL_NIF_TERM list = enif_make_list_from_array(env, NULL, 0), x;
    while (enif_get_list_cell(env, back, &x, &back)) list = enif_make_list_cell(env, x, list);
    return list;
}
ENTRY(addresses_of_name)
{
    char *host, *service;
    (void)count;
    if (!read_string(env, a[0], "undefined", &host)) return badarg(env);
    if (!read_string(env, a[1], "undefined", &service)) return free(host), badarg(env);
    struct addrinfo *all = NULL;
    int code = host || service ? getaddrinfo(host, service, NULL, &all) : EAI_NONAME;
    free(host), free(service);
    if (code) return not_found(env, code);
    ERL_NIF_TERM back = enif_make_list_from_array(env, NULL, 0);
    for (struct addrinfo *i = all; i; i = i->ai_next) {
        ERL_NIF_TERM values[] = {
            write_family(env, i->ai_family), write_type(env, i->ai_socktype), enif_make_int(env, i->ai_protocol), write_address(env, i->ai_addr, i->ai_addrlen),
        };
        back = enif_make_list_cell(env, MAP(env, ((const char *const[]){"family", "socktype", "protocol", "addr"}), values), back);
    }
    freeaddrinfo(all);
    return ok(env, in_order(env, back));
}

/* An address of an interface. It may be shorter than its kind says, for of a mask the system only gives the bytes that are not 0. */
static bool interface_address(ErlNifEnv *env, const struct sockaddr *a, ERL_NIF_TERM *to)
{
    struct sockaddr_storage whole = {0};
    if (!a) return false;
    size_t size = a->sa_family == AF_INET ? sizeof(struct sockaddr_in) : a->sa_family == AF_INET6 ? sizeof(struct sockaddr_in6) : sizeof(struct sockaddr), there = size;
#ifdef __APPLE__
    /* Without a length there is none, although there is a pointer. */
    if (!(there = a->sa_len)) return false;
    if (there > size) size = there;
#endif
    if (size > sizeof whole) return false;
    memcpy(&whole, a, there);
    return *to = write_address(env, (struct sockaddr *)&whole, size), true;
}
ENTRY(interfaces)
{
    struct ifaddrs *all;
    (void)count;
    if (!enif_is_map(env, a[0])) return badarg(env);
    if (getifaddrs(&all)) return problem(env, errno);
    ERL_NIF_TERM back = enif_make_list_from_array(env, NULL, 0);
    for (struct ifaddrs *i = all; i; i = i->ifa_next) {
        /* `simplex` has no name in these. */
        const char *keys[5] = {"name", "flags"};
        ERL_NIF_TERM values[5] = {string(env, i->ifa_name), write_flags(env, interface_flags, interface_flag_count, i->ifa_flags & ~(int64_t)IFF_SIMPLEX, false)};
        size_t n = 2;
        if (interface_address(env, i->ifa_addr, &values[n])) keys[n++] = "addr";
        if (interface_address(env, i->ifa_netmask, &values[n])) keys[n++] = "netmask";
        if (i->ifa_flags & IFF_BROADCAST && interface_address(env, i->ifa_broadaddr, &values[n])) keys[n++] = "broadaddr";
        else if (i->ifa_flags & IFF_POINTOPOINT && interface_address(env, i->ifa_dstaddr, &values[n])) keys[n++] = "dstaddr";
        back = enif_make_list_cell(env, make_map(env, keys, values, n), back);
    }
    freeifaddrs(all);
    return ok(env, in_order(env, back));
}

ENTRY(service_by_name)
{
    char service[256], protocol[256];
    (void)count;
    if (!read_short(env, a[0], service, sizeof service) || !read_short(env, a[1], protocol, sizeof protocol)) return error(env, "einval");
    struct servent *found = getservbyname(service, strcmp(protocol, "any") ? protocol : NULL);
    return found ? ok(env, enif_make_int(env, ntohs((uint16_t)found->s_port))) : error(env, "einval");
}
ENTRY(service_by_number)
{
    int64_t port;
    char protocol[256];
    (void)count;
    bool can = read_short(env, a[1], protocol, sizeof protocol) && enif_get_int64(env, a[0], &port) && port >= 0 && port <= 0xffff;
    struct servent *found = can ? getservbyport(htons((uint16_t)port), strcmp(protocol, "any") ? protocol : NULL) : NULL;
    return found ? ok(env, string(env, found->s_name)) : error(env, "einval");
}

ENTRY(index_of_interface)
{
    char interface[IF_NAMESIZE + 1];
    (void)count;
    if (!read_short(env, a[0], interface, sizeof interface)) return error(env, "einval");
    unsigned index = if_nametoindex(interface);
    return index ? ok(env, enif_make_uint(env, index)) : problem(env, errno);
}
ENTRY(name_of_interface)
{
    unsigned index;
    char text[IF_NAMESIZE];
    (void)count;
    if (!enif_get_uint(env, a[0], &index)) return badarg(env);
    return if_indextoname(index, text) ? ok(env, string(env, text)) : problem(env, errno);
}
ENTRY(names_of_interfaces)
{
    (void)count, (void)a;
    struct if_nameindex *all = if_nameindex();
    if (!all) return problem(env, errno);
    ERL_NIF_TERM back = enif_make_list_from_array(env, NULL, 0);
    for (struct if_nameindex *i = all; i->if_index; i++) back = enif_make_list_cell(env, pair(env, enif_make_uint(env, i->if_index), string(env, i->if_name)), back);
    if_freenameindex(all);
    return ok(env, in_order(env, back));
}
/* Only on Windows. */
ENTRY(not_here) { return (void)count, (void)a, enif_raise_exception(env, name(env, "notsup")); }

static const char atoms[] =
    "address_info admin_status anycast_addrs bcast_addr dad_state deprecated description dhcp dhcp_v4_enabled ddns_enabled disconnected dns_eligible "
    "dns_server_addrs dns_suffix duplicate ethernet_csmacd fddi friendly_name idn ieee80211 ieee80216_wman internal_oper_status in_octets in_ucast_pkts "
    "in_nucast_pkts in_discards in_errors in_unknown_protos ipv4_enabled ipv6_enabled ipv6_index ipv6_managed_address_config_supported "
    "ipv6_other_stateful_config iso88025_tokenring last_change lease_lifetime link_layer_address lower_layer_down manual mask multicast_addrs namereqd "
    "name_info netbios_over_tcpip_enabled nofqdn non_operational not_present no_multicast numerichost numericserv on_link_prefix_length operational "
    "oper_status out_octets out_ucast_pkts out_nucast_pkts out_discards out_errors out_qlen phys_addr preferred preferred_lifetime prefixes prefix_origin "
    "reasm_size receive_only register_adapter_suffix router_advertisement service software_loopback speed suffix_origin tentative testing transient "
    "unchanged unicast_addrs unreachable valid_lifetime well_known wwanpp wwanpp2 zone_indices address_not_associated can_not_complete eaddrfamily "
    "ebadflags efail efamily efault emem enametoolong enodata enoname enxio eoverflow eservice esocktype esystem insufficient_buffer invalid_data "
    "invalid_flags invalid_parameter not_enough_memory no_data no_function no_uniconde_traslation ";

static int load(ErlNifEnv *env, void **data, ERL_NIF_TERM given) { return (void)data, (void)given, make_atoms(env, atoms), 0; }
static int upgrade(ErlNifEnv *env, void **data, void **old, ERL_NIF_TERM given) { return (void)old, load(env, data, given); }

static ErlNifFunc functions[] = {
    {"nif_info", 0, info, 0}, {"nif_command", 1, command, 0}, {"nif_gethostname", 0, host_name, 0}, {"nif_getnameinfo", 2, name_of_address, MAY_WAIT},
    {"nif_getaddrinfo", 3, addresses_of_name, MAY_WAIT}, {"nif_getifaddrs", 1, interfaces, MAY_WAIT}, {"nif_getservbyname", 2, service_by_name, MAY_WAIT},
    {"nif_getservbyport", 2, service_by_number, MAY_WAIT}, {"nif_if_name2index", 1, index_of_interface, 0}, {"nif_if_index2name", 1, name_of_interface, 0},
    {"nif_if_names", 0, names_of_interfaces, 0}, {"nif_get_adapters_addresses", 1, not_here, 0}, {"nif_get_interface_info", 1, not_here, 0},
    {"nif_get_if_entry", 1, not_here, 0}, {"nif_get_ip_address_table", 1, not_here, 0},
};
static ErlNifEntry entry = {
    .major = 2, .minor = 17, .name = "prim_net", .num_of_funcs = sizeof functions / sizeof *functions, .funcs = functions, .load = load, .upgrade = upgrade,
    .vm_variant = "beam.vanilla", .options = 1, .sizeof_ErlNifResourceTypeInit = sizeof(ErlNifResourceTypeInit), .min_erts = "erts-14.0",
};
ErlNifEntry *own_prim_net(void) { return &entry; }
