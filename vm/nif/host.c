#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#ifdef __linux__
#include <sched.h>
#endif
/* Keep the existing Darwin ABI of files.blood at the boundary. */
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/utsname.h>
#include <unistd.h>

int vm_host_release(char *out, size_t *size) {
    struct utsname u;
    if (uname(&u)) return -1;
    size_t n = strnlen(u.release, *size - 1);
    memcpy(out, u.release, n);
    out[n] = 0;
    *size = n + 1;
    return 0;
}

int vm_host_open(const char *name, int flags, unsigned mode) {
#ifdef __linux__
    int f = flags & 3;
    if (flags & 8) f |= O_APPEND;
    if (flags & 0x80) f |= O_SYNC;
    if (flags & 0x200) f |= O_CREAT;
    if (flags & 0x400) f |= O_TRUNC;
    if (flags & 0x800) f |= O_EXCL;
    if (flags & 0x100000) f |= O_DIRECTORY;
    if (flags & 0x1000000) f |= O_CLOEXEC;
    flags = f;
#endif
    return open(name, flags, mode);
}

static int convert(int status, const struct stat *s, uint64_t *w) {
    if (status) return status;
#ifdef __linux__
    w[0] = (uint32_t)s->st_dev | ((uint64_t)(uint16_t)s->st_mode << 32) |
           ((uint64_t)(uint16_t)s->st_nlink << 48);
    w[1] = s->st_ino;
    w[2] = s->st_uid | ((uint64_t)s->st_gid << 32);
    w[3] = s->st_rdev;
    w[4] = s->st_atime;
    w[6] = s->st_mtime;
    w[8] = s->st_ctime;
    w[12] = s->st_size;
#else
    _Static_assert(sizeof(*s) <= 18 * sizeof(*w), "stat buffer too small");
    memcpy(w, s, sizeof(*s));
#endif
    return 0;
}

int vm_host_stat(const char *path, uint64_t *w) {
    struct stat s;
    return convert(stat(path, &s), &s, w);
}
int vm_host_lstat(const char *path, uint64_t *w) {
    struct stat s;
    return convert(lstat(path, &s), &s, w);
}
int vm_host_fstat(int fd, uint64_t *w) {
    struct stat s;
    return convert(fstat(fd, &s), &s, w);
}

#include <errno.h>
#include <langinfo.h>
#include <locale.h>
#include <dirent.h>
long vm_host_processors(void) { return sysconf(_SC_NPROCESSORS_ONLN); }
const char *vm_host_codeset(void) {
    setlocale(LC_CTYPE, "");
    return nl_langinfo(CODESET);
}
const char *vm_host_next_name(DIR *dir) {
    struct dirent *entry = readdir(dir);
    return entry ? entry->d_name : NULL;
}
int vm_host_sync(int fd) {
#ifdef __APPLE__
    return fcntl(fd, F_BARRIERFSYNC, 0);
#else
    return fsync(fd);
#endif
}
int vm_host_allocate(int fd, int64_t offset, int64_t length) {
#ifdef __linux__
    int err = posix_fallocate(fd, offset, length);
    if (err) { errno = err; return -1; }
#else
    fstore_t store = {.fst_flags = F_ALLOCATECONTIG, .fst_posmode = F_PEOFPOSMODE, .fst_length = length};
    if (fcntl(fd, F_PREALLOCATE, &store)) {
        store.fst_flags = F_ALLOCATEALL;
        if (fcntl(fd, F_PREALLOCATE, &store)) return -1;
    }
    return ftruncate(fd, offset + length);
#endif
    return 0;
}

/* The VM process can have a different mask from the worker asking. */
uint32_t vm_nif_available_cpus(void)
{
#ifdef __linux__
    cpu_set_t mask;
    if (sched_getaffinity(getpid(), sizeof mask, &mask) == 0) return CPU_COUNT(&mask);
#endif
    return 0;
}
