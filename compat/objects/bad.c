#include <erl_nif.h>

/* Both run inside the dynamic loader. The other library owns the worker. */
extern void ask_worker(const char *);
__attribute__((constructor)) static void begin(void) { ask_worker("open"); }
__attribute__((destructor)) static void end(void) { ask_worker("close"); }

static ErlNifFunc functions[] = {{"missing", 0, NULL}};
ERL_NIF_INIT(wrong, functions, NULL, NULL, NULL, NULL)
