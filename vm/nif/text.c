/* `printf` that knows terms: `%T`. */
#if defined(__linux__) && !defined(_XOPEN_SOURCE)
#define _XOPEN_SOURCE 700 /* wcwidth in <wchar.h> */
#endif
#include "library.h"
#include <locale.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

/* The columns a character takes in a terminal, or -1 if it cannot be shown. That depends on the language of the user. */
int vm_nif_width(uint32_t c)
{
    static bool asked;
    if (!asked) setlocale(LC_CTYPE, ""), asked = true;
    return wcwidth((wchar_t)c);
}

struct Out { char *to; size_t room, used; FILE *file; };
static void put(struct Out *o, const char *text, size_t n)
{
    if (o->file) fwrite(text, 1, n, o->file);
    else if (o->used < o->room) memcpy(o->to + o->used, text, n < o->room - o->used ? n : o->room - o->used);
    o->used += n;
}
/* One conversion of the system's `printf`. */
#define USUAL(...)                                                            \
    do {                                                                      \
        char few[128], *all = few;                                            \
        int n = width_given > 1 ? snprintf(few, sizeof few, spec, stars[0], stars[1], __VA_ARGS__) : width_given ? snprintf(few, sizeof few, spec, stars[0], __VA_ARGS__) : snprintf(few, sizeof few, spec, __VA_ARGS__); \
        if (n < 0) return n;                                                  \
        if ((size_t)n >= sizeof few) {                                        \
            all = malloc((size_t)n + 1);                                      \
            if (!all) abort();                                                \
            if (width_given > 1) snprintf(all, (size_t)n + 1, spec, stars[0], stars[1], __VA_ARGS__); else if (width_given) snprintf(all, (size_t)n + 1, spec, stars[0], __VA_ARGS__); else snprintf(all, (size_t)n + 1, spec, __VA_ARGS__); \
        }                                                                     \
        put(o, all, (size_t)n);                                               \
        if (all != few) free(all);                                            \
    } while (0)

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wformat-nonliteral"
#pragma clang diagnostic ignored "-Wformat-security"
static int print(struct Out *o, const char *format, va_list args)
{
    for (const char *at = format; *at;) {
        size_t plain = strcspn(at, "%");
        if (plain) {
            put(o, at, plain);
            at += plain;
            continue;
        }
        char spec[64];
        size_t n = 0;
        int stars[2] = {0, 0}, width_given = 0, longs = 0;
        bool size = false;
        spec[n++] = *at++;
        while (*at && strchr("#0- +'123456789.*hlqjzt", *at) && n < sizeof spec - 2) {
            if (*at == '*' && width_given < 2) stars[width_given++] = va_arg(args, int);
            if (*at == 'l') longs++;
            if (*at == 'q') longs = 2;
            if (*at == 'j' || *at == 'z' || *at == 't') size = true;
            spec[n++] = *at++;
        }
        char kind = *at ? *at++ : '%';
        spec[n++] = kind;
        spec[n] = 0;
        switch (kind) {
        case '%': put(o, "%", 1); break;
        case 'd': case 'i':
            if (longs > 1) USUAL(va_arg(args, long long)); else if (longs || size) USUAL(va_arg(args, long)); else USUAL(va_arg(args, int));
            break;
        case 'o': case 'u': case 'x': case 'X':
            if (longs > 1) USUAL(va_arg(args, unsigned long long)); else if (longs || size) USUAL(va_arg(args, unsigned long)); else USUAL(va_arg(args, unsigned));
            break;
        case 'c': USUAL(va_arg(args, int)); break;
        case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case 'a': case 'A': USUAL(va_arg(args, double)); break;
        case 's': USUAL(va_arg(args, const char *)); break;
        case 'p': USUAL(va_arg(args, void *)); break;
        case 'T': {
            ERL_NIF_TERM t = va_arg(args, ERL_NIF_TERM);
            struct enif_environment_t *env = is_own(shown(t)) ? home(t) : enif_alloc_env();
            struct Question q = {.what = ASK_TEXT, .env = env};
            q.a[0] = inner(env, t);
            ask(&q);
            put(o, (char *)q.a[0], q.a[1]);
            free((void *)q.a[0]);
            if (!is_own(shown(t))) enif_free_env(env);
            break;
        }
        default: put(o, spec, n);
        }
    }
    return (int)o->used;
}
#pragma clang diagnostic pop

EXPORT int enif_vsnprintf(char *to, size_t size, const char *format, va_list args)
{
    struct Out o = {to, size ? size - 1 : 0, 0, NULL};
    int n = print(&o, format, args);
    if (size) to[n < 0 ? 0 : o.used < o.room ? o.used : o.room] = 0;
    return n;
}
EXPORT int enif_vfprintf(FILE *file, const char *format, va_list args)
{
    struct Out o = {NULL, 0, 0, file};
    return print(&o, format, args);
}
EXPORT int enif_snprintf(char *to, size_t size, const char *format, ...)
{
    va_list args;
    va_start(args, format);
    int n = enif_vsnprintf(to, size, format, args);
    va_end(args);
    return n;
}
EXPORT int enif_fprintf(FILE *file, const char *format, ...)
{
    va_list args;
    va_start(args, format);
    int n = enif_vfprintf(file, format, args);
    va_end(args);
    return n;
}
