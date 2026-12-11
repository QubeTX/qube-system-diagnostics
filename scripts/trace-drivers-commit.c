// Diagnostic build only. Capture three stacks from this process's main thread
// if the first Drivers navigation is still outstanding at 45, 100 or 200 ms.
#include <dispatch/dispatch.h>
#include <execinfo.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/i386/thread_status.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static thread_t ui;
static uintptr_t stack_low, stack_high;
static _Atomic int phase;
static void capture(void *offset) {
    if (!atomic_load(&phase)) return;
    void *frames[48];
    size_t used = 0;
    if (thread_suspend(ui) != KERN_SUCCESS) return;
    // Do not allocate, symbolize, or take a userspace lock until main resumes.
    const int observed = atomic_load(&phase);
    x86_thread_state64_t state;
    mach_msg_type_number_t count = x86_THREAD_STATE64_COUNT;
    if (observed && thread_get_state(ui, x86_THREAD_STATE64, (thread_state_t)&state, &count) == KERN_SUCCESS) {
        frames[used++] = (void *)(uintptr_t)state.__rip;
        uintptr_t fp = state.__rbp;
        while (used < 48 && fp >= stack_low && fp <= stack_high - 2 * sizeof(uintptr_t)
               && (fp % sizeof(uintptr_t) == 0)) {
            const uintptr_t *record = (const uintptr_t *)fp;
            if (!record[1]) break;
            frames[used++] = (void *)record[1];
            const uintptr_t next = record[0];
            if (next <= fp) break;
            fp = next;
        }
    }
    thread_resume(ui);
    if (!used) return;
    const char *path = getenv("SD300_DRIVERS_TRACE");
    if (!path) return;
    int fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0600);
    if (fd < 0) return;
    dprintf(fd, "Drivers navigation at %ld ms, phase %s\n", (long)offset, observed == 2 ? "commit" : "apply or dispatch");
    backtrace_symbols_fd(frames, (int)used, fd);
    close(fd);
}

void sd300_trace_drivers_begin(void) {
    pthread_t main = pthread_self();
    ui = pthread_mach_thread_np(main);
    stack_high = (uintptr_t)pthread_get_stackaddr_np(main);
    stack_low = stack_high - pthread_get_stacksize_np(main);
    atomic_store(&phase, 1);
    const long times[] = {45, 100, 200};
    for (unsigned i = 0; i < 3; i++) {
        dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, times[i] * NSEC_PER_MSEC),
                         dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), (void *)times[i], capture);
    }
}
void sd300_trace_drivers_commit(void) { if (atomic_load(&phase)) atomic_store(&phase, 2); }
void sd300_trace_drivers_end(void) { atomic_store(&phase, 0); }
