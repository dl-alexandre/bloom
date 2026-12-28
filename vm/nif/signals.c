/* Signals of the operating system.
 *
 * A handler may do next to nothing, so it writes down which signal has come and rings a bell: a byte in a pipe. A thread hears that and
 * wakes the engine, which asks for what has come between two turns. A program behind a port gets the usual signals, because no handler
 * outlives `exec`. */
#include "library.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdatomic.h>
#include <unistd.h>

#ifndef SIGINFO
#define SIGINFO SIGPWR
#endif
/* By their numbers in vm/system_info.blood. */
static const int numbers[] = {SIGHUP, SIGQUIT, SIGABRT, SIGALRM, SIGTERM, SIGUSR1, SIGUSR2, SIGCHLD, SIGSTOP, SIGTSTP, SIGCONT, SIGWINCH, SIGINFO};
enum { KNOWN = sizeof numbers / sizeof *numbers };
static _Atomic uint32_t came;
static int bell[2] = {-1, -1};

bool signal_came(void) { return came != 0; }
/* Which have come since the last time, one bit for each. */
uint32_t vm_nif_signals(void) { return came ? atomic_exchange(&came, 0) : 0; }

static void record(int number)
{
    for (int i = 0; i < KNOWN; i++) if (numbers[i] == number) came |= 1u << i;
}
static void note(int number, siginfo_t *info, void *context)
{
    int before = errno;
    (void)context;
    /* Explicit signals are independent of child status notifications.
     * Only the listening thread may take the program list lock. */
    pid_t pid = 0;
    if (number == SIGCHLD && info && info->si_code > 0) pid = info->si_pid;
    if (!pid) record(number);
    if (write(bell[1], &pid, sizeof pid) < 0) { /* Already awake. */ }
    errno = before;
}
static void *listen_to_bell(void *unused)
{
    pid_t pid;
    for (;;) if (read(bell[0], &pid, sizeof pid) == sizeof pid) {
        if (pid && program_child(pid)) continue;
        if (pid) record(SIGCHLD);
        wake_from_outside();
    }
    return unused;
}

/* What happens when this signal comes: what the system does by itself, nothing, or the engine is told. */
void vm_nif_catch(uint32_t which, uint32_t how)
{
    if (which >= KNOWN) return;
    /* Without the signal of a child nothing happens either, but if it is ignored nobody hears how the child ended. */
    if (numbers[which] == SIGCHLD && how == 1) how = 0;
    struct sigaction a = {.sa_handler = how == 0 ? SIG_DFL : SIG_IGN, .sa_flags = SA_RESTART};
    if (how > 1) { a.sa_sigaction = note; a.sa_flags |= SA_SIGINFO; }
    if (how > 1 && bell[0] < 0) {
        pthread_t t;
        if (pipe(bell)) return;
        /* Writing to somebody who has gone is an error like others. */
        signal(SIGPIPE, SIG_IGN);
        for (int i = 0; i < 2; i++) fcntl(bell[i], F_SETFD, FD_CLOEXEC);
        fcntl(bell[1], F_SETFL, O_NONBLOCK);
        if (pthread_create(&t, NULL, listen_to_bell, NULL)) return;
        pthread_detach(t);
    }
    sigemptyset(&a.sa_mask);
    sigaction(numbers[which], &a, NULL);
}
