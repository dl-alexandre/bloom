/* Linux inputs to system_info(cpu_quota) and the decentralized counter groups.
 * The quota uses online CPUs. Affinity limits only the topology. */
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE /* sched_getaffinity */
#endif
#include <stdint.h>
#include <stddef.h>

#ifdef __linux__
#include <dirent.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int has_cpu(char *list)
{
    char *save;
    for (char *s = strtok_r(list, ", \n", &save); s; s = strtok_r(NULL, ", \n", &save))
        if (!strcmp(s, "cpu")) return 1;
    return 0;
}

static FILE *open_at(const char *dir, const char *name)
{
    char path[4096];
    int n = snprintf(path, sizeof path, "%s/%s", dir, name);
    return n > 0 && (size_t)n < sizeof path ? fopen(path, "r") : NULL;
}

static int number(const char *dir, const char *name, long *value)
{
    FILE *f = open_at(dir, name);
    if (!f) return 0;
    int ok = fscanf(f, "%ld", value) == 1;
    fclose(f);
    return ok;
}

/* v1 wins on a hybrid hierarchy if it has the cpu controller. Match the
 * process's own group to the corresponding mount, as in erl_misc_utils.c. */
static int cpu_group(char *dir, size_t size)
{
    FILE *f = fopen("/proc/self/cgroup", "r");
    if (!f) return 0;
    char line[10240], child[4096], controllers[512];
    int version = 0;
    while (fgets(line, sizeof line, f)) {
        if (sscanf(line, "%*d:%511[^:]:", controllers) == 1 && has_cpu(controllers)
            && sscanf(line, "%*d:%*[^:]:%4095s", child) == 1) {
            version = 1;
            break;
        }
        if (sscanf(line, "%*d::%4095s", child) == 1) version = 2;
    }
    fclose(f);
    if (!version || !(f = fopen("/proc/self/mountinfo", "r"))) return 0;

    int found = 0;
    while (fgets(line, sizeof line, f)) {
        char root[4096], mount[4096], type[16];
        char *fs = strstr(line, " - ");
        if (!fs || sscanf(fs + 3, "%15s %*s %511s", type, controllers) != 2
            || strcmp(type, version == 1 ? "cgroup" : "cgroup2")
            || (version == 1 && !has_cpu(controllers))
            || sscanf(line, "%*s %*s %*s %4095s %4095s", root, mount) != 2) continue;
        const char *suffix = version == 1 && !strcmp(child, root) ? "" : child;
        int n = snprintf(dir, size, "%s%s", mount, suffix);
        if (n <= 0 || (size_t)n >= size) continue;
        if (version == 2) {
            FILE *control = open_at(dir, "cgroup.controllers");
            if (!control) continue;
            int cpu = fgets(controllers, sizeof controllers, control) && has_cpu(controllers);
            fclose(control);
            if (!cpu) continue;
        }
        found = version;
        break;
    }
    fclose(f);
    return found;
}

/* Negative means the reported online CPU count comes from an unlimited group. */
static long quota(const char *dir, int version, long online)
{
    long use, period;
    if (version == 1) {
        if (!number(dir, "cpu.cfs_quota_us", &use) || !number(dir, "cpu.cfs_period_us", &period)) return 0;
    } else if (version == 2) {
        FILE *f = open_at(dir, "cpu.max");
        if (!f) return 0;
        char line[128];
        int read = fgets(line, sizeof line, f) != NULL;
        fclose(f);
        if (!read) return 0;
        if (sscanf(line, "max %ld", &period) == 1) return -online;
        if (sscanf(line, "%ld %ld", &use, &period) != 2) return 0;
    } else return 0;
    if (use <= 0 || period <= 0) return -online;
    if (use / period > online) return online;
    return use < period ? 1 : use / period;
}

long vm_host_cpu_quota(void)
{
    char dir[4096];
    int version = cpu_group(dir, sizeof dir);
    return quota(dir, version, sysconf(_SC_NPROCESSORS_ONLN));
}

long vm_host_configured(void) { return sysconf(_SC_NPROCESSORS_CONF); }

/* Each row is one logical CPU, in topology order. Threads on the same
 * physical core have identical first three columns. */
struct Cpu { long node, package, core, id; };

static int order(const void *a, const void *b)
{
    const struct Cpu *x = a, *y = b;
    if (x->node != y->node) return x->node < y->node ? -1 : 1;
    if (x->package != y->package) return x->package < y->package ? -1 : 1;
    if (x->core != y->core) return x->core < y->core ? -1 : 1;
    return (x->id > y->id) - (x->id < y->id);
}

static long node_of(const char *path)
{
    DIR *dir = opendir(path);
    if (!dir) return -1;
    long node = -1;
    for (struct dirent *e; (e = readdir(dir));)
        if (sscanf(e->d_name, "node%ld", &node) == 1) break;
    closedir(dir);
    return node;
}

uint64_t vm_host_topology(uint64_t *out, size_t words)
{
    const char *root = "/sys/devices/system/cpu";
    size_t capacity = words / 4, n = 0, used = 0;
    DIR *dir = opendir(root);
    if (!dir) return 0;
    struct Cpu *all = calloc(capacity, sizeof *all);
    if (!all) { closedir(dir); return 0; }
    long highest = 0;
    for (struct dirent *e; (e = readdir(dir));) {
        long id, package, core;
        char path[128];
        if (sscanf(e->d_name, "cpu%ld", &id) != 1 || id < 0) continue;
        snprintf(path, sizeof path, "%s/cpu%ld", root, id);
        if (!number(path, "topology/physical_package_id", &package) || !number(path, "topology/core_id", &core)) continue;
        if (n == capacity) { n = 0; break; }
        all[n++] = (struct Cpu){node_of(path), package, core, id};
        if (id > highest) highest = id;
    }
    closedir(dir);
    /* In a container sysfs can describe a different machine. OTP discards
     * incomplete topology instead of synthesizing physical cores. */
    if (n && (long)n >= sysconf(_SC_NPROCESSORS_ONLN)) {
        qsort(all, n, sizeof *all, order);
        size_t bits = highest < CPU_SETSIZE ? CPU_SETSIZE : (size_t)highest + 1;
        cpu_set_t *mask = CPU_ALLOC(bits);
        size_t size = CPU_ALLOC_SIZE(bits);
        if (mask && sched_getaffinity(0, size, mask) == 0) {
            for (size_t i = 0; i < n; i++) {
                struct Cpu c = all[i];
                if (!CPU_ISSET_S(c.id, size, mask)) continue;
                out[used++] = c.node;
                out[used++] = c.package;
                out[used++] = c.core;
                out[used++] = c.id;
            }
        }
        CPU_FREE(mask);
    }
    free(all);
    return used;
}
#else
long vm_host_cpu_quota(void) { return 0; }
long vm_host_configured(void) { return 0; }
uint64_t vm_host_topology(uint64_t *out, size_t words) { (void)out; (void)words; return 0; }
#endif
