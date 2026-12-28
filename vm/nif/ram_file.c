/* The driver `ram_file_drv`, for files that are only in memory: `ram_file` of OTP opens them, `erl_tar` uses them. The BEAM has it
 * built in, so OTP's libraries expect it to be there. The numbers are those of lib/kernel/src/ram_file.erl. It is a driver like any
 * other, and needs nothing of the runtime system but `erl_driver`. */
#include "driver.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>

int driver_output(ErlDrvPort p, char *bytes, size_t n);
int driver_output2(ErlDrvPort p, char *head, size_t m, char *bytes, size_t n);
int driver_output_binary(ErlDrvPort p, char *head, size_t m, ErlDrvBinary *b, size_t from, size_t n);
ErlDrvBinary *driver_alloc_binary(size_t size);
void driver_free_binary(ErlDrvBinary *b);
char *erl_errno_id(int code);

enum { OPEN = 1, READ, SEEK, WRITE, SYNC = 9, TRUNCATE = 14, PREAD = 17, PWRITE, DATASYNC, GET = 30, SIZE = 37, ADVISE, ALLOCATE };
enum { SAYS_OK, SAYS_ERROR, SAYS_DATA, SAYS_NUMBER };
enum { MAY_READ = 1, MAY_WRITE = 2 };

struct RamFile { ErlDrvPort port; int mode; char *bytes; int64_t room, size, at; };

static ErlDrvData start(ErlDrvPort port, char *name)
{
    (void)name;
    struct RamFile *f = calloc(1, sizeof *f);
    if (!f) abort();
    f->port = port;
    return (ErlDrvData)f;
}
static void stop(ErlDrvData data)
{
    struct RamFile *f = (struct RamFile *)data;
    free(f->bytes);
    free(f);
}

static int64_t number_at(const char *b)
{
    const unsigned char *u = (const unsigned char *)b;
    return (int32_t)((uint32_t)u[0] << 24 | (uint32_t)u[1] << 16 | (uint32_t)u[2] << 8 | u[3]);
}
static void say_number(struct RamFile *f, char kind, int64_t n, char *bytes, size_t size)
{
    char head[5] = {kind, (char)(n >> 24), (char)(n >> 16), (char)(n >> 8), (char)n};
    if (kind != SAYS_DATA || size) {
        driver_output2(f->port, head, sizeof head, bytes, size);
        return;
    }
    /* No bytes are an empty binary only if they come from one. */
    ErlDrvBinary *none = driver_alloc_binary(0);
    if (none) driver_output_binary(f->port, head, sizeof head, none, 0, 0), driver_free_binary(none);
}
static void say_error(struct RamFile *f, int code)
{
    char all[40] = {SAYS_ERROR};
    strncpy(all + 1, erl_errno_id(code), sizeof all - 2);
    driver_output2(f->port, all, strlen(all), NULL, 0);
}
/* If it may do anything at all. For a port with binaries too this has to be a list with the kind in front. */
static void say_ok(struct RamFile *f)
{
    char kind = SAYS_OK;
    if (f->mode) driver_output2(f->port, &kind, 1, NULL, 0); else say_error(f, EBADF);
}

/* What is behind the end of a file is 0. */
static void make_room(struct RamFile *f, int64_t size)
{
    if (size <= f->room) return;
    int64_t room = size + size / 2 + 1024;
    char *more = realloc(f->bytes, (size_t)room);
    if (!more) abort();
    memset(more + f->room, 0, (size_t)(room - f->room));
    f->bytes = more, f->room = room;
}
static void write_at(struct RamFile *f, int64_t at, char *bytes, int64_t n, bool moves)
{
    if (!(f->mode & MAY_WRITE)) return say_error(f, EBADF);
    if (at < 0 || n < 0) return say_error(f, EINVAL);
    make_room(f, at + n);
    if (n) memcpy(f->bytes + at, bytes, (size_t)n);
    if (at + n > f->size) f->size = at + n;
    if (moves) f->at = at + n;
    say_number(f, SAYS_NUMBER, n, NULL, 0);
}
static void read_at(struct RamFile *f, int64_t at, int64_t n, bool moves)
{
    if (at < 0 || n < 0) return say_error(f, EINVAL);
    if (!(f->mode & MAY_READ)) return say_error(f, EBADF);
    int64_t left = f->size > at ? f->size - at : 0;
    if (n > left) n = left;
    if (moves) f->at = at + n;
    say_number(f, SAYS_DATA, n, n ? f->bytes + at : NULL, (size_t)n);
}

static void output(ErlDrvData data, char *b, size_t size)
{
    struct RamFile *f = (struct RamFile *)data;
    if (!size) return;
    int what = *b++;
    int64_t n = (int64_t)size - 1;
    /* OTP writes them whole. Whoever does not gets no answer, as for an operation that there is not. */
    if (n < (what == OPEN || what == READ || what == PWRITE ? 4 : what == SEEK || what == PREAD ? 8 : 0)) return;
    switch (what) {
    case OPEN:
        f->mode = (int)number_at(b);
        f->size = f->at = 0;
        make_room(f, n - 4);
        if (f->room) memset(f->bytes, 0, (size_t)f->room);
        if (n > 4) memcpy(f->bytes, b + 4, (size_t)(n - 4));
        f->size = n - 4;
        return say_number(f, SAYS_NUMBER, 0, NULL, 0);
    case READ: return read_at(f, f->at, number_at(b), true);
    case PREAD: return read_at(f, number_at(b), number_at(b + 4), false);
    case WRITE: return write_at(f, f->at, b, n, true);
    case PWRITE: return number_at(b) < 0 ? say_error(f, EINVAL) : write_at(f, number_at(b), b + 4, n - 4, false);
    case SEEK: {
        int64_t from = number_at(b + 4), to = number_at(b) + (from == 1 ? f->at : from == 2 ? f->size : 0);
        if (!f->mode) return say_error(f, EBADF);
        if (from < 0 || from > 2 || to < 0) return say_error(f, EINVAL);
        f->at = to;
        return say_number(f, SAYS_NUMBER, to, NULL, 0);
    }
    case TRUNCATE:
        if (!(f->mode & MAY_WRITE)) return say_error(f, EACCES);
        make_room(f, f->at);
        if (f->size > f->at) memset(f->bytes + f->at, 0, (size_t)(f->size - f->at));
        f->size = f->at;
        return say_ok(f);
    case GET: return say_number(f, SAYS_DATA, f->size, f->bytes, (size_t)f->size);
    case SIZE: return say_number(f, SAYS_NUMBER, f->size, NULL, 0);
    case SYNC: case DATASYNC: case ADVISE: case ALLOCATE: return say_ok(f);
    }
}

static ErlDrvEntry entry = {
    .start = start, .stop = stop, .output = output, .driver_name = "ram_file_drv", .extended_marker = EXTENDED_MARKER, .major_version = DRIVER_MAJOR, .minor_version = DRIVER_MINOR,
};
const struct OwnDriver own_ram_files = {&entry, NULL};
